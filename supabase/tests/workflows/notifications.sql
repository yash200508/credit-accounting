-- Run after seed as postgres. No external messages and no persistent changes.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(2);

update auth.users set phone='15550101101',phone_confirmed_at=now() where id='10000000-0000-0000-0000-000000000005';
set local role authenticated;
do $$
declare
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  owner_id text:='10000000-0000-0000-0000-000000000001';
  stranger text:='10000000-0000-0000-0000-000000000002';
  customer text:='10000000-0000-0000-0000-000000000005';
  driver text:='10000000-0000-0000-0000-000000000006';
  pref jsonb;
  sale jsonb;
  prod uuid;
  token text;
  qid uuid;
begin
  if has_function_privilege(current_user,'app_private.notification_worker(text,jsonb)','EXECUTE')
    or has_table_privilege(current_user,'app_private.notification_preferences','SELECT') then
    raise exception 'Worker privileges leaked'; end if;
  perform set_config('request.jwt.claim.sub',stranger,true);
  begin
    perform public.bunk_notifications('state',st);
    raise exception 'Cross-station access';
  exception when raise_exception then if sqlerrm<>'BUNK_NO_ACCESS' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',driver,true);
  begin
    perform public.bunk_notifications('preferences',st||'{"whatsapp":true}'::jsonb);
    raise exception 'Driver WhatsApp opt-in';
  exception when raise_exception then if sqlerrm<>'BUNK_CONFIRMED_CUSTOMER_REQUIRED' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',customer,true);
  pref:=public.bunk_notifications('state',st);
  if pref is distinct from '{"push":false,"whatsapp":false,"language":"en","usage":null}'::jsonb then
    raise exception 'Not opt-in'; end if;
  pref:=public.bunk_notifications('preferences',st||jsonb_build_object('language','te','whatsapp',true,
    'pushToken',repeat('x',50)));
  if pref is distinct from '{"push":true,"whatsapp":true,"language":"te","usage":null}'::jsonb then
    raise exception 'Bad preference projection'; end if;
  token:=public.bunk('issue_qr',st||jsonb_build_object('key',gen_random_uuid()))->>'token';
  perform set_config('request.jwt.claim.sub',owner_id,true);
  perform public.bunk_notifications('budget',st||'{"alertPaise":11}'::jsonb);
  perform public.bunk_notifications('preferences',st||jsonb_build_object('pushToken',repeat('y',50)));
  prod:=(public.bunk('product',st||jsonb_build_object('key',gen_random_uuid(),'name','Test Diesel',
      'rate',10000,'stock',1000000,'nozzle','D2'))->>'id')::uuid;
  qid:=(public.bunk('request',st||jsonb_build_object('key',gen_random_uuid(),'token',token,'vehicle','24-BH-1234-AA',
    'productId',prod,'amount',10000))->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('decide',st||jsonb_build_object('key',gen_random_uuid(),'id',qid,'approve',true));
  perform set_config('request.jwt.claim.sub',owner_id,true);
  perform public.bunk('start_fill',st||jsonb_build_object('key',gen_random_uuid(),'id',qid));
  sale:=st||jsonb_build_object('key',gen_random_uuid(),'requestId',qid,'vehicle','24-BH-1234-AA','method','CREDIT',
    'productId',prod,'amount',9900,'volume',990,'nozzle','D2');
  perform public.bunk('sale',sale);
  perform public.bunk('sale',sale);
  perform public.bunk('repay',st||jsonb_build_object('key',gen_random_uuid(),
    'customerId','a3000000-0000-0000-0000-000000000001','principal',1000,'method','CASH'));
  perform public.bunk('sale',st||jsonb_build_object('key',gen_random_uuid(),'method','CASH',
    'productId',prod,'amount',5000,'volume',500,'nozzle','D2'));
end;
$$;
reset role;
do $$
declare
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  j jsonb;
  r jsonb;
begin
  if (select count(*) from app_private.notification_outbox where channel='whatsapp')<>3
    or (select count(*) from app_private.notification_outbox where kind='stock')<>1 then
    raise exception 'Duplicate or wrong audience'; end if;
  j:=app_private.notification_worker('claim','{"channels":["whatsapp"]}');
  if j->>'kind' is distinct from 'receipt' or j->>'language' is distinct from 'te'
      or j->>'destination' is distinct from '15550101101' then raise exception 'Bad claim'; end if;
  perform app_private.notification_worker('finish',jsonb_build_object('id',j->>'id','status','sent'));
  perform app_private.notification_worker('finish',jsonb_build_object('id',j->>'id','status','failed'));
  r:=public.bunk_notifications('state',st);
  if r#>>'{usage,estimatedPaise}' is distinct from '12' or r#>>'{usage,alert}' is distinct from 'true'
      or not exists (select from app_private.notification_outbox where kind='budget' and channel='push')
    then raise exception 'Bad estimate or missing budget alert'; end if;
  update auth.users set phone='15550101102' where id='10000000-0000-0000-0000-000000000005';
  if app_private.notification_worker('claim','{"channels":["whatsapp"]}') is not null then
    raise exception 'Sent to changed number'; end if;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',true);
  perform public.bunk_notifications('preferences',st||'{"clearPush":true,"whatsapp":false}'::jsonb);
  if exists(select from app_private.notification_outbox where recipient=auth.uid() and status='pending')
    then raise exception 'Opt-out ignored'; end if;
  if app_private.notification_worker('otp_claim','{"event":"test-event"}') is distinct from '"claimed"'::jsonb
    then raise exception 'OTP claim'; end if;
  if app_private.notification_worker('otp_claim','{"event":"test-event"}') is distinct from '"sending"'::jsonb
    then raise exception 'OTP replay'; end if;
  perform app_private.notification_worker('otp_finish','{"event":"test-event","status":"sent"}');
  if app_private.notification_worker('otp_claim','{"event":"test-event"}') is distinct from '"sent"'::jsonb
    then raise exception 'OTP replay after success'; end if;
  perform app_private.notification_worker('daily');
end;
$$;
set constraints all immediate;
select is(
  (select count(*) from app_private.notification_outbox
   where channel = 'whatsapp' and status = 'sent'),
  1::bigint,
  'Only the consented delivery was recorded as sent after retries and opt-out'
);
select is(
  app_private.notification_worker('otp_claim','{"event":"test-event"}'),
  '"sent"'::jsonb,
  'Daily processing preserves OTP replay protection'
);
select * from finish();
rollback;
