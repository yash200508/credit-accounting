-- Due dates and credit policy are independent of the interest grace period.
-- NULL leaves new credit enabled. Zero blocks on the first overdue day.
alter table public.customer_account_settings
  add column block_after_days integer check (block_after_days between 0 and 3650),
  add column overdue_reminders boolean not null default true;

create function app_private.bunk_days_late(account uuid, today date)
returns integer language sql stable set search_path='' as $$
  select greatest(0,today-min(l.source_business_date+cs.due_days))
    from app_private.principal_lots_as_of(account,today) l
    join public.customer_account_settings cs on cs.customer_id=l.customer_id
    where l.source_remaining_principal_paise>0;
$$;

-- Both enqueue and dispatch call this, so payment or opting out cancels stale work.
create or replace function app_private.notification_overdue(account uuid, today date)
returns boolean language sql stable set search_path='' as $$
  select exists(select from public.credit_accounts a
    join public.customer_account_settings cs on cs.customer_id=a.customer_id
    where a.id=account and cs.overdue_reminders and a.is_active
      and app_private.bunk_days_late(account,today)>0);
$$;

create function app_private.bunk_overdue_blocked(account uuid)
returns boolean language sql stable set search_path='' as $$
  select exists(select from public.credit_accounts a
    join public.stations s on s.id=a.home_station_id
    join public.customer_account_settings cs on cs.customer_id=a.customer_id
    where a.id=account and cs.block_after_days is not null
      and app_private.bunk_days_late(a.id,(statement_timestamp() at time zone s.time_zone_name)::date)>cs.block_after_days);
$$;

-- Keep the existing authorization, idempotency and audit paths for terms and identity linking.
alter function app_private.bunk_manage(public.stations,public.app_role,uuid,text,jsonb,bigint,date)
  rename to bunk_manage_before_collections;
create function app_private.bunk_manage(st public.stations, ar public.app_role, my_account uuid,
  op text, body jsonb, ceiling_paise bigint, business_day date)
returns uuid language plpgsql set search_path='' as $$
declare
  target uuid;
  before_terms jsonb;
  after_terms jsonb;
  cid uuid;
begin
  target:=app_private.bunk_manage_before_collections(st,ar,my_account,op,body,ceiling_paise,business_day);
  if op='link' and body->>'role'='CUSTOMER' and body?'customerId' then
    if not exists(select from public.credit_accounts a where a.id=(body->>'customerId')::uuid
        and a.customer_id=target and a.is_active and a.home_station_id=st.id) then
      raise exception 'BUNK_LINK_UNAVAILABLE';
    end if;
  end if;
  if op='terms' and ar='OWNER' and body ?| array['blockAfterDays','overdueReminders'] then
    if (body->>'blockAfterDays' is not null and
        (jsonb_typeof(body->'blockAfterDays')<>'number' or body->>'blockAfterDays' !~ '^[0-9]{1,4}$'
          or (body->>'blockAfterDays')::integer>3650))
      or (body?'overdueReminders' and jsonb_typeof(body->'overdueReminders')<>'boolean') then
      raise exception 'BUNK_INVALID_TERMS';
    end if;
    select a.customer_id,jsonb_build_object('blockAfterDays',cs.block_after_days,'overdueReminders',cs.overdue_reminders)
      into strict cid,before_terms from public.credit_accounts a
      join public.customer_account_settings cs on cs.customer_id=a.customer_id
      where a.id=target and a.home_station_id=st.id;
    update public.customer_account_settings set
      block_after_days=case when body?'blockAfterDays' then (body->>'blockAfterDays')::integer else block_after_days end,
      overdue_reminders=coalesce((body->>'overdueReminders')::boolean,overdue_reminders)
      where customer_id=cid
      returning jsonb_build_object('blockAfterDays',block_after_days,'overdueReminders',overdue_reminders) into after_terms;
    if before_terms is distinct from after_terms then
      insert into public.audit_events(actor_user_id,actor_role,organization_id,station_id,action_category,
        action,entity_type,entity_id,request_id,source_application,before_state,after_state)
        values(auth.uid(),ar,st.organization_id,st.id,'SYSTEM','bunk.collections','credit_account',
          target,(body->>'key')::uuid,'station-api',before_terms,after_terms);
    end if;
  end if;
  return target;
end;
$$;

-- Decorate only the accounts that the existing state policy made visible.
alter function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz)
  rename to bunk_state_before_collections;
create function app_private.bunk_state(
  st public.stations, ar public.app_role, my_account uuid, my_driver uuid,
  ceiling_paise bigint, before_time timestamptz
) returns jsonb language plpgsql stable set search_path='' as $$
declare
  result jsonb:=app_private.bunk_state_before_collections(st,ar,my_account,my_driver,ceiling_paise,before_time);
  rows_with_terms jsonb;
