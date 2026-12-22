-- Run using the local synthetic north station and roll back all postings.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(6);

create function pg_temp.blocked(op text, payload jsonb, msg text)
returns void language plpgsql security invoker set search_path='' as $$
begin
  perform public.bunk(op,payload);
  raise exception 'Unexpected success: %',op;
exception when raise_exception then
  if sqlerrm<>msg then raise; end if;
end;
$$;
grant execute on function pg_temp.blocked(text,jsonb,text) to authenticated;
set local role authenticated;
do $test$
declare
  owner_id text:='10000000-0000-0000-0000-000000000001';
  manager text:='10000000-0000-0000-0000-000000000003';
  attendant text:='10000000-0000-0000-0000-000000000004';
  customer text:='10000000-0000-0000-0000-000000000005';
  driver text:='10000000-0000-0000-0000-000000000006';
  other text:='a3000000-0000-0000-0000-000000000002';
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  account jsonb:=st||'{"customerId":"a3000000-0000-0000-0000-000000000001"}';
  cap jsonb:=st||'{"id":"a4000000-0000-0000-0000-000000000001","transactionLimit":50000,"dailyLimit":100000}';
  form jsonb;
  request jsonb;
  find_body jsonb;
  qr jsonb;
  ticket jsonb;
  bill jsonb;
  update_body jsonb;
  s jsonb;
  prod text;
  phone text;
  person text;
  amt bigint;
