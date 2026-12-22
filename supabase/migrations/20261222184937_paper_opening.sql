-- A single immutable, owner-reviewed paper register per station.
-- Old principal enters the existing FIFO adjustment path. Old interest is a
-- receivable offset against opening equity, never current income or cash.
alter type public.ledger_transaction_type add value 'OPENING_INTEREST';
alter type public.ledger_account_code add value 'OPENING_EQUITY';

create table app_private.bunk_opening_batches (
  station_id uuid primary key references public.stations,
  batch_id uuid not null unique default gen_random_uuid(),
  owner_id uuid not null references auth.users,
  loaded_by text not null default session_user,
  loaded_at timestamptz not null default statement_timestamp(),
  cutover date not null,
  source_sha256 text not null check (source_sha256 ~ '^[0-9a-f]{64}$'),
  payload_sha256 bytea not null check (octet_length(payload_sha256)=32)
);
create table app_private.bunk_opening_accounts (
  account_id uuid primary key references public.credit_accounts,
  station_id uuid not null references app_private.bunk_opening_batches,
  legacy_id bigint not null check (legacy_id>0),
  principal_paise bigint not null check (principal_paise>=0),
  book_ref text not null check (length(btrim(book_ref)) between 1 and 160 and book_ref !~ '[[:cntrl:]]'),
  interest_paise bigint not null check (interest_paise between 0 and 100000000000),
  interest_transaction_id uuid unique references public.ledger_transactions,
  unique(station_id,legacy_id),
  unique(station_id,account_id),
  check ((interest_paise>0)=(interest_transaction_id is not null))
);
create table app_private.bunk_opening_lots (
  transaction_id uuid primary key references app_private.bunk_adjustments,
  station_id uuid not null,
  account_id uuid not null,
  legacy_transaction bigint not null check (legacy_transaction>0),
  debit_date date not null,
  unique(account_id,legacy_transaction),
  foreign key(station_id,account_id) references app_private.bunk_opening_accounts(station_id,account_id)
);
create index bunk_opening_lots_account on app_private.bunk_opening_lots(account_id,debit_date);
alter table app_private.bunk_opening_batches enable row level security;
alter table app_private.bunk_opening_batches force row level security;
alter table app_private.bunk_opening_accounts enable row level security;
alter table app_private.bunk_opening_accounts force row level security;
alter table app_private.bunk_opening_lots enable row level security;
alter table app_private.bunk_opening_lots force row level security;
revoke all on app_private.bunk_opening_batches, app_private.bunk_opening_accounts,
  app_private.bunk_opening_lots from public, anon, authenticated, service_role;
create trigger immutable before update or delete on app_private.bunk_opening_batches
  for each row execute function app_private.reject_financial_mutation();
create trigger immutable before update or delete on app_private.bunk_opening_accounts
  for each row execute function app_private.reject_financial_mutation();
create trigger immutable before update or delete on app_private.bunk_opening_lots
  for each row execute function app_private.reject_financial_mutation();

-- Keep actual postings on cutover, so the scheduler cannot generate pre-cutover
-- interest. Retain each unpaid debit's original age for due dates and grace.
-- Imports use AFTER_GRACE_ONLY and are posted in source FIFO order.
alter function app_private.principal_lots_as_of(uuid,date) rename to posted_principal_lots_as_of;
create function app_private.principal_lots_as_of(
  target_credit_account_id uuid, target_business_date date
)
returns table (
  organization_id uuid, station_id uuid, customer_id uuid, source_transaction_id uuid,
  source_business_date date, source_occurred_at timestamptz, source_principal_paise bigint,
  source_remaining_principal_paise bigint, source_policy_id uuid, grace_days integer,
  grace_policy public.interest_grace_policy_type, eligibility_business_date date
)
language sql stable security invoker set search_path='' as $$
  select p.organization_id, p.station_id, p.customer_id, p.source_transaction_id,
         coalesce(l.debit_date,p.source_business_date), p.source_occurred_at,
         p.source_principal_paise, p.source_remaining_principal_paise, p.source_policy_id,
         p.grace_days, p.grace_policy, coalesce(l.debit_date+p.grace_days,p.eligibility_business_date)
  from app_private.posted_principal_lots_as_of(target_credit_account_id,target_business_date) p
  left join app_private.bunk_opening_lots l on l.transaction_id=p.source_transaction_id
    and l.account_id=target_credit_account_id
  order by p.source_business_date, p.source_occurred_at, p.source_transaction_id;
$$;
revoke all on function app_private.principal_lots_as_of(uuid,date),
  app_private.posted_principal_lots_as_of(uuid,date) from public, anon, authenticated, service_role;

create function app_private.check_opening_interest() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if not exists (
    select from app_private.bunk_opening_accounts a
    join app_private.bunk_opening_batches b on b.station_id=a.station_id
    join public.ledger_entries e on e.transaction_id=a.interest_transaction_id
    where a.interest_transaction_id=new.id and a.account_id=new.credit_account_id
      and a.station_id=new.station_id and b.cutover=new.business_date
      and b.owner_id=new.created_by and a.interest_paise=new.amount_paise
    group by a.account_id
    having count(*)=2
      and count(*) filter(where e.account_code='CUSTOMER_INTEREST_RECEIVABLE' and e.direction='DEBIT')=1
      and count(*) filter(where e.account_code='OPENING_EQUITY' and e.direction='CREDIT')=1
  ) then raise exception 'INVALID_OPENING_INTEREST'; end if;
  return null;
