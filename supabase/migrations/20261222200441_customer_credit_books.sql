-- A station can bring customers over separately, without reopening its day book.
-- Existing full-station openings retain their mandatory original batch FK.
create table app_private.bunk_credit_books (
  batch_id uuid primary key default gen_random_uuid(),
  station_id uuid not null references public.stations,
  owner_id uuid not null references auth.users,
  loaded_at timestamptz not null default statement_timestamp(),
  cutover date not null,
  digest bytea not null check (octet_length(digest)=32),
  book jsonb not null,
  summary jsonb not null,
  unique(station_id,batch_id),
  unique(station_id,digest)
);
alter table app_private.bunk_credit_books enable row level security;
alter table app_private.bunk_credit_books force row level security;
revoke all on app_private.bunk_credit_books from public,anon,authenticated,service_role;
create trigger immutable before update or delete on app_private.bunk_credit_books
  for each row execute function app_private.reject_financial_mutation();

alter table app_private.bunk_opening_accounts
  add column credit_batch_id uuid,
  add column station_batch_id uuid generated always as
    (case when credit_batch_id is null then station_id end) stored;
alter table app_private.bunk_opening_accounts
  add foreign key(station_batch_id) references app_private.bunk_opening_batches(station_id),
  add foreign key(station_id,credit_batch_id) references app_private.bunk_credit_books(station_id,batch_id),
  drop constraint bunk_opening_accounts_station_id_fkey;
create index bunk_opening_credit_batch on app_private.bunk_opening_accounts(station_id,credit_batch_id);
alter table app_private.bunk_paper_lines
  drop constraint bunk_paper_lines_kind_check,
  add constraint bunk_paper_lines_kind_check check(kind in
    ('CREDIT','PAYMENT','INTEREST','INTEREST_PAYMENT','RATE','OPENING_PRINCIPAL','OPENING_INTEREST','WAIVER'));

create or replace function app_private.check_opening_interest() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  if not exists (
    select from app_private.bunk_opening_accounts a
    left join app_private.bunk_opening_batches b on b.station_id=a.station_batch_id
    left join app_private.bunk_credit_books c on c.station_id=a.station_id and c.batch_id=a.credit_batch_id
    join public.ledger_entries e on e.transaction_id=a.interest_transaction_id
    where a.interest_transaction_id=new.id and a.account_id=new.credit_account_id
      and a.station_id=new.station_id and coalesce(b.cutover,c.cutover)=new.business_date
      and coalesce(b.owner_id,c.owner_id)=new.created_by and a.interest_paise=new.amount_paise
    group by a.account_id
    having count(*)=2
      and count(*) filter(where e.account_code='CUSTOMER_INTEREST_RECEIVABLE' and e.direction='DEBIT')=1
      and count(*) filter(where e.account_code='OPENING_EQUITY' and e.direction='CREDIT')=1
  ) then raise exception 'INVALID_OPENING_INTEREST'; end if;
  return null;
end;
$$;

-- Replay the historical book without writing any sales or interest-accrual jobs.
-- One interval per event, using exact integer numerators instead of a loop over calendar days.
create function app_private.replay_register(item jsonb, cutoff date, customer_only boolean)
returns jsonb language plpgsql immutable set search_path='' as $$
declare
  scope_name text:=item->>'scope';
  movement jsonb;
  kind text;
  ref text;
  d date;
  previous_day date;
  basis integer:=app_private.paper_number(item->'rateBps',10000);
  grace integer:=app_private.paper_number(item->'graceDays',3650);
  automatic boolean:=item->>'mode'='calculate';
  first_lot integer:=1;
  last_lot integer:=0;
  amounts bigint[]:='{}';
  dates date[]:='{}';
  paise bigint;
  remaining bigint;
  applied bigint;
  accrued numeric:=0;
  rounded bigint:=0;
  charge bigint;
  principal bigint:=0;
  interest bigint:=0;
  lines jsonb[]:='{}';
  lots jsonb[]:='{}';
  expected_p bigint:=app_private.paper_number(item->'principalPaise');
  expected_i bigint:=app_private.paper_number(item->'interestPaise');