begin
  perform set_config('request.jwt.claim.sub',owner_id,true);
  prod:=public.bunk('product',st||jsonb_build_object('name','Petrol','nozzle','P1','rate',10600,
    'stock',3400000,'key',gen_random_uuid()))->>'id';
  form:=account||jsonb_build_object('key',gen_random_uuid(),'amount',50000,'driverId',cap->>'id',
    'vehicle','AP 16 AB 2486','productId',prod,'minutes',60);
  foreach person in array array[owner_id,manager,attendant,driver] loop
    perform set_config('request.jwt.claim.sub',person,true);
    perform pg_temp.blocked('preapprove',form,'BUNK_FORBIDDEN');
    if person<>owner_id then
      perform pg_temp.blocked('adjust_principal',form,'BUNK_FORBIDDEN');
    end if;
    if person in (driver,attendant) then
      perform pg_temp.blocked('driver_limits',cap||jsonb_build_object('key',gen_random_uuid()),'BUNK_FORBIDDEN');
    end if;
  end loop;
  foreach person in array array[manager,owner_id,customer] loop
    perform set_config('request.jwt.claim.sub',person,true);
    perform public.bunk('driver_limits',cap||jsonb_build_object('key',gen_random_uuid()));
  end loop;
  s:=public.bunk('state',st);
  phone:=s#>>'{customers,0,phone}';
  if not s->'drivers' @> jsonb_build_array(cap-'stationId') then raise exception 'missing driver settings'; end if;
  perform pg_temp.blocked('preapprove',form||jsonb_build_object('customerId',other),'BUNK_FORBIDDEN');
  perform pg_temp.blocked('preapprove',form||'{"amount":50001}','BUNK_DRIVER_LIMIT');
  perform pg_temp.blocked('preapprove',form||'{"vehicle":"X"}','BUNK_VEHICLE_INVALID');
  perform pg_temp.blocked('preapprove',form||'{"minutes":1441}','BUNK_INVALID_MINUTES');
  request:=public.bunk('preapprove',form);
  if length(request->>'code') is distinct from 16 or public.bunk('preapprove',form)<>request-'code' then
    raise exception 'Missing code or code disclosed on retry'; end if;
  s:=public.bunk('state',st);
  if s::text like '%'||(request->>'code')||'%' or (s#>>'{customers,0,available}')::bigint<>2450000
    or not (s->'requests' @> '[{"advance":true,"status":"APPROVED"}]') then raise exception 'reservation failed'; end if;
  perform set_config('request.jwt.claim.sub',driver,true);
  qr:=st||jsonb_build_object('token',public.bunk('issue_qr',st||jsonb_build_object('key',gen_random_uuid()))->>'token');
  perform pg_temp.blocked('cancel_advance',form||jsonb_build_object('id',request->>'id','key',gen_random_uuid()),'BUNK_FORBIDDEN');
  perform set_config('request.jwt.claim.sub',attendant,true);
  ticket:=qr||jsonb_build_object('id',request->>'id','key',gen_random_uuid(),'vehicle',form->>'vehicle');
  perform pg_temp.blocked('redeem',ticket,'BUNK_SHIFT_REQUIRED');
  perform public.bunk('open_shift',st||jsonb_build_object('nozzle','P1','opening',0,'float',0,'key',gen_random_uuid()));
  if (public.bunk('lookup',qr)#>>'{advances,0,id}') is distinct from request->>'id' then raise exception 'QR mismatch'; end if;
  perform pg_temp.blocked('redeem',ticket||'{"vehicle":"AP 16 AA 2486"}','BUNK_VEHICLE_MISMATCH');
  perform pg_temp.blocked('redeem',ticket||'{"token":"invalid"}','BUNK_QR_INVALID');
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('driver_limits',cap||jsonb_build_object('key',gen_random_uuid(),'dailyLimit',49999));
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform pg_temp.blocked('redeem',ticket,'BUNK_DRIVER_LIMIT');
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('driver_limits',cap||jsonb_build_object('key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform public.bunk('redeem',ticket);
  perform public.bunk('redeem',ticket);
  perform pg_temp.blocked('redeem',ticket||jsonb_build_object('key',gen_random_uuid()),'BUNK_ADVANCE_UNAVAILABLE');
  bill:=st||jsonb_build_object('productId',prod,'nozzle','P1','requestId',request->>'id','method','CREDIT',
    'key',gen_random_uuid(),'amount',42400,'volume',4000,'vehicle',form->>'vehicle');
  perform pg_temp.blocked('sale',bill||'{"amount":53000,"volume":5000}','BUNK_APPROVAL_REQUIRED');
  perform public.bunk('sale',bill);
  perform public.bunk('sale',bill);
  perform pg_temp.blocked('sale',bill||jsonb_build_object('key',gen_random_uuid()),'BUNK_APPROVAL_REQUIRED');

  -- A driver need not own a phone. Only the approving customer sees this code.
  perform set_config('request.jwt.claim.sub',customer,true);
  person:=public.bunk('driver',account||jsonb_build_object('phone','9898989012','name','Sample Driver',
    'key',gen_random_uuid(),'transactionLimit',null,'dailyLimit',null))->>'id';
  request:=public.bunk('preapprove',form||jsonb_build_object('driverId',person,'key',gen_random_uuid()));
  find_body:=st||jsonb_build_object('phone',phone,'code',request->>'code');
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform pg_temp.blocked('find_advance',st||jsonb_build_object('phone',phone),'BUNK_ADVANCE_UNAVAILABLE');
  perform pg_temp.blocked('find_advance',find_body||'{"phone":"9876543109"}','BUNK_ADVANCE_UNAVAILABLE');
  perform pg_temp.blocked('find_advance',find_body||'{"code":"INVALID"}','BUNK_ADVANCE_UNAVAILABLE');
  if jsonb_array_length(public.bunk('lookup',qr)->'advances')<>0 then raise exception 'wrong driver matched'; end if;
  if (public.bunk('find_advance',find_body)#>>'{advances,0,id}') is distinct from request->>'id' then raise exception 'not found'; end if;
  perform public.bunk('redeem',find_body||jsonb_build_object('id',request->>'id','vehicle',form->>'vehicle','key',gen_random_uuid()));
  perform pg_temp.blocked('find_advance',find_body,'BUNK_ADVANCE_UNAVAILABLE');
  perform public.bunk('sale',bill||jsonb_build_object('requestId',request->>'id','key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub',customer,true);
  request:=public.bunk('preapprove',form||jsonb_build_object('driverId',null,'key',gen_random_uuid()));
  perform public.bunk('cancel_advance',st||jsonb_build_object('id',request->>'id','key',gen_random_uuid()));
  s:=public.bunk('state',st);
  if (s#>>'{customers,0,available}')::bigint<>2415200 then raise exception 'failed to release unused credit'; end if;
  perform set_config('request.jwt.claim.sub',owner_id,true);
  update_body:=account||jsonb_build_object('expectedPrincipal',84800,'principal',90000,'reason','Opening test correction','key',gen_random_uuid());
  perform pg_temp.blocked('adjust_principal',update_body||'{"reason":"x"}','BUNK_INVALID_ADJUSTMENT');
  perform pg_temp.blocked('adjust_principal',update_body||'{"principal":2500001}','BUNK_INVALID_ADJUSTMENT');
  perform public.bunk('adjust_principal',update_body);
  perform public.bunk('adjust_principal',update_body);
  perform pg_temp.blocked('adjust_principal',update_body||jsonb_build_object('key',gen_random_uuid()),'BUNK_BALANCE_CHANGED');
  perform public.bunk('adjust_principal',update_body||jsonb_build_object('key',gen_random_uuid(),'expectedPrincipal',90000,'principal',80000));
  update_body:=account||jsonb_build_object('key',gen_random_uuid(),'limit',2080000,'targetAvailable',2000000,
     'rateBps',1450,'graceDays',6,'dueDays',35);
  perform pg_temp.blocked('terms',update_body||'{"targetAvailable":2050000}','BUNK_BALANCE_CHANGED');
  perform public.bunk('terms',update_body);
  perform set_config('request.jwt.claim.sub',customer,true);
  s:=public.bunk('state',st);
  if jsonb_array_length(s->'adjustments')<>2 or not s->'customers' @>
    '[{"available":2000000,"principal":80000,"limit":2080000,"dueDays":35,"graceDays":6,"rateBps":1450}]'
    then raise exception 'incorrect statement after adjustment'; end if;
  perform set_config('request.jwt.claim.sub',driver,true);
  if public.bunk('state',st)?'adjustments' then raise exception 'leaked financial history'; end if;
end;
$test$;
reset role;
set constraints all immediate;
select is((select count(*) from app_private.bunk_bills),2::bigint,'QR and fallback code each bill once');
select is((select count(*) from app_private.bunk_requests where status='COMPLETED'),2::bigint,'No second approval needed');
select is((select count(*) from app_private.bunk_adjustments),2::bigint,'Owner adjustments are recorded once');
select is((select sum(source_remaining_principal_paise)::bigint from app_private.principal_lots_as_of(
  'a3000000-0000-0000-0000-000000000001',(now() at time zone 'Asia/Kolkata')::date)),80000::bigint,
  'Interest principal lots reflect increases and decreases');
select is((select count(*) from app_private.notification_outbox where kind='approval'),0::bigint,
  'Advance authorization never queues a second approval');
select ok(not has_function_privilege('authenticated','app_private.bunk_match_advances(public.stations,jsonb)','execute')
  and not has_function_privilege('authenticated','app_private.bunk_adjust_principal(public.stations,jsonb)','execute')
  and not has_table_privilege('authenticated','app_private.bunk_adjustments','SELECT'),
  'Helpers and raw adjustments are not client-accessible');
-- A principal-only account must be visible to both interest entry points.
set constraints all deferred;
do $opening$
declare
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000002"}';
  account jsonb:=st||'{"customerId":"a3000000-0000-0000-0000-000000000002"}';
  station uuid:=(st->>'stationId')::uuid;
  run_result record;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  perform public.bunk('adjust_principal',account||jsonb_build_object('principal',50000,
    'expectedPrincipal',0,'reason','Opening balance test','key',gen_random_uuid()));
  select * into strict run_result from app_private.run_interest_accrual_for_station(
    station,now()+interval '2 days','TEST',gen_random_uuid(),3);
  if run_result.accounts_examined<>1 or run_result.account_days_processed<>2 then
    raise exception 'Missing account accrual: %, %, %',run_result.run_status,run_result.result_code,run_result.accounts_examined;
  end if;
end;
$opening$;
set constraints all immediate;
-- A customer may be on the way tomorrow. Close the station today but never
-- release fuel after day close or keep expired credit reserved.
set constraints all deferred;
do $closing$
declare
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  pending jsonb;
  sh uuid;
  product uuid;
  s jsonb;
begin
  select id into strict sh from app_private.bunk_shifts where status='OPEN';
  select fuel_product_id into strict product from app_private.bunk_products where nozzle='P1';
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000004',true);
  perform public.bunk('close_shift',st||jsonb_build_object('id',sh,'cash',0,'closing',8000,'key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',true);
  pending:=public.bunk('preapprove',st||jsonb_build_object('productId',product,'amount',50000,
    'vehicle','AP 16 AB 2486','minutes',1440,'key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  perform public.bunk('verify_shift',st||jsonb_build_object('id',sh,'key',gen_random_uuid()));
  perform public.bunk('entry',st||jsonb_build_object('kind','DAY_CLOSE','label','Test close','key',gen_random_uuid()));
  perform pg_temp.blocked('redeem',st||pending||jsonb_build_object('key',gen_random_uuid()),'BUNK_DAY_CLOSED');
  update app_private.bunk_requests set expires_at=clock_timestamp()-interval '1 second' where id=(pending->>'id')::uuid;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',true);
  s:=public.bunk('state',st);
  if (s#>>'{customers,0,available}')::bigint<>2000000 or not (s->'requests' @> '[{"advance":true,"status":"EXPIRED"}]')
    then raise exception 'Expired voucher did not release credit'; end if;
end;
$closing$;
set constraints all immediate;
select * from finish();
rollback;
