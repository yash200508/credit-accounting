-- Disposable users from seed.sql only. No OTP, remote service or irreversible writes.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(6);

-- A manager assigned to two stations in a single organization.
insert into public.station_memberships(organization_id,station_id,user_id,status,created_by,updated_by)
select organization_id,'a1000000-0000-0000-0000-000000000002',user_id,status,created_by,updated_by
from public.station_memberships where id='a7100000-0000-0000-0000-000000000003';
insert into public.role_assignments(organization_id,station_id,user_id,role,created_by)
select organization_id,'a1000000-0000-0000-0000-000000000002',user_id,role,created_by
from public.role_assignments where id='a6000000-0000-0000-0000-000000000003';
update auth.users set phone='15550101003',phone_confirmed_at=now()
  where id='10000000-0000-0000-0000-000000000003';

create function pg_temp.expect_denied(action text, payload jsonb, expected text)
returns void language plpgsql security invoker set search_path = '' as $$
begin
  perform public.bunk(action,payload);
  raise exception 'Unexpectedly authorized %', action;
exception when raise_exception then
  if sqlerrm <> expected then raise; end if;
end;
$$;
grant execute on function pg_temp.expect_denied(text,jsonb,text) to authenticated;

set local role authenticated;
do $$
declare
  north jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000001"}';
  south jsonb:='{"stationId":"a1000000-0000-0000-0000-000000000002"}';
  boss text:='10000000-0000-0000-0000-000000000001';
  manager text:='10000000-0000-0000-0000-000000000003';
  attendant text:='10000000-0000-0000-0000-000000000004';
  customer text:='10000000-0000-0000-0000-000000000005';
  driver text:='10000000-0000-0000-0000-000000000006';
  target text;
  ticket jsonb;
  access_probe jsonb;
  snapshot jsonb;
  pause_msg jsonb;
  resume_msg jsonb;
  token text;
  product_id text;
  approval_id text;
  shift_id text;
  driver_link jsonb:='{"id":"a4000000-0000-0000-0000-000000000001"}';
