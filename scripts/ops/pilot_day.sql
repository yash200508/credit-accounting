-- Synthetic input for rehearse.py only. Its temporary marker and loopback
-- guard prevent this file running accidentally on a linked station.
do $$
declare
  owner_id text:='10000000-0000-0000-0000-000000000001';
  manager text:='10000000-0000-0000-0000-000000000003';
  attendant text:='10000000-0000-0000-0000-000000000004';
  customer text:='10000000-0000-0000-0000-000000000005';
  driver text:='10000000-0000-0000-0000-000000000006';
  st jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  product uuid;
  shift_id uuid;
  credential text;
  rid uuid;
  sale jsonb;
  repayment integer := 900000;
begin
  if inet_server_addr() is distinct from '127.0.0.1'::inet or
     to_regclass('pg_temp.bunkwise_synthetic_rehearsal') is null then
    raise exception 'Use rehearse.py with a new local fixture database';
  end if;
  if exists(select from pg_temp.bunkwise_synthetic_rehearsal where marker) then repayment:=850000; end if;
  update auth.users set phone='15550101101',phone_confirmed_at=now()
    where id='10000000-0000-0000-0000-000000000005';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',owner_id,true);
  product:=(public.bunk('product',st||jsonb_build_object(
    'key',gen_random_uuid(),'name','Sample fuel','rate',10000,'nozzle','P1',
    'stock',2000000,'capacity',3000000))->>'id')::uuid;
  perform public.bunk_notifications('preferences',st||jsonb_build_object('pushToken',repeat('y',50)));
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk_notifications('preferences',st||jsonb_build_object(
    'language','te','whatsapp',true,'pushToken',repeat('x',50)));
  perform set_config('request.jwt.claim.sub',driver,true);
  credential:=public.bunk('issue_qr',st||jsonb_build_object('key',gen_random_uuid()))->>'token';
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform public.bunk('entry',st||jsonb_build_object('key',gen_random_uuid(),'kind','CHECK_IN'));
  shift_id:=(public.bunk('open_shift',st||jsonb_build_object(
    'key',gen_random_uuid(),'nozzle','P1','opening',0,'float',0))->>'id')::uuid;
  for i in 1..200 loop
    sale:=st||jsonb_build_object('key',gen_random_uuid(),'productId',product,
      'vehicle','AP16AB'||lpad(i::text,4,'0'),'nozzle','P1','volume',5000,'amount',50000);
    if i<=30 then
      rid:=(public.bunk('request',st||jsonb_build_object('key',gen_random_uuid(),
        'token',credential,'vehicle','AP16AB'||lpad(i::text,4,'0'),'productId',product,'amount',30000))->>'id')::uuid;
      perform set_config('request.jwt.claim.sub',customer,true);
      perform public.bunk('decide',st||jsonb_build_object('key',gen_random_uuid(),'id',rid,'approve',true));
      perform set_config('request.jwt.claim.sub',attendant,true);
      perform public.bunk('start_fill',st||jsonb_build_object('key',gen_random_uuid(),'id',rid));
      sale:=sale||jsonb_build_object('requestId',rid,'method','CREDIT','volume',3000,'amount',30000);
    elsif i<=115 then
      sale:=sale||jsonb_build_object('method','UPI','reference','TEST'||i);
    else
      sale:=sale||jsonb_build_object('method','CASH');
    end if;
    perform public.bunk('sale',sale);
  end loop;
  perform public.bunk('close_shift',st||jsonb_build_object(
    'key',gen_random_uuid(),'id',shift_id,'closing',940000,'cash',4250000));
  perform public.bunk('entry',st||jsonb_build_object('key',gen_random_uuid(),'kind','CHECK_OUT'));
  perform set_config('request.jwt.claim.sub',manager,true);
  perform public.bunk('verify_shift',st||jsonb_build_object('key',gen_random_uuid(),'id',shift_id));
  perform public.bunk('repay',st||jsonb_build_object('key',gen_random_uuid(),
    'customerId','a3000000-0000-0000-0000-000000000001','principal',repayment,
    'method','UPI','reference','TEST-REPAYMENT'));
  perform public.bunk('entry',st||jsonb_build_object('key',gen_random_uuid(),'kind','PURCHASE',
    'label','Depot','amount',8460000,'volume',940000,'productId',product));
  perform public.bunk('entry',st||jsonb_build_object('key',gen_random_uuid(),'kind','EXPENSE',
    'label','Supplies','amount',10000,'method','CASH'));
  perform public.bunk('entry',st||jsonb_build_object('key',gen_random_uuid(),'kind','DAY_CLOSE'));
  reset role;
  set constraints all immediate;
end $$;