end;
$$;
revoke all on function app_private.check_opening_interest() from public, anon, authenticated, service_role;
create constraint trigger require_opening_interest after insert on public.ledger_transactions
  deferrable initially deferred for each row
  when (new.transaction_type::text='OPENING_INTEREST')
  execute function app_private.check_opening_interest();

-- Called by the private owner history loader after ledger validation. A station
-- row lock serializes complete retries. No Auth users, sessions or links are created.
create function app_private.open_paper(target_station uuid, approving_owner uuid, payload jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare
  st public.stations;
  previous app_private.bunk_opening_batches;
  batch uuid;
  digest bytea:=sha256(convert_to(payload::text,'UTF8'));
  cutover_day date:=(payload->>'cutover')::date;
  row_data record;
  lot record;
  cust uuid;
  acc uuid;
  tx uuid;
  int_tx uuid;
  principal bigint;
  rate numeric;
  last_day date;
  position_in_lots bigint;
  time_of_post timestamptz;
begin
  if approving_owner is null or approving_owner is distinct from auth.uid() then
    raise exception 'OPENING_OWNER_OR_STATION';
  end if;
  select s.* into st from public.stations s
    join public.organizations o on o.id=s.organization_id and o.is_active
    join public.organization_memberships m on m.organization_id=o.id
      and m.user_id=approving_owner and m.status='ACTIVE'
    join public.role_assignments r on r.organization_id=o.id
      and r.user_id=m.user_id and r.role='OWNER'
    where s.id=target_station and s.is_active for update of s for share of o,m,r;
  if not found or not app_private.is_organization_owner(st.organization_id) then
    raise exception 'OPENING_OWNER_OR_STATION';
  end if;
  select * into previous from app_private.bunk_opening_batches where station_id=st.id;
  if found then
    if previous.payload_sha256 is distinct from digest or previous.owner_id<>approving_owner then
      raise exception 'OPENING_ALREADY_EXISTS';
    end if;
    return previous.batch_id;
  end if;
  if cutover_day is distinct from (statement_timestamp() at time zone st.time_zone_name)::date
     or jsonb_typeof(payload->'accounts') is distinct from 'array'
     or jsonb_array_length(payload->'accounts')=0 then raise exception 'OPENING_BAD_BATCH'; end if;
  if exists (select from public.customers where home_station_id=st.id)
     or exists (select from public.credit_accounts where home_station_id=st.id)
     or exists (select from public.ledger_transactions where station_id=st.id)
     or exists (select from app_private.bunk_entries where station_id=st.id)
     or exists (select from app_private.bunk_shifts where station_id=st.id)
     or exists (select from app_private.bunk_bills where station_id=st.id) then
    raise exception 'OPENING_REQUIRES_EMPTY_STATION';
  end if;
  insert into app_private.bunk_opening_batches(station_id,owner_id,cutover,source_sha256,payload_sha256)
    values(st.id,approving_owner,cutover_day,coalesce(payload->>'sourceSha256',encode(digest,'hex')),digest)
    returning batch_id into batch;
  for row_data in
    select * from jsonb_to_recordset(payload->'accounts') as a(
      "legacyId" bigint, name text, phone text, active boolean, "limitPaise" bigint,
      "dueDays" integer, "graceDays" integer, "rateBps" integer, "principalPaise" bigint,
      "bookRef" text, "interestPaise" bigint, lots jsonb
    )
  loop
    row_data.active:=coalesce(row_data.active,true);
    if row_data.name is null or length(btrim(row_data.name)) not between 1 and 100
       or row_data.name ~ '[[:cntrl:]]' or row_data.phone is null
       or (row_data.phone<>'' and row_data.phone !~ '^\+[1-9][0-9]{7,14}$') or (not row_data.active and (row_data."principalPaise">0 or row_data."interestPaise">0))
       or row_data."limitPaise" not between 0 and 100000000000
       or row_data."principalPaise" not between 0 and row_data."limitPaise"
       or row_data."interestPaise" not between 0 and 100000000000
       or jsonb_typeof(row_data.lots) is distinct from 'array'
       or exists (select from public.customer_drivers d
                  where d.organization_id=st.organization_id and d.phone=row_data.phone) then
      raise exception 'OPENING_INVALID_PROFILE';
    end if;
    -- Only the dedicated owner operation can replace this non-dialable marker.
    if row_data.phone='' then
      row_data.phone:='pending:'||st.id::text||':'||row_data."legacyId"::text;
    end if;
    rate:=row_data."rateBps"::numeric/10000;
    insert into public.customers(organization_id,home_station_id,first_name,last_name,display_name,
                                  phone,status,created_by,updated_by)
      values(st.organization_id,st.id,split_part(row_data.name,' ',1),
        coalesce(nullif(btrim(substr(row_data.name,length(split_part(row_data.name,' ',1))+1)),''),'-'),
        row_data.name,row_data.phone,(case when row_data.active then 'ACTIVE' else 'INACTIVE' end)::public.customer_status,
        approving_owner,approving_owner) returning id into cust;
    insert into public.credit_accounts(organization_id,customer_id,home_station_id,is_active,created_by,updated_by)
      values(st.organization_id,cust,st.id,row_data.active,approving_owner,approving_owner)
      returning id into acc;
    insert into public.customer_account_settings(organization_id,customer_id,credit_limit_paise,
        default_annual_interest_rate,due_days,grace_days,created_by,updated_by)
      values(st.organization_id,cust,row_data."limitPaise",rate,row_data."dueDays",
        row_data."graceDays",approving_owner,approving_owner);
    insert into public.interest_policies(organization_id,customer_id,annual_rate,grace_days,
        interest_enabled,effective_from,created_by,updated_by)
      values(st.organization_id,cust,rate,row_data."graceDays",rate>0,cutover_day,approving_owner,approving_owner);
    int_tx:=null;
    if row_data."interestPaise">0 then
      insert into public.ledger_transactions(organization_id,station_id,credit_account_id,customer_id,
          transaction_type,status,amount_paise,created_by,occurred_at)
        values(st.organization_id,st.id,acc,cust,'OPENING_INTEREST','POSTED',
          row_data."interestPaise",approving_owner,statement_timestamp()) returning id into int_tx;
      insert into public.ledger_entries(organization_id,transaction_id,account_code,direction,amount_paise)
        values(st.organization_id,int_tx,'CUSTOMER_INTEREST_RECEIVABLE','DEBIT',row_data."interestPaise"),
              (st.organization_id,int_tx,'OPENING_EQUITY','CREDIT',row_data."interestPaise");
    end if;
    insert into app_private.bunk_opening_accounts(account_id,station_id,legacy_id,principal_paise,
        book_ref,interest_paise,interest_transaction_id)
      values(acc,st.id,row_data."legacyId",row_data."principalPaise",row_data."bookRef",
        row_data."interestPaise",int_tx);
    principal:=0;
    last_day:=null;
    position_in_lots:=0;
    time_of_post:=statement_timestamp();
    for lot in select * from jsonb_to_recordset(row_data.lots)
        as l("txnId" bigint, day date, paise bigint)
    loop
      position_in_lots:=position_in_lots+1;
      time_of_post:=time_of_post+interval '1 microsecond';
      if lot.day >= cutover_day or lot.day < last_day
         or (time_of_post at time zone st.time_zone_name)::date<>cutover_day then
        raise exception 'OPENING_INVALID_LOT';
      end if;
      last_day:=lot.day;
      insert into public.ledger_transactions(organization_id,station_id,credit_account_id,customer_id,
          transaction_type,status,amount_paise,created_by,occurred_at)
        values(st.organization_id,st.id,acc,cust,'PRINCIPAL_INCREASE','POSTED',lot.paise,
          approving_owner,time_of_post) returning id into tx;
      insert into app_private.bunk_adjustments(transaction_id,station_id,account_id,created_by,
          reason,principal_before,principal_after)
        values(tx,st.id,acc,approving_owner,'Paper opening principal',principal,principal+lot.paise);
      insert into public.ledger_entries(organization_id,transaction_id,account_code,direction,amount_paise)
        values(st.organization_id,tx,'CUSTOMER_ACCOUNTS_RECEIVABLE','DEBIT',lot.paise),
              (st.organization_id,tx,'PRINCIPAL_ADJUSTMENT','CREDIT',lot.paise);
      insert into app_private.bunk_opening_lots(transaction_id,station_id,account_id,legacy_transaction,debit_date)
        values(tx,st.id,acc,coalesce(lot."txnId",position_in_lots),lot.day);
      principal:=principal+lot.paise;
    end loop;
    if principal<>row_data."principalPaise" or not exists (
        select from app_private.calculate_credit_account_obligations(acc) b
        where b.outstanding_principal_paise=principal
          and b.outstanding_interest_paise=row_data."interestPaise"
          and b.available_credit_paise=row_data."limitPaise"-principal
    ) then raise exception 'OPENING_RECONCILIATION_FAILED'; end if;
    insert into public.audit_events(actor_user_id,actor_role,organization_id,station_id,
        action_category,action,entity_type,entity_id,request_id,source_application,after_state)
      values(approving_owner,'OWNER',st.organization_id,st.id,'FINANCIAL','PAPER_OPENING',
        'credit_account',acc,batch,'paper_cutover',
        jsonb_build_object('legacyId',row_data."legacyId",'principalPaise',principal,
          'interestPaise',row_data."interestPaise",'bookRef',row_data."bookRef",
          'cutover',cutover_day));
  end loop;
  return batch;
end;
$$;
revoke all on function app_private.open_paper(uuid,uuid,jsonb)
  from public, anon, authenticated, service_role;
