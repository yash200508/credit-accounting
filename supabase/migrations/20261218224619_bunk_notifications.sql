-- Financial transactions queue only opaque identifiers. No network calls or OTPs in the database.
create table app_private.notification_preferences (
  station_id uuid not null references public.stations,
  recipient uuid not null references auth.users on delete cascade,
  language text not null default 'en' check (language in ('en','te')),
  phone_digest bytea, -- consent is invalidated when the verified Auth phone changes
  push_token text check (length(push_token) between 40 and 512 and push_token ~ '^[A-Za-z0-9_:.-]+$'),
  updated_at timestamptz not null default now(),
  primary key(station_id, recipient)
);
create unique index notification_device on app_private.notification_preferences(station_id,push_token)
  where push_token is not null;
create index notification_user on app_private.notification_preferences(recipient);
create table app_private.notification_settings (
  station_id uuid primary key references public.stations,
  alert_paise bigint not null default 50000 check (alert_paise between 0 and 100000000),
  -- Example amount for estimates only, in thousandths of a rupee.
  rate_milli_inr integer not null default 115 check (rate_milli_inr between 0 and 100000),
  reorder_ml bigint not null default 1000000 check (reorder_ml between 0 and 10000000000)
);
create table app_private.notification_outbox (
  id bigint generated always as identity primary key,
  station_id uuid not null,
  recipient uuid not null,
  channel text not null check (channel in ('push','whatsapp')),
  kind text not null check (kind in ('approval','receipt','repayment','reminder','attendance','stock','summary','decision','budget')),
  source uuid not null,
  period date not null,
  account_id uuid references public.credit_accounts,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  status text not null default 'pending' check (status in ('pending','sending','sent','failed','skipped','unknown')),
  cost_milli_inr integer not null default 0,
  foreign key(station_id,recipient) references app_private.notification_preferences on delete cascade,
  unique (station_id,recipient,kind,source,period,channel)
);
create index notification_pending on app_private.notification_outbox(id) where status='pending';
create index notification_inflight on app_private.notification_outbox(claimed_at) where status='sending';
create index notification_month on app_private.notification_outbox(station_id,claimed_at) where claimed_at is not null;
create index notification_account on app_private.notification_outbox(account_id) where account_id is not null;
create table app_private.notification_otp (
  request_digest bytea primary key,
  created_at timestamptz not null default now(),
  status text not null check (status in ('sending','sent','failed','unknown'))
);
create index notification_otp_retention on app_private.notification_otp(created_at);
do $$
declare t text;
begin
  foreach t in array array['notification_preferences','notification_settings','notification_outbox','notification_otp'] loop
    execute format('alter table app_private.%I enable row level security',t);
    execute format('alter table app_private.%I force row level security',t);
    execute format('revoke all on app_private.%I from public, anon, authenticated, service_role',t);
  end loop;
end;
$$;

-- Recheck live membership on enqueue AND dispatch. No JWT meta-data or user-selected recipient.
create function app_private.notification_allowed(
  st uuid, uid uuid, wanted public.app_role[], account uuid default null
) returns boolean language sql stable set search_path='' as $$
  select exists(
    select 1 from public.stations s
    join public.organizations o on o.id=s.organization_id and o.is_active
    join public.organization_memberships m on m.organization_id=o.id and m.status='ACTIVE'
    join auth.users u on u.id=m.user_id and u.deleted_at is null and (u.banned_until is null or u.banned_until<=now())
    join public.role_assignments r on r.user_id=u.id and r.organization_id=o.id
    where s.id=st and s.is_active and u.id=uid and r.role=any(wanted) and (
      (r.role='OWNER' and r.station_id is null) or
      (r.role in ('ATTENDANT','MANAGER') and r.station_id=st and exists (
        select 1 from public.station_memberships sm where sm.station_id=st and sm.user_id=uid
          and sm.organization_id=o.id and sm.status='ACTIVE')) or
      (r.role='CUSTOMER' and r.station_id is null and exists (
        select 1 from public.credit_accounts a join public.customers c on c.id=a.customer_id
        where c.auth_user_id=uid and c.organization_id=o.id and c.status='ACTIVE'
          and a.home_station_id=st and a.is_active and (account is null or a.id=account)))
    ));
