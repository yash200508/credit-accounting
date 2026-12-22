-- One station handover, from a closed register through the day before business starts.
-- The archive is separate from today's bills and from the posted opening balances.
create table app_private.bunk_paper_lines (
  station_id uuid not null references public.stations,
  account_id uuid not null,
  seq integer not null check(seq>0),
  business_date date not null,
  kind text not null check(kind in ('CREDIT','PAYMENT','INTEREST','INTEREST_PAYMENT','RATE')),
  principal_delta bigint not null,
  interest_delta bigint not null,
  reference text not null,
  primary key(account_id,seq),
  foreign key(station_id,account_id) references app_private.bunk_opening_accounts(station_id,account_id)
);
create index bunk_paper_lines_station on app_private.bunk_paper_lines(station_id,account_id);
create table app_private.bunk_paper_register (
  station_id uuid primary key references public.stations,
  actor uuid not null references auth.users,
  recorded_at timestamptz not null default now(),
  handover_day date not null,
  digest text not null,
  register jsonb not null,
  summary jsonb not null
);
do $$
declare n text;
begin
  foreach n in array array['bunk_paper_register','bunk_paper_lines'] loop
    execute format('alter table app_private.%I enable row level security',n);
    execute format('alter table app_private.%I force row level security',n);
    execute format('revoke all on table app_private.%I from public,anon,authenticated,service_role',n);
    execute format('create trigger immutable before update or delete on app_private.%I
      for each row execute function app_private.reject_financial_mutation()',n);
  end loop;
end;
$$;

create function app_private.paper_number(v jsonb, max_value bigint default 100000000000)
returns bigint language plpgsql immutable set search_path='' as $$
begin
  if jsonb_typeof(v) is distinct from 'number' or v::text !~ '^[0-9]{1,13}$' or v::text::bigint>max_value then
    raise exception 'BUNK_PAPER_AMOUNT';
  end if;
  return v::text::bigint;
end;
$$;

create function app_private.paper_day(v text, until_day date)
returns date language plpgsql immutable set search_path='' as $$
begin
  if v is null or v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v::date<date '1900-01-01'
      or v::date>=until_day then raise exception 'BUNK_PAPER_DAY'; end if;
  return v::date;
exception when datetime_field_overflow or invalid_datetime_format then raise exception 'BUNK_PAPER_DAY';
end;
$$;

-- Replay the historical book without writing any sales or interest-accrual jobs.
-- One interval per event, using exact integer numerators instead of a loop over calendar days.
create function app_private.paper_replay(item jsonb, cutoff date)
returns jsonb language plpgsql immutable set search_path='' as $$
declare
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
  if exists(select from jsonb_array_elements(item->'history') h where jsonb_typeof(h)<>'object') then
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
    elsif kind='INTEREST_PAYMENT' then
      if paise>interest then raise exception 'BUNK_PAPER_OVERPAYMENT'; end if;
      interest:=interest-paise;
    elsif kind='INTEREST' and not automatic then interest:=interest+paise;
    elsif kind='RATE' and paise<=10000 then
      basis:=paise;
      ref:=ref||' ('||basis||' bps)';
    else raise exception 'BUNK_PAPER_ENTRY'; end if;
    lines:=array_append(lines,jsonb_build_object('day',d,'kind',kind,'ref',ref,
      'p',case kind when 'CREDIT' then paise when 'PAYMENT' then -paise else 0 end,
      'i',case kind when 'INTEREST' then paise when 'INTEREST_PAYMENT' then -paise else 0 end));
  end loop;
  for j in first_lot..last_lot loop
    lots:=array_append(lots,jsonb_build_object('txnId',j,'day',dates[j],'paise',amounts[j]));
  end loop;
  return jsonb_build_object('matched',principal=expected_p and interest=expected_i
      and principal<=app_private.paper_number(item->'limitPaise'),
    'principal',principal,'interest',interest,'rateBps',basis,'lots',to_jsonb(lots),'lines',to_jsonb(lines));
end;
$$;

create function app_private.paper_supplier_due(st uuid, supplier text)
returns bigint language sql stable set search_path='' as $$
  select coalesce((select (v->>'paise')::bigint
    from app_private.bunk_paper_register r cross join lateral jsonb_array_elements(r.register->'suppliers') v
    where r.station_id=st and lower(btrim(v->>'name'))=lower(btrim(supplier))),0);
$$;

create function app_private.bunk_register(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  st public.stations;
  actor uuid:=auth.uid();
  doc jsonb:=body->'book';
  day_one date;
  old app_private.bunk_paper_register;
  digest text;
  a jsonb;
  balance jsonb;
  normalized jsonb[]:='{}';
  reports jsonb[]:='{}';
  acct uuid;
  total_p bigint:=0;
  total_i bigint:=0;
  liabilities bigint:=0;
  stock_cost bigint:=0;
  cash bigint;
  bank bigint;
  total_lines integer:=0;
  matched boolean:=true;
  summary jsonb;
  batch uuid;
  idempotency uuid;
begin
  select s.* into st from public.stations s where s.id=(body->>'stationId')::uuid and s.is_active
    and app_private.is_organization_owner(s.organization_id);
  if not found or actor is null then raise exception 'BUNK_FORBIDDEN'; end if;
  if op='paper_archive' then
    select * into old from app_private.bunk_paper_register where station_id=st.id;
    return jsonb_build_object('book',old.register,'summary',old.summary);
  end if;
  if op is null or op not in ('paper_review','paper_commit') or jsonb_typeof(doc) is distinct from 'object'
     or octet_length(doc::text)>5000000 then raise exception 'BUNK_PAPER_INPUT'; end if;
  digest:=encode(sha256(convert_to(doc::text,'utf8')),'hex');
  if op='paper_commit' then
    idempotency:=(body->>'key')::uuid;
    if idempotency is null or body->>'review' is distinct from digest or
        body->>'confirm' is distinct from st.display_name then raise exception 'BUNK_PAPER_REVIEW'; end if;
    perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
    if not exists(select from public.stations s where s.id=st.id and s.is_active
        and app_private.is_organization_owner(s.organization_id) for update) then raise exception 'BUNK_FORBIDDEN'; end if;
  end if;
  select * into old from app_private.bunk_paper_register where station_id=st.id;
  if found and op='paper_commit' and old.digest=digest and old.actor=actor then
    return old.summary||'{"posted":true}'::jsonb;
  end if;
  day_one:=(clock_timestamp() at time zone st.time_zone_name)::date;
  if nullif(btrim(doc->>'bookRef'),'') is null or length(doc->>'bookRef')>120 or
    jsonb_typeof(doc->'accounts') is distinct from 'array' or
    jsonb_typeof(doc->'suppliers') is distinct from 'array' or
    jsonb_typeof(doc->'archive') is distinct from 'array' or
    jsonb_typeof(doc->'pumps') is distinct from 'array' then raise exception 'BUNK_PAPER_INPUT'; end if;
  if doc->>'cutover' is distinct from day_one::text then raise exception 'BUNK_PAPER_DAY'; end if;
  cash:=app_private.paper_number(doc->'cashPaise');
  bank:=app_private.paper_number(doc->'bankPaise');
  if exists(select from jsonb_array_elements(doc->'accounts') v where v->>'phone'<>'' group by v->>'phone' having count(*)>1)
    or exists(select from jsonb_array_elements(doc->'accounts') v group by v->>'legacyId' having count(*)>1)
    or exists(select from jsonb_array_elements(doc->'pumps') v group by upper(btrim(v->>'nozzle')) having count(*)>1)
    or exists(select from jsonb_array_elements(doc->'suppliers') v group by lower(btrim(v->>'name')) having count(*)>1)
    then raise exception 'BUNK_PAPER_DUPLICATE'; end if;
  for a in select value from jsonb_array_elements(doc->'accounts') loop
    balance:=app_private.paper_replay(a,day_one);
    matched:=matched and (balance->>'matched')::boolean;
    total_p:=total_p+(balance->>'principal')::bigint;
    total_i:=total_i+(balance->>'interest')::bigint;
    total_lines:=total_lines+jsonb_array_length(a->'history');
    reports:=array_append(reports,(balance-'lines'-'lots')||jsonb_build_object('legacyId',a->'legacyId'));
    normalized:=array_append(normalized,(a-'history'-'mode'-'active')||
      jsonb_build_object('rateBps',balance->'rateBps','lots',balance->'lots','active',true));
  end loop;
  for a in select value from jsonb_array_elements(doc->'pumps') loop
    if coalesce(length(btrim(a->>'name')),0) not between 1 and 100
      or coalesce(length(btrim(a->>'nozzle')),0) not between 1 and 40
      or app_private.paper_number(a->'ratePaise',1000000)=0
      or app_private.paper_number(a->'capacityMl',10000000000)=0
      or app_private.paper_number(a->'stockMl',10000000000)>(a->>'capacityMl')::bigint
      then raise exception 'BUNK_PAPER_PUMP'; end if;
    perform app_private.paper_number(a->'meterMl',9999999999999);
    stock_cost:=stock_cost+app_private.paper_number(a->'costPaise');
  end loop;
  for a in select value from jsonb_array_elements(doc->'suppliers') loop
    if coalesce(length(btrim(a->>'ref')),0) not between 1 and 120 or
       coalesce(length(btrim(a->>'name')),0) not between 1 and 100 or app_private.paper_number(a->'paise')=0
      then raise exception 'BUNK_PAPER_SUPPLIER'; end if;
    liabilities:=liabilities+(a->>'paise')::bigint;
  end loop;
  if exists(select from jsonb_array_elements(doc->'archive') v
            group by v->>'day',v->>'kind',btrim(v->>'ref') having count(*)>1) then
    raise exception 'BUNK_PAPER_DUPLICATE';
  end if;
  for a in select value from jsonb_array_elements(doc->'archive') loop
    perform app_private.paper_day(a->>'day',day_one);
    perform app_private.paper_number(a->'paise');
    if coalesce(a->>'kind','') not in ('SALE','DELIVERY','SUPPLIER_PAYMENT','EXPENSE','OTHER')
      or coalesce(length(btrim(a->>'ref')),0) not between 1 and 200 then raise exception 'BUNK_PAPER_ENTRY'; end if;
  end loop;
  summary:=jsonb_build_object('day',day_one,'cash',cash,'bank',bank,'stockCost',stock_cost,'due',liabilities,
    'principal',total_p,'interest',total_i,'accounts',cardinality(normalized),'bookRef',doc->>'bookRef',
    'count',total_lines+jsonb_array_length(doc->'archive'));
  if old.station_id is not null or exists(select from public.credit_accounts where home_station_id=st.id)
    or exists(select from app_private.bunk_products where station_id=st.id)
    or exists(select from app_private.bunk_entries where station_id=st.id)
    or exists(select from app_private.bunk_shifts where station_id=st.id)
    or exists(select from public.ledger_transactions where station_id=st.id)
    or exists(select from app_private.bunk_bills where station_id=st.id) then
    if op='paper_commit' then raise exception 'BUNK_PAPER_EXISTING'; end if;
    matched:=false;
    summary:=summary||'{"existing":true}'::jsonb;
  end if;
  if op='paper_review' then
    return summary||jsonb_build_object('review',digest,'matched',matched,'checks',to_jsonb(reports));
  end if;
  if not matched or (total_lines=0 and cardinality(normalized)=0 and cash+bank+liabilities=0
      and jsonb_array_length(doc->'pumps')=0) then raise exception 'BUNK_PAPER_REVIEW'; end if;
  if cardinality(normalized)>0 then
    batch:=app_private.open_paper(st.id,actor,jsonb_build_object('cutover',day_one,'accounts',to_jsonb(normalized)));
    for a in select value from jsonb_array_elements(doc->'accounts') loop
      select account_id into strict acct from app_private.bunk_opening_accounts o
        where o.station_id=st.id and o.legacy_id=(a->>'legacyId')::bigint;
      insert into app_private.bunk_paper_lines(station_id,account_id,seq,business_date,kind,principal_delta,interest_delta,reference)
        select st.id,acct,n,(v->>'day')::date,v->>'kind',(v->>'p')::bigint,(v->>'i')::bigint,v->>'ref'
        from jsonb_array_elements(app_private.paper_replay(a,day_one)->'lines') with ordinality as x(v,n);
    end loop;
  end if;
  for a in select value from jsonb_array_elements(doc->'pumps') loop
    perform app_private.bunk_manage(st,'OWNER',null,'product',
      jsonb_build_object('name',a->>'name','nozzle',upper(btrim(a->>'nozzle')),'rate',a->'ratePaise',
        'stock',a->'stockMl','capacity',a->'capacityMl'),0,day_one);
  end loop;
  insert into app_private.bunk_journal(station_id,source_id,debit,credit,amount_paise)
    select st.id,gen_random_uuid(),d,c,amt from (values
      ('CASH_ON_HAND','OPENING_EQUITY',cash),('BANK','OPENING_EQUITY',bank),
      ('INVENTORY','OPENING_EQUITY',stock_cost),('OPENING_EQUITY','SUPPLIER_PAYABLE',liabilities)
    ) j(d,c,amt) where amt>0;
  insert into app_private.bunk_paper_register(station_id,actor,handover_day,digest,register,summary)
    values(st.id,actor,day_one,digest,doc,summary);
  insert into public.audit_events(actor_user_id,actor_role,organization_id,station_id,action_category,
    action,entity_type,entity_id,request_id,source_application,after_state)
    values(actor,'OWNER',st.organization_id,st.id,'FINANCIAL','bunk.paper_register','station',st.id,
      idempotency,'station-api',summary||jsonb_build_object('batch',batch,'digest',digest));
  return summary||'{"posted":true}'::jsonb;
end;
$$;

create function app_private.bunk_initial_meter() returns trigger language plpgsql set search_path='' as $$
declare
  expected bigint;
begin
  if not exists(select from app_private.bunk_shifts where station_id=new.station_id and nozzle=new.nozzle) then
    select (v->>'meterMl')::bigint into expected from app_private.bunk_paper_register r
      cross join lateral jsonb_array_elements(r.register->'pumps') v
      where r.station_id=new.station_id and upper(btrim(v->>'nozzle'))=new.nozzle;
    if new.opening_ml<>expected then raise exception 'BUNK_PAPER_METER'; end if;
  end if;
  return new;
end;
$$;
create trigger opening_meter before insert on app_private.bunk_shifts for each row execute function app_private.bunk_initial_meter();

revoke all on function app_private.bunk_register(text,jsonb),app_private.paper_number(jsonb,bigint),
  app_private.paper_day(text,date),app_private.paper_replay(jsonb,date),app_private.paper_supplier_due(uuid,text),
  app_private.bunk_initial_meter() from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_register(text,jsonb) to authenticated;

create or replace function public.bunk(action text, payload jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select case when action in ('state','access','set_access') then app_private.bunk_access(action,payload)
              when action in ('paper_review','paper_commit','paper_archive') then app_private.bunk_register(action,payload)
              else app_private.bunk_command(action,payload) end;
$$;

-- Opening payable balances participate in the same cap as subsequent purchases.
-- Replace only the existing cap operand, abort on an unknown base definition.
do $patch$
declare
  definition text:=pg_get_functiondef('app_private.bunk_command(text,jsonb)'::regprocedure);
  needle text:='''SUPPLIER_PAYMENT'' and amount>(select coalesce(sum(case when kind=''PURCHASE''';
begin
  if array_length(string_to_array(definition,needle),1)<>2 then raise exception 'Unexpected supplier cap definition'; end if;
  execute replace(definition,needle,
    '''SUPPLIER_PAYMENT'' and amount>app_private.paper_supplier_due(st.id,description)+(select coalesce(sum(case when kind=''PURCHASE''');
end;
$patch$;

alter function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz)
  rename to bunk_state_before_register;
create function app_private.bunk_state(st public.stations, ar public.app_role, my_account uuid,
  my_driver uuid, ceiling_paise bigint, before_time timestamptz)
returns jsonb language plpgsql stable set search_path='' as $$
declare
  data jsonb:=app_private.bunk_state_before_register(st,ar,my_account,my_driver,ceiling_paise,before_time);
  header jsonb;
  suppliers jsonb;
begin
  select summary into header from app_private.bunk_paper_register where station_id=st.id;
  if not found then return data; end if;
  if ar in ('OWNER','MANAGER') then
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
  if ar='OWNER' then data:=data||jsonb_build_object('bookOpening',header); end if;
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
