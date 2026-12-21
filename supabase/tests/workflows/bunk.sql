-- Run with supabase test db on a freshly seeded local database.
-- No Auth passwords, external services or privileged local seed reset required.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(2);

set local role authenticated;
do $$
declare
  s jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  cust uuid:='a3000000-0000-0000-0000-000000000001';
  owner_id text:='10000000-0000-0000-0000-000000000001';
  unrelated text:='10000000-0000-0000-0000-000000000002';
  manager text:='10000000-0000-0000-0000-000000000003';
  attendant text:='10000000-0000-0000-0000-000000000004';
  customer text:='10000000-0000-0000-0000-000000000005';
  driver text:='10000000-0000-0000-0000-000000000006';
  pid uuid;
  qid uuid;
  sid uuid;
  token text;
  msg jsonb;
  result jsonb;
  state jsonb;
  invalid text;
begin
  perform set_config('request.jwt.claim.sub',unrelated,true);
  begin
    perform public.bunk('state',s);
    raise exception 'Station isolation failed';
  exception when raise_exception then if sqlerrm<>'BUNK_NO_ACCESS' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',owner_id,true);
  perform public.bunk('policy',s||jsonb_build_object('key',gen_random_uuid(),'limit',100000));
  pid:=(public.bunk('product',s||jsonb_build_object('key',gen_random_uuid(),'name','Fuel','rate',10000,
    'stock',1000000,'capacity',1250000,'nozzle','A1'))->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',manager,true);
  begin
    perform public.bunk('customer',s||jsonb_build_object('key',gen_random_uuid(),'name','New Person',
      'limit',100001,'phone','+15550103333'));
    raise exception 'Excess ceiling accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_MANAGER_LIMIT' then raise; end if; end;
  perform public.bunk('customer',s||jsonb_build_object('key',gen_random_uuid(),'name','New Person',
    'limit',100000,'phone','+15550103333'));
  perform set_config('request.jwt.claim.sub',owner_id,true);
  perform public.bunk('terms',s||jsonb_build_object('key',gen_random_uuid(),'customerId',cust,
    'limit',2500000,'rateBps',1000,'dueDays',30,'graceDays',10));
  perform public.bunk('price',s||jsonb_build_object('key',gen_random_uuid(),'productId',pid,'rate',10000));
  perform set_config('request.jwt.claim.sub',customer,true);
  result:=public.bunk('driver',s||jsonb_build_object('key',gen_random_uuid(),'customerId',cust,
    'name','Second Driver','phone','+15550103334'));
  perform public.bunk('toggle_driver',s||jsonb_build_object('key',gen_random_uuid(),'id',result->>'id','active',false));
  perform public.bunk('issue_qr',s||jsonb_build_object('key',gen_random_uuid()));
  perform public.bunk('revoke_qr',s||jsonb_build_object('key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub',driver,true);
  state:=public.bunk('state',s);
  if state->>'role'<>'DRIVER' or state->'customers'<>'[]'::jsonb then raise exception 'Driver leak'; end if;
  token:=public.bunk('issue_qr',s||jsonb_build_object('key',gen_random_uuid()))->>'token';
  perform set_config('request.jwt.claim.sub',attendant,true);
  sid:=(public.bunk('open_shift',s||jsonb_build_object('key',gen_random_uuid(),'nozzle','A1','opening',0,'float',0))->>'id')::uuid;
  result:=public.bunk('lookup',s||jsonb_build_object('token',token));
  if (result->>'id')::uuid is distinct from cust then raise exception 'Lookup failed'; end if;
  foreach invalid in array array['X','00000000','AP16AB123','AP/16/AB/2486','-AP16AB2486',
                                'AP16AB2486-', 'AP16AB2486'||chr(10), 'AP'||repeat(' ',30)||'16AB2486'] loop
    begin
      perform public.bunk('request',s||jsonb_build_object('key',gen_random_uuid(),'token',token,
        'vehicle',invalid,'productId',pid,'amount',500000));
      raise exception 'Invalid credit plate accepted: %',invalid;
    exception when raise_exception then if sqlerrm<>'BUNK_VEHICLE_INVALID' then raise; end if; end;
  end loop;
  begin
    perform public.bunk('sale',s||jsonb_build_object('key',gen_random_uuid(),'method','CASH','vehicle','X',
      'productId',pid,'amount',5000,'volume',500,'nozzle','A1'));
    raise exception 'Invalid walk-in plate accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_VEHICLE_INVALID' then raise; end if; end;
  qid:=(public.bunk('request',s||jsonb_build_object('key',gen_random_uuid(),'token',token,'vehicle',' ap 16 ab 2486 ',
    'productId',pid,'amount',500000))->>'id')::uuid;
  begin
    perform public.post_fuel_credit_transaction(cust,(s->>'stationId')::uuid,pid,500000,gen_random_uuid());
    raise exception 'Bypass allowed';
  exception when raise_exception then if sqlerrm<>'BUNK_USE_STATION_WORKFLOW' then raise; end if; end;
  begin
    perform public.bunk('start_fill',s||jsonb_build_object('key',gen_random_uuid(),'id',qid));
    raise exception 'Dispensing before approval';
  exception when raise_exception then if sqlerrm<>'BUNK_REQUEST_UNAVAILABLE' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('decide',s||jsonb_build_object('key',gen_random_uuid(),'id',qid,'approve',true));
  state:=public.bunk('state',s);
  if (state#>>'{customers,0,available}')::bigint is distinct from 2000000 then raise exception 'Reservation failed'; end if;
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform public.bunk('start_fill',s||jsonb_build_object('key',gen_random_uuid(),'id',qid));
  msg:=s||jsonb_build_object('key',gen_random_uuid(),'requestId',qid,'vehicle','AP 16 AB 2486','method','CREDIT',
    'productId',pid,'amount',480000,'volume',48000,'nozzle','A1');
  begin
    perform public.bunk('sale',msg||jsonb_build_object('vehicle','AP 16 AB 2487'));
    raise exception 'Wrong approved vehicle accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_APPROVAL_REQUIRED' then raise; end if; end;
  result:=public.bunk('sale',msg);
  if public.bunk('sale',msg) is distinct from result then raise exception 'Receipt replay mismatch'; end if;
  begin
    perform public.bunk('sale',msg||jsonb_build_object('key',gen_random_uuid()));
    raise exception 'Double spending accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_APPROVAL_REQUIRED' then raise; end if; end;
  perform public.bunk('repay',s||jsonb_build_object('key',gen_random_uuid(),'customerId',cust,
    'principal',200000,'interest',0,'method','UPI','reference','R12345'));
  begin
    perform public.bunk('repay',s||jsonb_build_object('key',gen_random_uuid(),'customerId',cust,
      'principal',10000,'method','CASH'));
    raise exception 'Collection without fresh QR accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_QR_INVALID' then raise; end if; end;
  perform public.bunk('lookup',s||jsonb_build_object('token',token));
  perform public.bunk('repay',s||jsonb_build_object('key',gen_random_uuid(),'customerId',cust,
    'principal',10000,'method','CASH'));
  perform public.bunk('sale',s||jsonb_build_object('key',gen_random_uuid(),'method','CASH',
    'productId',pid,'amount',5000,'volume',500,'nozzle','A1'));
  perform public.bunk('close_shift',s||jsonb_build_object('key',gen_random_uuid(),'id',sid,'closing',48500,'cash',15000));
  perform set_config('request.jwt.claim.sub',manager,true);
  perform public.bunk('verify_shift',s||jsonb_build_object('key',gen_random_uuid(),'id',sid));
  perform public.bunk('entry',s||jsonb_build_object('key',gen_random_uuid(),'kind','PURCHASE','label','Depot',
    'amount',80000,'volume',10000,'productId',pid));
  perform public.bunk('entry',s||jsonb_build_object('key',gen_random_uuid(),'kind','SUPPLIER_PAYMENT','label','Depot','amount',5000));
  perform public.bunk('entry',s||jsonb_build_object('key',gen_random_uuid(),'kind','DAY_CLOSE'));
  state:=public.bunk('state',s);
  if (state#>>'{products,0,stock}')::bigint is distinct from 961500 then raise exception 'Stock mismatch'; end if;
  if (state#>>'{products,0,capacity}')::bigint is distinct from 1250000
    or (state#>>'{suppliers,0,due}')::bigint is distinct from 75000
    or (state#>>'{daily,-1,sales}')::bigint is distinct from 485000
    or (state#>>'{daily,-1,collections}')::bigint is distinct from 210000
    then raise exception 'Station reporting mismatch'; end if;
  perform set_config('request.jwt.claim.sub',customer,true);
  state:=public.bunk('state',s);
  if (state#>>'{customers,0,principal}')::bigint is distinct from 270000 or jsonb_array_length(state->'bills')<>1
    then raise exception 'Customer balance or scope mismatch'; end if;
  if state ? 'suppliers' or state ? 'daily' or (state#>>'{bills,0,approvedAmount}')::bigint is distinct from 500000
    then raise exception 'Customer receipt or scope mismatch'; end if;
end;
$$;
reset role;
set constraints all immediate;
select is(
  (select count(*) from app_private.bunk_bills
   where station_id = 'a1000000-0000-0000-0000-000000000001' and method = 'CREDIT'),
  1::bigint,
  'Five-role workflow posts exactly one authorized credit bill after retries'
);
select is(
  (select sum(amount_paise) from app_private.bunk_bills
   where station_id = 'a1000000-0000-0000-0000-000000000001'),
  485000::numeric,
  'Cash and credit bills agree with the closed day total in paise'
);
select * from finish();
rollback;
