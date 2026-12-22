-- Optional. Create the private bucket through the Storage API first.
-- Only committed handovers can have original scans. Existing proof policies
-- continue to apply to station-proof exclusively.
begin;
do $$
begin
  if not exists (
    select from storage.buckets where id='station-register' and public=false
      and file_size_limit=10485760
      and allowed_mime_types @> array['image/jpeg','application/pdf','image/png']::text[]
      and allowed_mime_types <@ array['image/jpeg','application/pdf','image/png']::text[]
  ) then raise exception 'Expected private station-register bucket limited to 10 MiB JPEG, PDF and PNG'; end if;
end;
$$;

create function app_private.bunk_can_access_register_scan(object_name text)
returns boolean language sql stable security definer set search_path='' as $$
  select auth.uid() is not null
    and object_name ~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}/[a-f0-9]{64}[.](jpg|png|pdf)$'
    and exists (
      select from app_private.bunk_paper_register r
      join public.stations s on s.id=r.station_id and s.is_active
      join public.organizations o on o.id=s.organization_id and o.is_active
      where r.station_id::text=left(object_name,36) and app_private.is_organization_owner(s.organization_id)
    );
$$;
revoke all on function app_private.bunk_can_access_register_scan(text) from public,anon,service_role;
grant execute on function app_private.bunk_can_access_register_scan(text) to authenticated;

create policy bunk_register_scan_view on storage.objects for select to authenticated
  using (bucket_id='station-register' and app_private.bunk_can_access_register_scan(name));
create policy bunk_register_scan_create on storage.objects for insert to authenticated
  with check (bucket_id='station-register' and app_private.bunk_can_access_register_scan(name));
-- No update or delete permissions. Other Storage policies must be bucket scoped.
commit;
