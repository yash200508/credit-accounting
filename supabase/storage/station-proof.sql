-- Optional Supabase Storage setup. Run once on a prepared development station.
-- Create the private bucket with the Storage API or the local config first.
begin;
do $$
begin
  if not exists (select 1 from storage.buckets where id='station-proof' and public=false
    and file_size_limit<=400000 and allowed_mime_types=array['image/jpeg']::text[])
    then raise exception 'A private station-proof bucket limited to JPEG and 400000 bytes is required'; end if;
end;
$$;

create function app_private.bunk_can_access_proof(object_name text)
returns boolean language sql security definer stable set search_path='' as $$
  select auth.uid() is not null and exists (
    select 1 from app_private.bunk_entries e join public.stations st on st.id=e.station_id
    where e.id=case when object_name ~ '^[a-f0-9-]{36}/[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}[.]jpg$'
        then substring(object_name from 38 for 36)::uuid end
      and e.kind in ('EXPENSE','PURCHASE') and st.is_active
      and object_name=e.station_id::text||'/'||e.id::text||'.jpg'
      and (app_private.is_organization_owner(st.organization_id) or app_private.is_station_manager(st.id))
  );
$$;
revoke all on function app_private.bunk_can_access_proof(text) from public,anon,service_role;
grant execute on function app_private.bunk_can_access_proof(text) to authenticated;
create policy bunk_proof_view on storage.objects for select to authenticated
  using (bucket_id='station-proof' and app_private.bunk_can_access_proof(name));
create policy bunk_proof_create on storage.objects for insert to authenticated
  with check (bucket_id='station-proof' and app_private.bunk_can_access_proof(name));
-- No overwrite or delete policy. Deploy only alongside policies scoped to other buckets.
commit;
