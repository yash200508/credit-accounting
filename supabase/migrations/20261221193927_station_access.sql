-- Login suspension is independent of customer/driver approval, the Auth
-- account, and historical ledger data. Use the same membership flags that
-- protect the gateway, RLS, Storage and notification dispatch.
create function app_private.bunk_access_members(st public.stations)
returns table (
  member uuid, assigned_role public.app_role, enabled boolean,
  account_id uuid, client_id uuid, driver_id uuid
)
language sql stable security invoker set search_path = '' as $$
  select r.user_id, r.role,
    case when r.station_id is null then m.status else sm.status end = 'ACTIVE',
    case when r.role = 'CUSTOMER' then a.id end, c.id, d.id
  from public.role_assignments r
  join public.organization_memberships m
    on m.organization_id = r.organization_id and m.user_id = r.user_id
  left join public.station_memberships sm
    on sm.station_id = r.station_id and sm.user_id = r.user_id
  left join public.customers c
    on r.role = 'CUSTOMER' and c.auth_user_id = r.user_id and c.organization_id = st.organization_id
  left join public.customer_drivers d
    on r.role = 'DRIVER' and d.auth_user_id = r.user_id and d.organization_id = st.organization_id
  left join public.credit_accounts a on a.customer_id = coalesce(c.id, d.customer_id)
  where r.organization_id = st.organization_id and r.user_id <> auth.uid()
    and app_private.is_organization_owner(st.organization_id)
    and (
      (r.role in ('MANAGER', 'ATTENDANT') and r.station_id = st.id
        and m.status = 'ACTIVE' and sm.status in ('ACTIVE', 'SUSPENDED'))
      or (r.role in ('CUSTOMER', 'DRIVER') and m.status in ('ACTIVE', 'SUSPENDED')
        and a.home_station_id = st.id and a.is_active
        and ((c.home_station_id = st.id and c.status = 'ACTIVE')
          or (d.status = 'ACTIVE' and exists (
            select 1 from public.customers parent join public.driver_permissions p on p.customer_id = parent.id
            where parent.id = d.customer_id and parent.home_station_id = st.id and parent.status = 'ACTIVE'
              and p.driver_id = d.id and (now() at time zone 'UTC')::date >= p.valid_from
              and (p.expires_on is null or p.expires_on >= (now() at time zone 'UTC')::date)
          ))))
    )
    -- Staff may have other stations: change only this station's membership.
    -- Customer and driver links are unique per Auth user and organization
    -- scoped. Never change an organization membership shared with any other
    -- role, including an owner, or an ambiguous same-station assignment.
    and not exists (
      select 1 from public.role_assignments other
      where other.organization_id = r.organization_id and other.user_id = r.user_id and other.id <> r.id
        and (r.station_id is null or other.station_id is null or other.station_id = st.id)
    );
$$;
revoke all on function app_private.bunk_access_members(public.stations) from public, anon, authenticated, service_role;

create function app_private.bunk_set_access(st public.stations, body jsonb)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  actor uuid := auth.uid();
  target uuid := (body->>'id')::uuid;
  k uuid := (body->>'key')::uuid;
  fingerprint bytea := sha256(convert_to(body::text,'UTF8'));
  cmd app_private.bunk_commands;
  person record;
  desired public.membership_status;
