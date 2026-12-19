-- Run after storage/station-proof.sql on the local seeded station, inside psql.
begin;
set local role authenticated;
do $$
declare
  st text:='a1000000-0000-0000-0000-000000000001';
  photo text;
  eid text;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  eid:=public.bunk('entry',jsonb_build_object('stationId',st,'key',gen_random_uuid(),
    'kind','EXPENSE','label','Demo only','amount',10000,'method','CASH'))->>'id';
  photo:=st||'/'||eid||'.jpg';
  if not app_private.bunk_can_access_proof(photo)
    or app_private.bunk_can_access_proof(photo||'.pdf')
    or app_private.bunk_can_access_proof(gen_random_uuid()::text||'/'||eid||'.jpg')
    then raise exception 'Owner proof scope mismatch'; end if;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
  if not app_private.bunk_can_access_proof(photo) then raise exception 'Manager attachment missing'; end if;
  for i in 4..6 loop
    perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-00000000000'||i,true);
    if app_private.bunk_can_access_proof(photo) then raise exception 'Private attachment accessible'; end if;
  end loop;
  raise notice 'Proof path and role checks passed';
end;
$$;
rollback;