$$;
create function app_private.notification_usage(st uuid)
returns jsonb language sql stable set search_path='' as $$
  with usage as (
    select count(*) filter(where j.channel='push' and j.status='sent') as push,
      count(*) filter(where j.channel='whatsapp' and j.status='sent') as wa,
      count(*) filter(where j.status in ('failed','unknown')) as failed,
      ceil(coalesce(sum(j.cost_milli_inr) filter(where j.status='sent'),0)/10.0) as estimate
    from app_private.notification_outbox j join public.stations s on s.id=j.station_id
    where j.station_id=st and j.claimed_at>=date_trunc('month',now(),s.time_zone_name)
  ), settings as (
    select coalesce((select alert_paise from app_private.notification_settings where station_id=st),50000) as threshold
  )
  select jsonb_build_object('push',push,'whatsapp',wa,'failed',failed,'estimatedPaise',estimate,
    'alertPaise',threshold,'alert',threshold>0 and estimate>=threshold) from usage,settings;
$$;
create function app_private.notification_settings_api(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  st uuid:=(body->>'stationId')::uuid;
  uid uuid:=auth.uid();
  is_owner boolean:=app_private.notification_allowed(st,uid,'{OWNER}');
  is_customer boolean:=app_private.notification_allowed(st,uid,'{CUSTOMER}');
  pref app_private.notification_preferences;
  verified bytea;
begin
  if uid is null or not (is_owner or is_customer or app_private.notification_allowed(st,uid,'{MANAGER,ATTENDANT}')
    or exists(select 1 from public.credit_accounts a join public.stations s on s.id=a.home_station_id
      where s.id=st and s.is_active and a.is_active and app_private.is_driver_linked_to_customer(a.customer_id)))
    then raise exception 'BUNK_NO_ACCESS'; end if;
  if is_customer then
    select sha256(convert_to(phone,'UTF8')) into verified from auth.users
      where id=uid and phone_confirmed_at is not null and phone ~ '^[+]?[1-9][0-9]{7,14}$';
  end if;
  if op='preferences' then
    if (body->>'whatsapp')::boolean and verified is null then raise exception 'BUNK_CONFIRMED_CUSTOMER_REQUIRED'; end if;
    if body->>'pushToken' is not null then
      update app_private.notification_preferences set push_token=null
        where station_id=st and recipient<>uid and push_token=body->>'pushToken';
    end if;
    insert into app_private.notification_preferences as p(station_id,recipient,language,phone_digest,push_token)
    values(st,uid,coalesce(body->>'language','en'),case when (body->>'whatsapp')::boolean then verified end,
      case when not coalesce((body->>'clearPush')::boolean,false) then body->>'pushToken' end)
    on conflict (station_id,recipient) do update set
      language=coalesce(body->>'language',p.language),
      phone_digest=case when body?'whatsapp' then excluded.phone_digest else p.phone_digest end,
      push_token=case when (body->>'clearPush')::boolean then null else coalesce(excluded.push_token,p.push_token) end,
      updated_at=now();
    update app_private.notification_outbox set status='skipped' where station_id=st and recipient=uid and status='pending'
      and ((channel='whatsapp' and (body->>'whatsapp')::boolean=false)
        or (channel='push' and (body->>'clearPush')::boolean));
  elsif op='budget' and is_owner then
    insert into app_private.notification_settings as s(station_id,alert_paise,rate_milli_inr,reorder_ml)
    values(st,(body->>'alertPaise')::bigint,coalesce((body->>'rateMilliInr')::integer,115),
      coalesce((body->>'reorderMl')::bigint,1000000))
    on conflict(station_id) do update set alert_paise=excluded.alert_paise,
      rate_milli_inr=coalesce((body->>'rateMilliInr')::integer,s.rate_milli_inr),
      reorder_ml=coalesce((body->>'reorderMl')::bigint,s.reorder_ml);
  elsif op is distinct from 'state' then raise exception 'BUNK_NO_ACCESS';
  end if;
  select * into pref from app_private.notification_preferences where station_id=st and recipient=uid;
  return jsonb_build_object('language',coalesce(pref.language,'en'),'push',pref.push_token is not null,
    'whatsapp',coalesce(pref.phone_digest=verified,false),
    'usage',case when is_owner then app_private.notification_usage(st) end);
end;
$$;
create function public.bunk_notifications(action text,payload jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select app_private.notification_settings_api(action,payload);
$$;

create function app_private.notification_enqueue(
  st uuid, event text, source_id uuid, account uuid default null, to_user uuid default null,
  deadline timestamptz default now()+interval '24 hours'
) returns void language sql set search_path='' as $$
  insert into app_private.notification_outbox(station_id,recipient,channel,kind,source,period,account_id,expires_at)
  select st,p.recipient,ch,event,source_id,
    case when event='budget' then date_trunc('month',now() at time zone s.time_zone_name)::date
      when event='reminder' then date_trunc('week',now() at time zone s.time_zone_name)::date
      else (now() at time zone s.time_zone_name)::date end,account,deadline
  from app_private.notification_preferences p join public.stations s on s.id=p.station_id
    cross join unnest(array['push','whatsapp']) ch
  where p.station_id=st and (to_user is null or p.recipient=to_user)
    and ((ch='push' and p.push_token is not null) or
      (ch='whatsapp' and account is not null and p.phone_digest is not null))
    and app_private.notification_allowed(st,p.recipient,
      case when account is not null then '{CUSTOMER}'::public.app_role[]
           when event='decision' then '{OWNER,MANAGER,ATTENDANT}'::public.app_role[]
           when event in ('summary','budget') then '{OWNER}'::public.app_role[]
           else '{OWNER,MANAGER}'::public.app_role[] end,account)
  on conflict do nothing;
$$;
create function app_private.notification_event()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='bunk_requests' then
    if tg_op='INSERT' then
      perform app_private.notification_enqueue(new.station_id,'approval',new.id,new.credit_account_id,null,new.expires_at);
    elsif new.status in ('APPROVED','REJECTED') and old.status='PENDING' then
      perform app_private.notification_enqueue(new.station_id,'decision',new.id,null,new.created_by,new.expires_at);
    end if;
  elsif tg_table_name='bunk_bills' then
    if new.method='CREDIT' then
      perform app_private.notification_enqueue(new.station_id,'receipt',new.id,new.credit_account_id);
    end if;
  elsif tg_table_name='bunk_products' then
    if new.stock_ml<old.stock_ml and new.stock_ml<=coalesce(
      (select reorder_ml from app_private.notification_settings where station_id=new.station_id),1000000)
    then perform app_private.notification_enqueue(new.station_id,'stock',new.fuel_product_id);
    end if;
  elsif new.kind='REPAYMENT' then
    perform app_private.notification_enqueue(new.station_id,'repayment',new.id,new.credit_account_id);
  elsif new.kind in ('CHECK_IN','CHECK_OUT') then
    perform app_private.notification_enqueue(new.station_id,'attendance',new.id);
  elsif new.kind='DAY_CLOSE' then
    perform app_private.notification_enqueue(new.station_id,'summary',new.id);
  end if;
  return new;
end;
$$;
create trigger notify_request after insert or update of status on app_private.bunk_requests
  for each row execute function app_private.notification_event();
create trigger notify_bill after insert on app_private.bunk_bills
  for each row execute function app_private.notification_event();
create trigger notify_entry after insert on app_private.bunk_entries
  for each row execute function app_private.notification_event();
create trigger notify_stock after update of stock_ml on app_private.bunk_products
  for each row execute function app_private.notification_event();

create function app_private.notification_overdue(account uuid, today date)
returns boolean language sql stable set search_path='' as $$
  select exists(
    select 1 from app_private.principal_lots_as_of(account,today) l
    join public.customer_account_settings cs on cs.customer_id=l.customer_id
    where l.source_remaining_principal_paise>0 and l.source_business_date+cs.due_days<today
  );
$$;

-- Keep worker access out of PostgREST. Grant a dedicated DB login only USAGE on app_private
-- and EXECUTE on this one function at deployment. Even service_role has no access by default.
create function app_private.notification_worker(op text, body jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  j app_private.notification_outbox;
  dest text;
  lang text;
  zone text;
  digest bytea;
  result text;
  account record;
begin
  if op in ('otp_claim','otp_finish') then
    if coalesce(body->>'event','') !~ '^[A-Za-z0-9_-]{1,200}$' then raise exception 'Invalid event'; end if;
    digest:=sha256(convert_to(body->>'event','UTF8'));
    if op='otp_claim' then
      insert into app_private.notification_otp(request_digest,status) values(digest,'sending') on conflict do nothing;
      if found then return '"claimed"'; end if;
    else
      update app_private.notification_otp set status=body->>'status'
        where request_digest=digest and status='sending' and body->>'status' in ('sent','failed','unknown');
    end if;
    select status into result from app_private.notification_otp where request_digest=digest;
    return to_jsonb(result);
  elsif op='push_ready' then
    return to_jsonb(exists(select from app_private.notification_outbox
      where status='pending' and channel='push' and expires_at>now()));
  elsif op='daily' then
    -- Run once per station morning. Daily replays produce at most one reminder per account and ISO week.
    for account in
      select a.id,a.home_station_id as st,(now() at time zone s.time_zone_name)::date as today
      from public.credit_accounts a join public.stations s on s.id=a.home_station_id and s.is_active
      join public.customers c on c.id=a.customer_id
      join app_private.notification_preferences p on p.recipient=c.auth_user_id and p.station_id=s.id
      where a.is_active and (p.push_token is not null or p.phone_digest is not null)
        and exists (select 1 from app_private.bunk_products bp where bp.station_id=s.id)
    loop
      if app_private.notification_overdue(account.id,account.today) then
        perform app_private.notification_enqueue(account.st,'reminder',account.id,account.id);
      end if;
    end loop;
    update app_private.notification_otp set status='unknown'
      where status='sending' and created_at<now()-interval '5 minutes';
    update app_private.notification_outbox set status='unknown'
      where status='sending' and claimed_at<now()-interval '5 minutes';
    update app_private.notification_outbox set status='skipped'
      where status='pending' and expires_at<=clock_timestamp();
    delete from app_private.notification_otp where created_at<now()-interval '90 days';
    delete from app_private.notification_outbox where created_at<now()-interval '90 days';
    return '{}';
  elsif op='finish' then
    update app_private.notification_outbox set status=body->>'status'
      where id=(body->>'id')::bigint and status='sending' and body->>'status' in ('sent','failed','unknown')
      returning * into j;
    if found and j.channel='whatsapp' and j.status='sent' then
      perform pg_advisory_xact_lock(hashtextextended(j.station_id::text,422));
      if (app_private.notification_usage(j.station_id)->>'alert')::boolean then
        perform app_private.notification_enqueue(j.station_id,'budget',j.station_id);
      end if;
    end if;
    return '{}';
  elsif op is distinct from 'claim' then raise exception 'Invalid operation';
  end if;

  -- Never resend ambiguous transport outcomes. Each call claims just one job before network I/O.
  update app_private.notification_outbox set status='unknown'
    where status='sending' and claimed_at<now()-interval '5 minutes';
  update app_private.notification_outbox set status='skipped'
    where status='pending' and expires_at<=clock_timestamp();
  for j in select * from app_private.notification_outbox
    where status='pending' and channel in (select jsonb_array_elements_text(body->'channels'))
    order by (kind='approval') desc,id limit 30 for update skip locked
  loop
    select case when j.channel='push' then p.push_token
       when p.phone_digest=sha256(convert_to(u.phone,'UTF8')) and u.phone_confirmed_at is not null
         then u.phone end,p.language,s.time_zone_name into dest,lang,zone
    from app_private.notification_preferences p join auth.users u on p.recipient=u.id
    join public.stations s on p.station_id=s.id
    where p.station_id=j.station_id and p.recipient=j.recipient;

    if dest is null or not app_private.notification_allowed(j.station_id,j.recipient,
      case when j.account_id is not null then '{CUSTOMER}'::public.app_role[]
           when j.kind='decision' then '{OWNER,MANAGER,ATTENDANT}'::public.app_role[]
           when j.kind in ('summary','budget') then '{OWNER}'::public.app_role[]
           else '{OWNER,MANAGER}'::public.app_role[] end,j.account_id)
      or (j.kind='approval' and not exists(
        select from app_private.bunk_requests where id=j.source and status='PENDING' and expires_at>clock_timestamp()))
      or (j.kind='reminder' and not app_private.notification_overdue(j.account_id,(now() at time zone zone)::date))
      or (j.kind='decision' and not exists (
        select from app_private.bunk_requests where id=j.source and status in ('APPROVED','REJECTED')))
      or (j.kind='receipt' and exists (
        select from app_private.bunk_bills b join public.financial_reversals r on r.original_transaction_id=b.transaction_id
          where b.id=j.source))
      or (j.kind='repayment' and exists (
        select from app_private.bunk_entries e join public.financial_reversals r on r.original_transaction_id=e.transaction_id
          where e.id=j.source))
    then
      update app_private.notification_outbox set status='skipped' where id=j.id;
      continue;
    end if;
    update app_private.notification_outbox set claimed_at=clock_timestamp(),status='sending',
      cost_milli_inr=case when channel='whatsapp' then coalesce(
        (select rate_milli_inr from app_private.notification_settings where station_id=j.station_id),115) else 0 end
      where id=j.id;
    return jsonb_build_object('id',j.id::text,'channel',j.channel,'kind',j.kind,'language',lang,
      'destination',dest,'expires',j.expires_at);
  end loop;
  return null;
end;
$$;

revoke all on function
  app_private.notification_allowed(uuid,uuid,public.app_role[],uuid),
  app_private.notification_usage(uuid),
  app_private.notification_settings_api(text,jsonb),
  app_private.notification_enqueue(uuid,text,uuid,uuid,uuid,timestamptz),
  app_private.notification_event(),
  app_private.notification_overdue(uuid,date),
  app_private.notification_worker(text,jsonb),
  public.bunk_notifications(text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.bunk_notifications(text,jsonb),
  app_private.notification_settings_api(text,jsonb) to authenticated;