begin
  if coalesce(item->>'mode','') not in ('recorded','calculate') or
     jsonb_typeof(item->'history') is distinct from 'array' or jsonb_array_length(item->'history')>10000
     or nullif(btrim(item->>'name'),'') is null or length(item->>'name')>100
     or jsonb_typeof(item->'phone') is distinct from 'string'
     or (item->>'phone'<>'' and item->>'phone' !~ '^[+][1-9][0-9]{7,14}$')
     or nullif(btrim(item->>'bookRef'),'') is null or length(item->>'bookRef')>120
     or app_private.paper_number(item->'legacyId',999999999)=0 then
    raise exception 'BUNK_PAPER_ACCOUNT';
  end if;
  perform app_private.paper_number(item->'dueDays',3650);
  if customer_only then
    if (item - array['scope','legacyId','name','phone','bookRef','customerId','mode','limitPaise',
                     'principalPaise','interestPaise','rateBps','dueDays','graceDays','history',
                     'openingDay','openingPrincipalPaise','openingInterestPaise']) <> '{}'::jsonb
       or jsonb_typeof(item->'name') is distinct from 'string'
       or jsonb_typeof(item->'bookRef') is distinct from 'string'
       or item->>'name' ~ '[[:cntrl:]]' or item->>'bookRef' ~ '[[:cntrl:]]'
       or (nullif(item->>'customerId','') is not null and
           item->>'customerId' !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
      then raise exception 'BUNK_PAPER_ACCOUNT'; end if;
    if scope_name is null or scope_name not in ('full','opening','partial')
       or (scope_name='full' and item ?| array['openingDay','openingPrincipalPaise','openingInterestPaise'])
       or (scope_name='opening' and (automatic or jsonb_array_length(item->'history')<>0))
       or (scope_name<>'opening' and jsonb_array_length(item->'history')=0)
      then raise exception 'BUNK_CREDIT_BOOK_SCOPE'; end if;
    if scope_name in ('opening','partial') then
      -- Start-of-day carry. Unknown earlier receipts are never invented.
      -- Unpaid principal starts aging here and unpaid interest never compounds.
      previous_day:=app_private.paper_day(item->>'openingDay',cutoff);
      principal:=app_private.paper_number(item->'openingPrincipalPaise');
      interest:=app_private.paper_number(item->'openingInterestPaise');
      if principal>0 then
        last_lot:=1;
        amounts[1]:=principal;
        dates[1]:=previous_day;
      end if;
      if principal>0 or interest=0 then
        lines:=array_append(lines,jsonb_build_object('day',previous_day,'kind','OPENING_PRINCIPAL',
          'p',principal,'i',0,'ref',item->>'bookRef'));
      end if;
      if interest>0 then
        lines:=array_append(lines,jsonb_build_object('day',previous_day,'kind','OPENING_INTEREST',
          'p',0,'i',interest,'ref',item->>'bookRef'));
      end if;
    end if;
  end if;
  if exists(select from jsonb_array_elements(item->'history') h where jsonb_typeof(h)<>'object'
       or (customer_only and (jsonb_typeof(h->'ref') is distinct from 'string'
         or h->>'ref' ~ '[[:cntrl:]]' or (h-array['kind','day','paise','ref'])<>'{}'::jsonb))) then
    raise exception 'BUNK_PAPER_ENTRY';
  end if;
  if exists(select from jsonb_array_elements(item->'history') v
            group by v->>'day',v->>'kind',btrim(v->>'ref') having count(*)>1) then
    raise exception 'BUNK_PAPER_DUPLICATE';
  end if;
  for movement in select value from jsonb_array_elements((item->'history')||'[null]'::jsonb)
  loop
    if movement='null'::jsonb then d:=cutoff;
    else d:=app_private.paper_day(movement->>'day',cutoff);
    end if;
    if d<previous_day then raise exception 'BUNK_PAPER_DAY'; end if;
    if automatic and d>previous_day and basis>0 and principal>0 then
      for j in first_lot..last_lot loop
        accrued:=accrued+amounts[j]::numeric*basis*greatest(0,d-greatest(previous_day,dates[j]+grace));
      end loop;
      charge:=round(accrued/3650000)::bigint-rounded;
      rounded:=rounded+charge;
      if charge>0 then
        interest:=interest+charge;
        lines:=array_append(lines,jsonb_build_object('day',d-1,'kind','INTEREST','p',0,'i',charge,
          'ref','Calculated '||previous_day||' – '||(d-1)||' ('||basis||' bps)'));
      end if;
    end if;
    if movement='null'::jsonb then
      continue;
    end if;
    previous_day:=d;
    kind:=movement->>'kind';
    ref:=btrim(movement->>'ref');
    paise:=app_private.paper_number(movement->'paise');
    if coalesce(length(ref),0) not between 1 and 120 or (paise=0 and kind<>'RATE') then raise exception 'BUNK_PAPER_ENTRY'; end if;
    if kind='CREDIT' then
      last_lot:=last_lot+1;
      amounts[last_lot]:=paise;
      dates[last_lot]:=d;
      principal:=principal+paise;
    elsif kind='PAYMENT' then
      if paise>principal then raise exception 'BUNK_PAPER_OVERPAYMENT'; end if;
      principal:=principal-paise;
      remaining:=paise;
      while remaining>0 loop
        applied:=least(remaining,amounts[first_lot]);
        remaining:=remaining-applied;
        amounts[first_lot]:=amounts[first_lot]-applied;
        if amounts[first_lot]=0 then first_lot:=first_lot+1; end if;
      end loop;
    elsif kind='INTEREST_PAYMENT' or (customer_only and kind='WAIVER') then
      if paise>interest then raise exception 'BUNK_PAPER_OVERPAYMENT'; end if;
      interest:=interest-paise;
    elsif kind='INTEREST' and not automatic then interest:=interest+paise;
    elsif kind='RATE' and paise<=10000 then
      basis:=paise;
      ref:=ref||' ('||basis||' bps)';
    else raise exception 'BUNK_PAPER_ENTRY'; end if;
    lines:=array_append(lines,jsonb_build_object('day',d,'kind',kind,'ref',ref,
      'p',case kind when 'CREDIT' then paise when 'PAYMENT' then -paise else 0 end,
      'i',case kind when 'INTEREST' then paise when 'INTEREST_PAYMENT' then -paise when 'WAIVER' then -paise else 0 end));
  end loop;
  for j in first_lot..last_lot loop
    lots:=array_append(lots,jsonb_build_object('txnId',j,'day',dates[j],'paise',amounts[j]));
  end loop;
  return jsonb_build_object('matched',principal=expected_p and interest=expected_i
      and principal<=app_private.paper_number(item->'limitPaise'),
    'principal',principal,'interest',interest,'rateBps',basis,'lots',to_jsonb(lots),'lines',to_jsonb(lines));
end;
$$;

revoke all on function app_private.replay_register(jsonb,date,boolean) from public,anon,authenticated,service_role;

create or replace function app_private.paper_replay(item jsonb, cutoff date)
returns jsonb language sql immutable set search_path='' as $$
  select app_private.replay_register(item,cutoff,false);
$$;

-- Separate the validated posting of one account from the old, station-wide
-- empty-station guard. Both entry points use exactly the same ledger path.
create function app_private.post_opening_account(st public.stations, approving_owner uuid,
  cutover_day date, batch uuid, item jsonb, customer_only boolean)
returns uuid language plpgsql security invoker set search_path='' as $$
declare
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
  select * into row_data from jsonb_to_record(item) as a(
    "legacyId" bigint, name text, phone text, active boolean, "limitPaise" bigint,
    "dueDays" integer, "graceDays" integer, "rateBps" integer, "principalPaise" bigint,
    "bookRef" text, "interestPaise" bigint, lots jsonb
  );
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
  if customer_only and nullif(item->>'customerId','') is not null then
    acc:=(item->>'customerId')::uuid;
    select customer_id into strict cust from public.credit_accounts where id=acc and home_station_id=st.id;
    -- The controller locks the exact, unused account first. Never change a
    -- linked name or phone; apply approved terms from cutover only.
    update public.customer_account_settings
       set credit_limit_paise=row_data."limitPaise",default_annual_interest_rate=rate,
           due_days=row_data."dueDays",grace_days=row_data."graceDays",updated_by=approving_owner
       where customer_id=cust and organization_id=st.organization_id;
    if not found then raise exception 'BUNK_CREDIT_BOOK_ACCOUNT'; end if;
    update public.interest_policies set effective_to=cutover_day,updated_by=approving_owner
      where customer_id=cust and is_active and effective_from<cutover_day
        and (effective_to is null or effective_to>cutover_day);
    update public.interest_policies set is_active=false,updated_by=approving_owner
      where customer_id=cust and is_active and effective_from>=cutover_day;
  else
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
  end if;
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
      book_ref,interest_paise,interest_transaction_id,credit_batch_id)
    values(acc,st.id,row_data."legacyId",row_data."principalPaise",row_data."bookRef",
      row_data."interestPaise",int_tx,case when customer_only then batch end);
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
  return acc;