begin
  if k is null then raise exception 'BUNK_KEY_REQUIRED'; end if;
  if target is null or jsonb_typeof(body->'active') is distinct from 'boolean' then
    raise exception 'BUNK_ACCESS_UNAVAILABLE';
  end if;
  desired := case when (body->>'active')::boolean then 'ACTIVE' else 'SUSPENDED' end;

  -- Share the station writer lock with open_shift, start_fill, authorization
  -- and billing. Re-read the actor and target after any lock wait.
  perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
  if not app_private.is_organization_owner(st.organization_id)
      or not exists (select from public.stations s where s.id = st.id and s.is_active
                     and s.organization_id = st.organization_id) then
    raise exception 'BUNK_NO_ACCESS';
  end if;
  select * into cmd from app_private.bunk_commands where station_id = st.id and key = k;
  if found then
    if cmd.actor <> actor or cmd.action <> 'set_access' or cmd.digest <> fingerprint or not cmd.complete then
      raise exception 'BUNK_KEY_CONFLICT';
    end if;
    return jsonb_build_object('id', cmd.result_id);
  end if;

  select * into person from app_private.bunk_access_members(st) where member = target;
  if not found then raise exception 'BUNK_ACCESS_UNAVAILABLE'; end if;
  if desired = 'SUSPENDED' then
    if exists (select from app_private.bunk_shifts sh where sh.station_id = st.id
        and sh.created_by = target and sh.status = 'OPEN')
      or exists (select from app_private.bunk_requests q where q.station_id = st.id
        and q.status = 'DISPENSING' and (q.created_by = target
          or q.credit_account_id = person.account_id or q.driver_id = person.driver_id)) then
      raise exception 'BUNK_ACCESS_BUSY';
    end if;
    update app_private.bunk_requests q set status = 'CANCELLED'
      where q.station_id = st.id and q.status in ('PENDING','APPROVED') and q.expires_at > clock_timestamp()
        and (q.created_by = target or q.credit_account_id = person.account_id or q.driver_id = person.driver_id);
    update public.qr_credentials q set status = 'REVOKED', revoked_at = clock_timestamp()
      where q.organization_id = st.organization_id and q.status = 'ACTIVE'
        and (q.customer_id = person.client_id or q.driver_id = person.driver_id);
    delete from app_private.bunk_collection_matches m where m.station_id = st.id and
      (m.actor = target or m.account_id = person.account_id or exists (
        select from public.qr_credentials q where q.id = m.credential_id and q.driver_id = person.driver_id));
    update app_private.notification_preferences set push_token = null, phone_digest = null, updated_at = now()
      where station_id = st.id and recipient = target;
    update app_private.notification_outbox set status = 'skipped'
      where station_id = st.id and recipient = target and status = 'pending';
  end if;
  if person.assigned_role in ('MANAGER','ATTENDANT') then
    update public.station_memberships set status = desired, updated_by = actor
      where station_id = st.id and organization_id = st.organization_id and user_id = target
        and status in ('ACTIVE','SUSPENDED');
  else
    update public.organization_memberships set status = desired, updated_by = actor
      where organization_id = st.organization_id and user_id = target and status in ('ACTIVE','SUSPENDED');
  end if;
  if not found then raise exception 'BUNK_ACCESS_UNAVAILABLE'; end if;

  insert into public.audit_events(actor_user_id, actor_role, organization_id, station_id, action_category,
    action, entity_type, entity_id, request_id, source_application, before_state, after_state)
  values(actor, 'OWNER', st.organization_id, st.id, 'MEMBERSHIP', 'bunk.set_access', 'station_login',
    target, k, 'station-api', jsonb_build_object('role',person.assigned_role,'active',person.enabled),
    jsonb_build_object('role',person.assigned_role,'active',desired = 'ACTIVE'));
  insert into app_private.bunk_commands(station_id, key, actor, action, digest, result_id, complete)
    values(st.id, k, actor, 'set_access', fingerprint, target, true);
  return jsonb_build_object('id',target);
end;
$$;
revoke all on function app_private.bunk_set_access(public.stations,jsonb) from public, anon, authenticated, service_role;

-- Client role and user ID are never taken from a payload or token metadata.
-- The access probe avoids transferring the station's ledger on every poll.
create function app_private.bunk_access(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  st public.stations;
  ar public.app_role;
  result jsonb;
  members jsonb;
begin
  if actor is null or jsonb_typeof(body) is distinct from 'object' then raise exception 'BUNK_AUTH_REQUIRED'; end if;
  if op = 'state' then
    result := app_private.bunk_command('state',body);
    if result->>'role' = 'OWNER' then
      select * into strict st from public.stations where id = (result->>'stationId')::uuid;
      select coalesce(jsonb_agg(jsonb_build_object(
        'id',m.member, 'role',m.assigned_role, 'active',m.enabled, 'name',p.display_name,
        'phoneLast4',case when u.phone_confirmed_at is not null and u.phone ~ '^[+]?[1-9][0-9]{7,14}$'
                          then right(u.phone,4) end
      ) order by m.assigned_role, p.display_name, m.member), '[]'::jsonb) into members
      from app_private.bunk_access_members(st) m
      join public.profiles p on p.user_id = m.member
      join auth.users u on u.id = m.member and u.deleted_at is null and (u.banned_until is null or u.banned_until <= now());
      result := result || jsonb_build_object('accessMembers', members);
    end if;
    return result;
  end if;
  if body->>'stationId' is null then raise exception 'BUNK_STATION_REQUIRED'; end if;
  select * into st from public.stations where id = (body->>'stationId')::uuid and is_active;
  if not found then raise exception 'BUNK_NO_ACCESS'; end if;
  if app_private.is_organization_owner(st.organization_id) then ar := 'OWNER';
  elsif app_private.is_station_manager(st.id) then ar := 'MANAGER';
  elsif app_private.is_station_attendant(st.id) then ar := 'ATTENDANT';
  elsif exists (select from public.credit_accounts a where a.home_station_id = st.id and a.is_active
                and app_private.is_customer(a.customer_id)) then ar := 'CUSTOMER';
  elsif exists (select from public.credit_accounts a where a.home_station_id = st.id and a.is_active
                and app_private.is_driver_linked_to_customer(a.customer_id)) then ar := 'DRIVER';
  else raise exception 'BUNK_NO_ACCESS';
  end if;
  if op = 'access' then
    return jsonb_build_object('userId',actor,'stationId',st.id,'role',ar);
  elsif op = 'set_access' and ar = 'OWNER' then
    return app_private.bunk_set_access(st,body);
  end if;
  raise exception 'BUNK_FORBIDDEN';
end;
$$;
revoke all on function app_private.bunk_access(text,jsonb) from public, anon, authenticated, service_role;
grant execute on function app_private.bunk_access(text,jsonb) to authenticated;

create or replace function public.bunk(action text, payload jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select case when action in ('state','access','set_access') then app_private.bunk_access(action,payload)
              else app_private.bunk_command(action,payload) end;
$$;