begin
  perform set_config('request.jwt.claim.sub',boss,true);
  snapshot:=public.bunk('state',north);
  if jsonb_array_length(snapshot->'accessMembers') is distinct from 4
    or not (snapshot->'accessMembers' @> jsonb_build_array(jsonb_build_object(
      'id',manager,'role','MANAGER','active',true,'phoneLast4','1003')))
    or (snapshot->'accessMembers')::text like '%15550101003%' then
    raise exception 'Owner membership projection or verified phone minimization failed';
  end if;
  -- Owners, an unrelated tenant, revoked identities and missing fields are ineligible.
  foreach target in array array[boss,'10000000-0000-0000-0000-000000000010',
    '10000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000008',
    '10000000-0000-0000-0000-000000000009'] loop
    perform pg_temp.expect_denied('set_access',north||jsonb_build_object(
      'id',target,'active',true,'key',gen_random_uuid()),'BUNK_ACCESS_UNAVAILABLE');
  end loop;
  perform pg_temp.expect_denied('set_access',north||jsonb_build_object(
    'id',manager,'active','false','key',gen_random_uuid()),'BUNK_ACCESS_UNAVAILABLE');
  perform pg_temp.expect_denied('set_access',north||jsonb_build_object('id',manager,'active',false),'BUNK_KEY_REQUIRED');
  perform pg_temp.expect_denied('access','{}','BUNK_STATION_REQUIRED');
  foreach target in array array[manager,attendant,customer,driver] loop
    pause_msg:=north||jsonb_build_object('key',gen_random_uuid(),'id',target,'active',false);
    resume_msg:=north||jsonb_build_object('key',gen_random_uuid(),'id',target,'active',true);
    perform set_config('request.jwt.claim.sub',target,true);
    snapshot:=public.bunk('state',north);
    access_probe:=public.bunk('access',north||jsonb_build_object('role','OWNER','userId',boss));
    if snapshot ? 'accessMembers' or access_probe is distinct from
      (north||jsonb_build_object('userId',target,'role',snapshot->>'role')) then
      raise exception 'Wrong role or excess information in access probe';
    end if;
    perform pg_temp.expect_denied('set_access',pause_msg||'{"role":"OWNER"}','BUNK_FORBIDDEN');
    perform public.bunk_notifications('preferences',north||jsonb_build_object('pushToken',repeat('A',48)||target));

    perform set_config('request.jwt.claim.sub',boss,true);
    if target <> manager then
      perform pg_temp.expect_denied('set_access',pause_msg||south,'BUNK_ACCESS_UNAVAILABLE');
    end if;
    ticket:=public.bunk('set_access',pause_msg);
    if ticket is distinct from jsonb_build_object('id',target)
        or public.bunk('set_access',pause_msg) is distinct from ticket then
      raise exception 'Pause retry mismatch';
    end if;
    perform pg_temp.expect_denied('set_access',pause_msg||'{"active":true}','BUNK_KEY_CONFLICT');
    snapshot:=public.bunk('state',north);
    if not (snapshot->'accessMembers' @> jsonb_build_array(jsonb_build_object('id',target,'active',false)))
        or snapshot->'team' @> jsonb_build_array(jsonb_build_object('id',target)) then
      raise exception 'Paused user missing from owner controls or retained on duty';
    end if;

    -- Same JWT subject, without logging out or refreshing a token.
    perform set_config('request.jwt.claim.sub',target,true);
    perform pg_temp.expect_denied('access',north,'BUNK_NO_ACCESS');
    perform pg_temp.expect_denied('state',north,'BUNK_NO_ACCESS');
    perform pg_temp.expect_denied('entry',north||jsonb_build_object(
      'kind','DISPUTE','label','Test','key',gen_random_uuid()),'BUNK_NO_ACCESS');
    if exists (select from public.credit_accounts where home_station_id=(north->>'stationId')::uuid)
      or exists (select from public.customer_drivers where auth_user_id=target::uuid) then
      raise exception 'Direct table access after suspension';
    end if;
    begin
      perform public.bunk_notifications('state',north);
      raise exception 'Notification API available after suspension';
    exception when raise_exception then if sqlerrm <> 'BUNK_NO_ACCESS' then raise; end if; end;
    if target = manager and public.bunk('access',south)->>'role' is distinct from 'MANAGER' then
      raise exception 'Suspension affected another station';
    end if;
    perform set_config('request.jwt.claim.sub',boss,true);
    perform public.bunk('set_access',resume_msg);
    perform public.bunk('set_access',pause_msg); -- replay must not undo the subsequent resume
    perform set_config('request.jwt.claim.sub',target,true);
    if public.bunk('access',north) is distinct from access_probe then raise exception 'Reactivation failed'; end if;
  end loop;

  perform set_config('request.jwt.claim.sub',boss,true);
  product_id:=public.bunk('product',north||jsonb_build_object('key',gen_random_uuid(),'name','Fuel',
    'rate',10000,'stock',1000000,'nozzle','B1'))->>'id';
  perform set_config('request.jwt.claim.sub',attendant,true);
  shift_id:=public.bunk('open_shift',north||jsonb_build_object('key',gen_random_uuid(),
    'nozzle','B1','opening',0,'float',0))->>'id';
  perform set_config('request.jwt.claim.sub',boss,true);
  perform pg_temp.expect_denied('set_access',north||jsonb_build_object(
    'id',attendant,'key',gen_random_uuid(),'active',false),'BUNK_ACCESS_BUSY');
  perform set_config('request.jwt.claim.sub',attendant,true);
  perform public.bunk('close_shift',north||jsonb_build_object('key',gen_random_uuid(),'id',shift_id,'closing',0,'cash',0));

  perform set_config('request.jwt.claim.sub',driver,true);
  token:=public.bunk('issue_qr',north||jsonb_build_object('key',gen_random_uuid()))->>'token';
  perform set_config('request.jwt.claim.sub',manager,true);
  approval_id:=public.bunk('request',north||jsonb_build_object('key',gen_random_uuid(),'token',token,
    'productId',product_id,'vehicle','AP 16 AB 2486','amount',20000))->>'id';
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('decide',north||jsonb_build_object('key',gen_random_uuid(),'id',approval_id,'approve',true));
  perform set_config('request.jwt.claim.sub',manager,true);
  perform public.bunk('start_fill',north||jsonb_build_object('key',gen_random_uuid(),'id',approval_id));
  perform set_config('request.jwt.claim.sub',boss,true);
  foreach target in array array[manager,customer,driver] loop
    perform pg_temp.expect_denied('set_access',north||jsonb_build_object(
      'id',target,'key',gen_random_uuid(),'active',false),'BUNK_ACCESS_BUSY');
  end loop;
  perform public.bunk('cancel_fill',north||jsonb_build_object('key',gen_random_uuid(),
    'id',approval_id,'label','Synthetic test, no fuel dispensed'));
  approval_id:=public.bunk('request',north||jsonb_build_object('key',gen_random_uuid(),'token',token,
    'productId',product_id,'vehicle','AP 16 AB 2486','amount',20000))->>'id';
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('decide',north||jsonb_build_object('key',gen_random_uuid(),'id',approval_id,'approve',true));
  perform set_config('request.jwt.claim.sub',boss,true);
  perform public.bunk('set_access',north||jsonb_build_object('id',driver,'active',false,'key',gen_random_uuid()));
  perform pg_temp.expect_denied('lookup',north||jsonb_build_object('token',token),'BUNK_QR_INVALID');
  perform set_config('request.jwt.claim.sub',customer,true);
  perform public.bunk('toggle_driver',north||driver_link||jsonb_build_object('key',gen_random_uuid(),'active',false));
  perform public.bunk('toggle_driver',north||driver_link||jsonb_build_object('key',gen_random_uuid(),'active',true));
  perform set_config('request.jwt.claim.sub',driver,true);
  perform pg_temp.expect_denied('state',north,'BUNK_NO_ACCESS');
end;
$$;
reset role;
set constraints all immediate;
select is((select count(*) from public.audit_events where action='bunk.set_access'
  and actor_role='OWNER' and action_category='MEMBERSHIP' and before_state->>'active' <> after_state->>'active'),
  9::bigint, 'Four pause/resume pairs and one driver pause across all roles are audited exactly once');
select is((select count(*) from app_private.bunk_commands where action='set_access' and complete),
  9::bigint, 'Rejected or repeated commands never add extra receipts');
select is((select count(*) from app_private.bunk_requests where status='CANCELLED'),
  2::bigint, 'Active fill required review and the later unused reservation was released');
select is((select count(*) from app_private.notification_preferences where push_token is not null),
  0::bigint, 'Suspension clears prior devices even after access returns');
select ok(not has_function_privilege('authenticated','app_private.bunk_set_access(public.stations,jsonb)','execute')
  and not has_function_privilege('authenticated','app_private.bunk_access_members(public.stations)','execute'),
  'Direct calls with fabricated station objects are denied');
select ok(not has_function_privilege('anon','app_private.bunk_access(text,jsonb)','execute')
  and not has_function_privilege('anon','public.bunk(text,jsonb)','execute'),
  'Anonymous callers cannot probe station access');
select * from finish();
rollback;
