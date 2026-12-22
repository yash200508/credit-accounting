-- All amounts here are synthetic paise. Never invoke the importer on an existing station.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(3);

select ok(not exists(
  select from unnest(array['anon','authenticated','service_role']) as r(role_name)
  where has_function_privilege(role_name,'app_private.open_paper(uuid,uuid,jsonb)','execute')
     or has_table_privilege(role_name,'app_private.bunk_opening_accounts','select,insert,update,delete')
), 'No app or service key can load paper openings');

do $test$
declare
  actor uuid:='10000000-0000-0000-0000-000000000001';
  org uuid:='a0000000-0000-0000-0000-000000000001';
  st uuid:=gen_random_uuid();
  cutover date:=(now() at time zone 'Asia/Kolkata')::date;
  data jsonb;
  batch uuid;
  acc uuid;
  lots date[];
  pending uuid;
  new_user uuid:=gen_random_uuid();
  phone_body jsonb;
  run_result record;
begin
  insert into public.stations(id,organization_id,station_code,display_name,time_zone_name,created_by,updated_by)
    values(st,org,'CUTOVER-TEST','Synthetic cutover','Asia/Kolkata',actor,actor);
  data:=jsonb_build_object('cutover',cutover,
    'accounts',jsonb_build_array(
      jsonb_build_object('legacyId',42,'name','Test Transport','phone','+15550004421',
        'principalPaise',90000,'limitPaise',150000,'interestPaise',50,'bookRef','A p2',
        'rateBps',1800,'dueDays',30,'graceDays',5,
        'lots',jsonb_build_array(jsonb_build_object('day',cutover-35,'paise',30000),
          jsonb_build_object('day',cutover-35,'paise',20000),
          jsonb_build_object('day',cutover-1,'paise',40000))),
      jsonb_build_object('legacyId',43,'name','Settled account','phone','',
        'principalPaise',0,'limitPaise',0,'interestPaise',0,'bookRef','A p3',
        'rateBps',0,'dueDays',30,'graceDays',0,'lots','[]'::jsonb)));
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
  begin
    perform app_private.open_paper(st,'10000000-0000-0000-0000-000000000002',data);
    raise exception 'Wrong owner accepted';
  exception when raise_exception then
    if sqlerrm<>'OPENING_OWNER_OR_STATION' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  begin
    perform app_private.open_paper('a1000000-0000-0000-0000-000000000001',actor,data);
    raise exception 'Existing station accepted';
  exception when raise_exception then
    if sqlerrm<>'OPENING_REQUIRES_EMPTY_STATION' then raise; end if;
  end;
  begin
    perform app_private.open_paper(st,actor,jsonb_set(data,'{accounts,0,lots,1,paise}','40001'));
    raise exception 'Mismatched principal accepted';
  exception when raise_exception then
    if sqlerrm<>'OPENING_RECONCILIATION_FAILED' then raise; end if;
  end;
  if exists(select from public.customers where home_station_id=st) then raise exception 'Partial import'; end if;
  batch:=app_private.open_paper(st,actor,data);
  if app_private.open_paper(st,actor,data) is distinct from batch then raise exception 'Retry failed'; end if;
  begin
    perform app_private.open_paper(st,actor,jsonb_set(data,'{accounts,0,interestPaise}','10'));
    raise exception 'Different payload accepted';
  exception when raise_exception then
    if sqlerrm<>'OPENING_ALREADY_EXISTS' then raise; end if;
  end;
  select account_id into strict acc from app_private.bunk_opening_accounts where station_id=st and legacy_id=42;
  if (select count(*) from public.customers where home_station_id=st and auth_user_id is null)<>2
      or (select count(*) from public.audit_events where request_id=batch and action='PAPER_OPENING')<>2
      or (select count(*) from public.ledger_transactions where station_id=st and business_date=cutover)<>4
      or exists(select from app_private.bunk_entries where station_id=st)
      or exists(select from app_private.bunk_bills where station_id=st)
      or not exists(select from app_private.calculate_credit_account_obligations(acc)
          where outstanding_principal_paise=90000 and outstanding_interest_paise=50
            and available_credit_paise=60000 and total_due_paise=90050)
    then raise exception 'Opening ledger mismatch'; end if;
  select array_agg(source_business_date order by source_occurred_at) into lots
    from app_private.principal_lots_as_of(acc,cutover);
  if lots is distinct from array[cutover-35,cutover-35,cutover-1]
      or not app_private.notification_overdue(acc,cutover)
      or exists(select from app_private.calculate_interest_components(acc,cutover-1))
      or (select count(*) from app_private.calculate_interest_components(acc,cutover))<>2
      or not exists(select from app_private.calculate_interest_components(acc,cutover)
          where source_remaining_principal_paise=30000 and interest_business_date=cutover)
    then raise exception 'FIFO age or interest boundary mismatch'; end if;

  select account_id into strict pending from app_private.bunk_opening_accounts where station_id=st and legacy_id=43;
  insert into auth.users(instance_id,id,aud,role,phone,created_at,updated_at)
    values('00000000-0000-0000-0000-000000000000',new_user,'authenticated','authenticated','15550004422',now(),now());
  phone_body:=jsonb_build_object('stationId',st,'customerId',pending,'phone','+15550004422','key',gen_random_uuid());
  begin
    perform public.bunk_link_paper_phone(phone_body);
    raise exception 'Unverified customer linked';
  exception when raise_exception then
    if sqlerrm<>'BUNK_PHONE_NOT_VERIFIED' then raise; end if;
  end;
  update auth.users set phone_confirmed_at=now() where id=new_user;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
  begin
    perform public.bunk_link_paper_phone(phone_body);
    raise exception 'Nonowner linked a customer';
  exception when raise_exception then
    if sqlerrm<>'BUNK_FORBIDDEN' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub',actor::text,true);
  begin
    perform public.bunk_link_paper_phone(phone_body||jsonb_build_object('customerId',acc));
    raise exception 'Existing phone overwritten';
  exception when raise_exception then
    if sqlerrm<>'BUNK_LINK_UNAVAILABLE' then raise; end if;
  end;
  if public.bunk_link_paper_phone(phone_body)->>'id' is distinct from new_user::text then
    raise exception 'Wrong user';
  end if;
  perform public.bunk_link_paper_phone(phone_body);
  if not exists(select from public.customers c join public.credit_accounts a on c.id=a.customer_id
                 where a.id=pending and c.auth_user_id=new_user and c.phone='+15550004422')
    or (select count(*) from public.audit_events where request_id=(phone_body->>'key')::uuid)<>1 then
    raise exception 'Missing link or duplicate audit';
  end if;
  begin
    perform public.bunk_link_paper_phone(phone_body||jsonb_build_object('key',gen_random_uuid()));
    raise exception 'Re-linked customer';
  exception when raise_exception then
    if sqlerrm<>'BUNK_LINK_UNAVAILABLE' then raise; end if;
  end;
  perform public.post_customer_repayment(acc,st,10000,'PRINCIPAL_ONLY',gen_random_uuid(),10000,0);
  if (select array_agg(source_remaining_principal_paise order by source_occurred_at)
       from app_private.principal_lots_as_of(acc,cutover)) is distinct from array[20000,20000,40000]::bigint[]
    then raise exception 'Same-day opening lots consumed out of order'; end if;
  perform public.post_customer_repayment(acc,st,40050,'SPLIT',gen_random_uuid(),40000,50);
  if app_private.notification_overdue(acc,cutover)
      or not exists(select from app_private.calculate_credit_account_obligations(acc)
                    where outstanding_principal_paise=40000 and outstanding_interest_paise=0)
    then raise exception 'Split payment did not settle oldest lot and opening interest'; end if;
  -- Simulate the first run, downtime, catch-up and duplicate scheduler calls.
  select * into run_result from app_private.run_interest_accrual_for_station(
    st,(cutover+1)::timestamp at time zone 'Asia/Kolkata','TEST',gen_random_uuid(),30);
  if run_result.run_status<>'COMPLETED' or run_result.accrual_rows_created<>1
    or run_result.interest_posted_paise<>0 or exists(
      select from public.interest_accruals where credit_account_id=acc and business_date<>cutover)
    then raise exception 'Repeated pre-cutover accrual or lost grace period'; end if;
  select * into run_result from app_private.run_interest_accrual_for_station(
    st,(cutover+6)::timestamp at time zone 'Asia/Kolkata','TEST',gen_random_uuid(),30);
  -- ₹400 is eligible from cutover+4. Two days at 18%/365 round to 39 paise cumulatively.
  if run_result.run_status<>'COMPLETED' or run_result.accrual_rows_created<>5
    or run_result.interest_posted_paise<>39 or not exists(
      select from public.interest_accruals where credit_account_id=acc and business_date=cutover+5
        and posted_interest_paise=19 and opening_fractional_carry_paise<0)
    then raise exception 'Incorrect accrued paise or carry'; end if;
  select * into run_result from app_private.run_interest_accrual_for_station(
    st,(cutover+6)::timestamp at time zone 'Asia/Kolkata','TEST',gen_random_uuid(),30);
  if run_result.run_status<>'COMPLETED' or run_result.accrual_rows_created<>0
    or not exists(select from app_private.calculate_credit_account_obligations(acc)
                  where outstanding_interest_paise=39 and outstanding_principal_paise=40000)
    then raise exception 'Duplicate interest posting'; end if;
end;
$test$;
select pass('Paper openings are atomic, scoped, replay-safe, date-aware and repayable');
set constraints all immediate;
select pass('Deferred ledger shape and accounting checks passed');
select * from finish();
rollback;
