-- Shift the two request deadlines inside this transaction. No sleep or clock change.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(5);
set local role authenticated;
do $$
declare
  station jsonb := '{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  owner_id text := '10000000-0000-0000-0000-000000000001';
  customer text := '10000000-0000-0000-0000-000000000005';
  driver text := '10000000-0000-0000-0000-000000000006';
  product uuid;
  token text;
  request jsonb;
  pending uuid;
  approved uuid;
begin
  perform set_config('request.jwt.claim.sub',owner_id,true);
  product := (public.bunk('product',station || jsonb_build_object('key',gen_random_uuid(),
    'name','Expiry test','rate',10000,'stock',1000000,'nozzle','P2'))->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',driver,true);
  token := public.bunk('issue_qr',station || jsonb_build_object('key',gen_random_uuid()))->>'token';
  perform set_config('request.jwt.claim.sub',owner_id,true);
  request := station || jsonb_build_object('productId',product,'token',token,'amount',500000);
  pending := (public.bunk('request',request || jsonb_build_object(
    'key',gen_random_uuid(),'vehicle','AP16AB2486'))->>'id')::uuid;
  approved := (public.bunk('request',request || jsonb_build_object(
    'key',gen_random_uuid(),'vehicle','DL 1 CAB 1234'))->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('decide',station || jsonb_build_object('key',gen_random_uuid(),
    'id',approved,'approve',true));
  perform set_config('test.pending',pending::text,true);
  perform set_config('test.approved',approved::text,true);
end $$;
reset role;
update app_private.bunk_requests set expires_at=clock_timestamp()
where id in (current_setting('test.pending')::uuid,current_setting('test.approved')::uuid);

select is(
  (select count(*) from jsonb_array_elements(public.bunk('state',
    '{"stationId":"a1000000-0000-0000-0000-000000000001"}')->'requests') q
   where q->>'id' in (current_setting('test.pending'),current_setting('test.approved'))
     and q->>'status'='EXPIRED'),
  2::bigint, 'Both pending and approved requests display expired at the deadline'
);
select is(app_private.bunk_reserved('a3000000-0000-0000-0000-000000000001'),0::bigint,
  'Expired approval no longer reserves credit');
select throws_ok($q$select public.bunk('decide',jsonb_build_object(
  'stationId','a1000000-0000-0000-0000-000000000001','id',current_setting('test.pending'),
  'key',gen_random_uuid(),'approve',true))$q$,'P0001','BUNK_REQUEST_EXPIRED',
  'An expired request cannot be accepted');
set local request.jwt.claim.sub = '10000000-0000-0000-0000-000000000001';
select throws_ok($q$select public.bunk('start_fill',jsonb_build_object(
  'stationId','a1000000-0000-0000-0000-000000000001','id',current_setting('test.approved'),
  'key',gen_random_uuid()))$q$,'P0001','BUNK_REQUEST_EXPIRED',
  'An expired approval cannot start dispensing');
select is((select count(*) from app_private.bunk_bills where request_id in
  (current_setting('test.pending')::uuid,current_setting('test.approved')::uuid)),0::bigint,
  'Neither expired request has a bill');
select * from finish();
rollback;
