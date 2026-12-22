-- Paper entries are evidence behind opening balances, never additional debits.
-- Managers can see posted balances, but the old register is owner/customer only.
create function app_private.bunk_paper_archive(p_station uuid,p_account uuid,p_offset integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  actor uuid:=auth.uid();
  report jsonb;
begin
  if actor is null then raise exception 'BUNK_AUTH_REQUIRED'; end if;
  if not exists (
    select 1 from public.credit_accounts a
    join public.stations s on a.home_station_id=s.id and a.organization_id=s.organization_id
    where a.id=p_account and s.id=p_station and s.is_active
      and (app_private.is_organization_owner(s.organization_id)
        or (a.is_active and app_private.is_customer(a.customer_id)))
  ) then raise exception 'BUNK_NO_ACCESS'; end if;
  if p_offset is null or p_offset<0 then raise exception 'BUNK_INVALID_STATEMENT'; end if;

  with archive as materialized (
    select l.seq,l.business_date,l.kind,l.principal_delta,l.interest_delta,l.reference
    from app_private.bunk_paper_lines l
    where l.station_id=p_station and l.account_id=p_account
  ), page as (
    select * from archive order by seq limit 500 offset p_offset
  )
  select jsonb_build_object(
    'userId',actor,'stationId',p_station,'accountId',p_account,'month','paper',
    'version',count(*),'count',count(*),'openingP',0,'openingI',0,
    'closingP',coalesce(sum(principal_delta),0),'closingI',coalesce(sum(interest_delta),0),
    'rows',coalesce((select jsonb_agg(jsonb_build_object(
      'id',p.seq::text,'date',p.business_date,'kind',p.kind,
      'p',p.principal_delta,'i',p.interest_delta,'reason',p.reference
    ) order by p.seq) from page p),'[]'::jsonb)
  ) into report from archive;
  return report;
end;
$$;
revoke all on function app_private.bunk_paper_archive(uuid,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_paper_archive(uuid,uuid,integer) to authenticated;

create function public.bunk_paper_archive(p_station uuid,p_account uuid,p_offset integer default 0)
returns jsonb language sql stable security invoker set search_path='' as $$
  select app_private.bunk_paper_archive(p_station,p_account,p_offset);
$$;
revoke all on function public.bunk_paper_archive(uuid,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.bunk_paper_archive(uuid,uuid,integer) to authenticated;