begin
  if ar not in ('OWNER','MANAGER','CUSTOMER') then return result; end if;
  select jsonb_agg(item||jsonb_build_object(
    'daysLate',case when (item->>'principal')::bigint>0 then app_private.bunk_days_late(a.id,
      (statement_timestamp() at time zone st.time_zone_name)::date) else 0 end,
    'blockAfterDays',cs.block_after_days,'overdueReminders',cs.overdue_reminders,
    'loginLinked',c.auth_user_id is not null) order by ord)
    into rows_with_terms from jsonb_array_elements(result->'customers') with ordinality as x(item,ord)
    join public.credit_accounts a on a.id=(item->>'id')::uuid and a.home_station_id=st.id
    join public.customers c on c.id=a.customer_id
    join public.customer_account_settings cs on cs.customer_id=c.id;
  return jsonb_set(result,'{customers}',coalesce(rows_with_terms,'[]'));
end;
$$;

-- Applies to new QR requests, decisions, advances, redemption and start of dispensing.
create or replace function app_private.bunk_check_spend(
  st public.stations, acc public.credit_accounts, approver uuid,
  driver uuid, amount bigint, exclude_request uuid
) returns void language plpgsql set search_path='' as $$
declare
  cap public.driver_permissions;
  day_start timestamptz:=date_trunc('day',clock_timestamp(),st.time_zone_name);
  today date:=(clock_timestamp() at time zone 'UTC')::date;
  driver_used numeric;
begin
  perform 1 from public.credit_accounts a join public.customers c on c.id=a.customer_id
    join public.organization_memberships m on m.user_id=c.auth_user_id and m.organization_id=c.organization_id
    join public.role_assignments ra on ra.user_id=m.user_id and ra.organization_id=m.organization_id
    where a.id=acc.id and a.is_active and a.home_station_id=st.id and c.status='ACTIVE'
      and m.status='ACTIVE' and ra.role='CUSTOMER' and (approver is null or approver=c.auth_user_id)
    for update of a;
  if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
  if app_private.bunk_overdue_blocked(acc.id) then raise exception 'BUNK_OVERDUE_BLOCKED'; end if;
  if amount is null or amount<=0 or amount+app_private.bunk_reserved(acc.id,exclude_request)>
      (select available_credit_paise from app_private.calculate_credit_account_balance(acc.id))
    then raise exception 'BUNK_INSUFFICIENT_CREDIT'; end if;
  if driver is not null then
    select dp.* into cap from public.driver_permissions dp join public.customer_drivers d on d.id=dp.driver_id
      where dp.driver_id=driver and dp.customer_id=acc.customer_id and d.status='ACTIVE'
        and dp.valid_from<=today and (dp.expires_on is null or dp.expires_on>=today)
        -- An unlinked driver has no QR account but can present a customer-issued voucher.
        and (d.auth_user_id is null or exists (
          select from public.organization_memberships m join public.role_assignments ra
            on ra.user_id=m.user_id and ra.organization_id=m.organization_id
          where m.organization_id=d.organization_id and m.user_id=d.auth_user_id
            and m.status='ACTIVE' and ra.role='DRIVER'));
    if not found then raise exception 'BUNK_DRIVER_UNAVAILABLE'; end if;
    select coalesce(sum(b.amount_paise),0) into driver_used from app_private.bunk_bills b
      where b.driver_id=driver and b.created_at>=day_start;
    select driver_used + coalesce(sum(q.amount_paise),0) into driver_used from app_private.bunk_requests q
      where q.driver_id=driver and q.id is distinct from exclude_request
        and (q.status='DISPENSING' or (q.status='APPROVED' and q.expires_at>clock_timestamp()));
    if amount>cap.transaction_limit_paise or driver_used+amount>cap.daily_limit_paise
      then raise exception 'BUNK_DRIVER_LIMIT'; end if;
  end if;
end;
$$;
revoke all on function app_private.bunk_check_spend(public.stations,public.credit_accounts,uuid,uuid,bigint,uuid)
  from public,anon,authenticated,service_role;

-- The older public posting function is also callable by eligible staff. A fill
-- already started before a local date change may finish against its own bill.
create function app_private.bunk_overdue_posting() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if app_private.bunk_overdue_blocked(new.credit_account_id) and not exists(
    select from app_private.bunk_bills b join app_private.bunk_requests r on r.id=b.request_id
    where b.transaction_id=new.transaction_id and b.station_id=new.station_id
      and b.credit_account_id=new.credit_account_id and b.created_by=new.created_by
      and r.status='COMPLETED' and r.id::text=new.source_reference
  ) then raise exception 'BUNK_OVERDUE_BLOCKED'; end if;
  return null;
end;
$$;
create constraint trigger check_overdue_posting after insert on public.fuel_credit_sales
  deferrable initially deferred for each row execute function app_private.bunk_overdue_posting();

revoke all on function app_private.bunk_days_late(uuid,date),app_private.bunk_overdue_blocked(uuid),
  app_private.bunk_overdue_posting(),app_private.notification_overdue(uuid,date),
  app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz),
  app_private.bunk_manage(public.stations,public.app_role,uuid,text,jsonb,bigint,date)
  from public,anon,authenticated,service_role;
