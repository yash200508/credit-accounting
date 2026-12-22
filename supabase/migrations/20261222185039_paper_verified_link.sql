-- Resolve an unknown paper mobile once, never replace a linked identity. The
-- phone must be verified by Auth. The operation grants no notification consent.
create function app_private.bunk_link_paper_phone(payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=auth.uid();
  st public.stations;
  phone_number text:=regexp_replace(payload->>'phone','[ ()-]','','g');
  requested uuid:=(payload->>'customerId')::uuid;
  request_key uuid:=(payload->>'key')::uuid;
  fingerprint bytea:=sha256(convert_to(payload::text,'UTF8'));
  saved app_private.bunk_commands;
  customer uuid;
  verified uuid;
  linked uuid;
begin
  if actor is null or jsonb_typeof(payload) is distinct from 'object' then
    raise exception 'BUNK_AUTH_REQUIRED';
  end if;
  select s.* into st from public.stations s where s.id=(payload->>'stationId')::uuid and s.is_active
    and app_private.is_organization_owner(s.organization_id);
  if not found then raise exception 'BUNK_FORBIDDEN'; end if;
  if request_key is null then raise exception 'BUNK_KEY_REQUIRED'; end if;
  if phone_number ~ '^[0-9]{10}$' then phone_number:='+91'||phone_number; end if;
  if phone_number is null or phone_number !~ '^[+][1-9][0-9]{7,14}$' then raise exception 'BUNK_INVALID_PHONE'; end if;
  perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
  if not exists(select from public.stations s where s.id=st.id and s.is_active
       and s.organization_id=st.organization_id and app_private.is_organization_owner(s.organization_id)
       for share) then raise exception 'BUNK_FORBIDDEN'; end if;
  select * into saved from app_private.bunk_commands where station_id=st.id and key=request_key;
  if found then
    if saved.actor<>actor or saved.action<>'link_paper_phone' or saved.digest<>fingerprint or not saved.complete then
      raise exception 'BUNK_KEY_CONFLICT';
    end if;
    return jsonb_build_object('id',saved.result_id);
  end if;
  select c.id into customer
    from app_private.bunk_opening_accounts p
    join public.credit_accounts a on a.id=p.account_id and a.home_station_id=p.station_id
    join public.customers c on c.id=a.customer_id and c.home_station_id=st.id and c.organization_id=st.organization_id
    where p.station_id=st.id and a.id=requested and a.is_active and c.status='ACTIVE' and c.auth_user_id is null
      and c.phone='pending:'||st.id::text||':'||p.legacy_id::text
    for update of a,c;
  if not found then raise exception 'BUNK_LINK_UNAVAILABLE'; end if;
  begin
    select u.id into strict verified from auth.users u
      where u.phone in (phone_number,substr(phone_number,2)) and u.phone_confirmed_at is not null
        and u.deleted_at is null and (u.banned_until is null or u.banned_until<=clock_timestamp())
      for update;
  exception when no_data_found or too_many_rows then raise exception 'BUNK_PHONE_NOT_VERIFIED';
  end;
  if exists(select from public.customers c where c.auth_user_id=verified
             or (c.organization_id=st.organization_id and c.phone=phone_number))
      or exists(select from public.customer_drivers d where d.auth_user_id=verified
             or (d.organization_id=st.organization_id and d.phone=phone_number)) then
    raise exception 'BUNK_LINK_UNAVAILABLE';
  end if;
  update public.customers set phone=phone_number,updated_by=actor where id=customer;
  linked:=app_private.bunk_manage(st,'OWNER',null,'link',
    jsonb_build_object('customerId',requested,'role','CUSTOMER','phone',phone_number),
    0,(statement_timestamp() at time zone st.time_zone_name)::date);
  if linked is distinct from customer or not exists(
      select from public.customers where id=customer and auth_user_id=verified
  ) then raise exception 'BUNK_LINK_UNAVAILABLE'; end if;
  insert into public.audit_events(actor_user_id,actor_role,organization_id,station_id,action_category,
      action,entity_type,entity_id,request_id,source_application,after_state)
    values(actor,'OWNER',st.organization_id,st.id,'MEMBERSHIP','bunk.link_paper_phone',
      'credit_account',requested,request_key,'station-api',jsonb_build_object('member',verified));
  insert into app_private.bunk_commands(station_id,key,actor,action,digest,result_id,complete)
    values(st.id,request_key,actor,'link_paper_phone',fingerprint,verified,true);
  return jsonb_build_object('id',verified);
exception when unique_violation then raise exception 'BUNK_LINK_UNAVAILABLE';
end;
$$;
revoke all on function app_private.bunk_link_paper_phone(jsonb) from public, anon, authenticated, service_role;
grant execute on function app_private.bunk_link_paper_phone(jsonb) to authenticated;

create function public.bunk_link_paper_phone(payload jsonb) returns jsonb
language sql security invoker set search_path='' as $$
  select app_private.bunk_link_paper_phone(payload);
$$;
revoke all on function public.bunk_link_paper_phone(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.bunk_link_paper_phone(jsonb) to authenticated;