end;
$$;
revoke all on function app_private.post_opening_account(public.stations,uuid,date,uuid,jsonb,boolean)
  from public,anon,authenticated,service_role;

create or replace function app_private.open_paper(target_station uuid, approving_owner uuid, payload jsonb)
returns uuid language plpgsql security invoker set search_path='' as $$
declare
  st public.stations;
  previous app_private.bunk_opening_batches;
  batch uuid;
  digest bytea:=sha256(convert_to(payload::text,'UTF8'));
  cutover_day date:=(payload->>'cutover')::date;
  item jsonb;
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
  for item in select value from jsonb_array_elements(payload->'accounts') loop
    perform app_private.post_opening_account(st,approving_owner,cutover_day,batch,item,false);
  end loop;
  return batch;
end;
$$;
revoke all on function app_private.open_paper(uuid,uuid,jsonb)
  from public, anon, authenticated, service_role;

-- A customer-only import is also a station command. A product-bearing station
-- must see the pending command for this actor before allowing account creation.
create or replace function app_private.bunk_check_command() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  st uuid;
  expected text;
begin
  if tg_table_name='credit_accounts' then
    st:=new.home_station_id;
    expected:='customer';
  else
    st:=new.station_id;
    expected:=case new.transaction_type when 'FUEL_CREDIT' then 'sale'
      when 'CUSTOMER_REPAYMENT' then 'repay' end;
  end if;
  if expected is not null
      and exists(select 1 from app_private.bunk_products p where p.station_id=st)
      and not exists(select 1 from app_private.bunk_commands c where c.station_id=st
        and c.actor=auth.uid() and not c.complete
        and (c.action=expected or (expected='customer' and c.action='credit_book_commit'))) then
    raise exception 'BUNK_USE_STATION_WORKFLOW';
  end if;
  return new;
end;
$$;

create function app_private.bunk_credit_book(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  st public.stations;
  actor uuid:=auth.uid();
  doc jsonb:=body->'book';
  posting boolean:=op='credit_book_commit';
  request_key uuid;
  saved app_private.bunk_commands;
  command_hash bytea;
  review_digest text;
  versions jsonb[]:='{}';
  version jsonb;
  batch uuid;
  cutoff date;
  item jsonb;
  acct uuid;
  balance jsonb;
  reports jsonb[]:='{}';
  replays jsonb[]:='{}';
  seq integer:=0;
  matched boolean:=true;
  principal bigint:=0;
  interest bigint:=0;
  row_count integer:=0;
  summary jsonb;
begin
  if actor is null or op is null or op not in ('credit_book_review','credit_book_commit') then
    raise exception 'BUNK_FORBIDDEN';
  end if;
  select s.* into st from public.stations s
    where s.id=(body->>'stationId')::uuid and s.is_active
      and (app_private.is_organization_owner(s.organization_id)
          or (not posting and app_private.is_station_manager(s.id)));
  if not found then raise exception 'BUNK_FORBIDDEN'; end if;
  if jsonb_typeof(doc) is distinct from 'object' or octet_length(doc::text)>5000000
     or (doc-array['bookRef','cutover','accounts'])<>'{}'::jsonb
     or jsonb_typeof(doc->'bookRef') is distinct from 'string'
     or length(btrim(doc->>'bookRef')) not between 1 and 120 or doc->>'bookRef' ~ '[[:cntrl:]]'
     or jsonb_typeof(doc->'accounts') is distinct from 'array'
     or jsonb_array_length(doc->'accounts') not between 1 and 1000 then
    raise exception 'BUNK_PAPER_INPUT';
  end if;
  if posting then
    request_key:=(body->>'key')::uuid;
    if request_key is null then raise exception 'BUNK_KEY_REQUIRED'; end if;
    command_hash:=sha256(convert_to(body::text,'UTF8'));
    -- Use the same station lock order as ordinary station commands. Serialize
    -- registration with changes to permissions, limits and customer requests.
    perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
    select s.* into st from public.stations s
      join public.organizations o on o.id=s.organization_id and o.is_active
      join public.organization_memberships m on m.organization_id=o.id
        and m.user_id=actor and m.status='ACTIVE'
      join public.role_assignments r on r.organization_id=o.id
        and r.user_id=m.user_id and r.role='OWNER'
      where s.id=(body->>'stationId')::uuid and s.is_active
        and app_private.is_organization_owner(s.organization_id)
      for update of s for share of o,m,r;
    if not found then raise exception 'BUNK_FORBIDDEN'; end if;
    select * into saved from app_private.bunk_commands c
      where c.station_id=st.id and c.key=request_key;
    if found then
      if saved.actor<>actor or saved.action<>op or saved.digest<>command_hash or not saved.complete
        then raise exception 'BUNK_KEY_CONFLICT'; end if;
      select b.summary into strict summary from app_private.bunk_credit_books b
        where b.station_id=st.id and b.batch_id=saved.result_id;
      return summary;
    end if;
    if body->>'confirm' is distinct from st.display_name then raise exception 'BUNK_CREDIT_BOOK_REVIEW'; end if;
  end if;

  cutoff:=(statement_timestamp() at time zone st.time_zone_name)::date;
  if doc->>'cutover' is distinct from cutoff::text or
     (clock_timestamp() at time zone st.time_zone_name)::date<>cutoff then raise exception 'BUNK_PAPER_DAY'; end if;
  if exists(select from jsonb_array_elements(doc->'accounts') v group by v->>'legacyId' having count(*)>1)
     or exists(select from jsonb_array_elements(doc->'accounts') v where v->>'phone'<>''
               group by v->>'phone' having count(*)>1)
     or exists(select from jsonb_array_elements(doc->'accounts') v where v->>'customerId'<>''
               group by v->>'customerId' having count(*)>1)
    then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE'; end if;

  for item in select value from jsonb_array_elements(doc->'accounts') loop
    balance:=app_private.replay_register(item,cutoff,true);
    acct:=nullif(item->>'customerId','')::uuid;
    if exists(select from app_private.bunk_opening_accounts o where o.station_id=st.id
            and o.legacy_id=(item->>'legacyId')::bigint)
       or exists(select from public.customer_drivers d
            where d.organization_id=st.organization_id and d.phone=item->>'phone')
       or (acct is null and exists(select from public.customers c
            where c.organization_id=st.organization_id and c.phone=item->>'phone'))
      then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE'; end if;
    if acct is not null then
      if posting then
        perform 1 from public.credit_accounts a
          join public.customers c on c.id=a.customer_id
          join public.customer_account_settings cs on cs.customer_id=c.id
          where a.id=acct and a.home_station_id=st.id and a.organization_id=st.organization_id
          for update of a,c,cs;
      end if;
      select jsonb_build_array(a.id,c.auth_user_id,to_jsonb(cs)) into version
        from public.credit_accounts a
        join public.customers c on c.id=a.customer_id and c.home_station_id=st.id
        join public.customer_account_settings cs on cs.customer_id=c.id
        where a.id=acct and a.home_station_id=st.id and a.organization_id=st.organization_id
          and a.is_active and c.status='ACTIVE'
          and coalesce(c.display_name,c.first_name||' '||c.last_name)=item->>'name'
          and c.phone=item->>'phone';
      if not found then raise exception 'BUNK_CREDIT_BOOK_ACCOUNT'; end if;
      versions:=array_append(versions,version);
      if exists(select from app_private.bunk_opening_accounts o where o.account_id=acct)
         or exists(select from public.ledger_transactions t where t.credit_account_id=acct)
         or exists(select from public.interest_accruals i where i.credit_account_id=acct)
         or exists(select from app_private.bunk_requests r where r.credit_account_id=acct)
        then raise exception 'BUNK_CREDIT_BOOK_USED'; end if;
    end if;
    matched:=matched and (balance->>'matched')::boolean;
    principal:=principal+(balance->>'principal')::bigint;
    interest:=interest+(balance->>'interest')::bigint;
    row_count:=row_count+jsonb_array_length(balance->'lines');
    reports:=array_append(reports,(balance-'lines'-'lots')||jsonb_build_object('legacyId',item->'legacyId'));
    if posting then replays:=array_append(replays,balance); end if;
  end loop;
  -- Review is read-only. Bind the result to this user and the current account
  -- settings; a manager's prepared draft needs its own fresh owner review.
  review_digest:=encode(sha256(convert_to(jsonb_build_array(
    'credit-book-v1',st.id,actor,doc,to_jsonb(versions),to_jsonb(reports))::text,'UTF8')),'hex');
  summary:=jsonb_build_object('accounts',cardinality(reports),'count',row_count,
    'principal',principal,'interest',interest,'day',cutoff,'bookRef',doc->>'bookRef');
  if not posting then
    return summary||jsonb_build_object('matched',matched,'checks',to_jsonb(reports),'review',review_digest);
  end if;
  if matched is not true or body->>'review' is distinct from review_digest then
    raise exception 'BUNK_CREDIT_BOOK_REVIEW';
  end if;
  insert into app_private.bunk_commands(station_id,key,actor,action,digest)
    values(st.id,request_key,actor,op,command_hash);
  batch:=gen_random_uuid();
  summary:=summary||jsonb_build_object('posted',true,'batch',batch);
  insert into app_private.bunk_credit_books(batch_id,station_id,owner_id,cutover,digest,book,summary)
    values(batch,st.id,actor,cutoff,sha256(convert_to(doc::text,'UTF8')),doc,summary);
  for item in select value from jsonb_array_elements(doc->'accounts') loop
    seq:=seq+1;
    balance:=replays[seq];
    acct:=app_private.post_opening_account(st,actor,cutoff,batch,
      (item-'history')||jsonb_build_object('rateBps',balance->'rateBps','lots',balance->'lots'),true);
    insert into app_private.bunk_paper_lines(station_id,account_id,seq,business_date,kind,principal_delta,interest_delta,reference)
      select st.id,acct,n,(v->>'day')::date,v->>'kind',(v->>'p')::bigint,(v->>'i')::bigint,v->>'ref'
      from jsonb_array_elements(balance->'lines') with ordinality as lines(v,n);
    if not exists(select from app_private.bunk_paper_lines l where l.account_id=acct
          having sum(l.principal_delta)=(balance->>'principal')::bigint
             and sum(l.interest_delta)=(balance->>'interest')::bigint)
      then raise exception 'OPENING_RECONCILIATION_FAILED'; end if;
  end loop;
  update app_private.bunk_commands set complete=true,result_id=batch
    where station_id=st.id and key=request_key;
  return summary;
exception when unique_violation then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE';
end;
$$;
revoke all on function app_private.bunk_credit_book(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_credit_book(text,jsonb) to authenticated;

create or replace function public.bunk(action text, payload jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select case when action in ('state','access','set_access') then app_private.bunk_access(action,payload)
              when action in ('paper_review','paper_commit','paper_archive') then app_private.bunk_register(action,payload)
              when action in ('credit_book_review','credit_book_commit') then app_private.bunk_credit_book(action,payload)
              else app_private.bunk_command(action,payload) end;
$$;

-- Individual archives are discoverable even with no station-wide handover.
create or replace function app_private.bunk_state(st public.stations, ar public.app_role, my_account uuid,
  my_driver uuid, ceiling_paise bigint, before_time timestamptz)
returns jsonb language plpgsql stable set search_path='' as $$
declare
  data jsonb:=app_private.bunk_state_before_register(st,ar,my_account,my_driver,ceiling_paise,before_time);
  header jsonb;
  suppliers jsonb;
begin
  select summary into header from app_private.bunk_paper_register where station_id=st.id;
  if header is not null and ar in ('OWNER','MANAGER') then
    select coalesce(jsonb_agg(x order by x.name),'[]') into suppliers from (
      select min(label) as name,sum(amount) as due from (
        select v->>'name' as label,(v->>'due')::bigint as amount from jsonb_array_elements(data->'suppliers') v
        union all
        select btrim(v->>'name'),(v->>'paise')::bigint from app_private.bunk_paper_register r
          cross join lateral jsonb_array_elements(r.register->'suppliers') v where r.station_id=st.id
      ) t group by lower(label)
    ) x;
    data:=data||jsonb_build_object('suppliers',suppliers);
  end if;
  if header is not null and ar='OWNER' then data:=data||jsonb_build_object('bookOpening',header); end if;
  if ar in ('OWNER','MANAGER','CUSTOMER') then
    data:=jsonb_set(data,'{customers}',(select coalesce(jsonb_agg(item||jsonb_build_object(
      'phone',case when item->>'phone' like 'pending:%' then '' else item->>'phone' end,
      'paperHistory',ar<>'MANAGER' and
      exists(select from app_private.bunk_paper_lines l where l.station_id=st.id and l.account_id=(item->>'id')::uuid))
      order by ord),'[]') from jsonb_array_elements(data->'customers') with ordinality as t(item,ord)));
  end if;
  return data;
end;
$$;
revoke all on function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz)
  from public,anon,authenticated,service_role;
