-- Read posted receivable legs, not the station dashboard's recent receipts.
-- The transaction business_date is immutable and includes back-posted interest.
create function app_private.bunk_statement(
  p_station uuid, p_account uuid, p_month text, p_offset integer
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  station_zone text;
  current_period text;
  period text;
  month_start date;
  month_end date;
  result jsonb;
begin
  if actor is null then raise exception 'BUNK_AUTH_REQUIRED'; end if;
  select s.time_zone_name into station_zone
  from public.stations s
    join public.credit_accounts a on a.home_station_id=s.id and a.organization_id=s.organization_id
  where s.id=p_station and a.id=p_account and s.is_active
    and (app_private.is_organization_owner(s.organization_id)
      or app_private.is_station_manager(s.id)
      or (a.is_active and app_private.is_customer(a.customer_id)));
  if not found then raise exception 'BUNK_NO_ACCESS'; end if;

  current_period:=to_char(statement_timestamp() at time zone station_zone,'YYYY-MM');
  period:=case when p_month='current' then current_period else p_month end;
  if p_offset is null or p_offset<0 or period is null
     or (period<>'all' and (period !~ '^[1-9][0-9]{3}-(0[1-9]|1[0-2])$' or period>current_period))
  then raise exception 'BUNK_INVALID_STATEMENT'; end if;
  if period<>'all' then
    month_start:=(period||'-01')::date;
    month_end:=(month_start + interval '1 month')::date;
  end if;

  -- Read the entire account (including any other station's postings), after
  -- authorizing its home station. Always count original and reversal separately.
  -- Posted transactions are append-only. Their count changes on a concurrent
  -- correction or late posting; clients discard mixed-version page sets.
  with legs as materialized (
    select t.id,t.business_date,t.occurred_at,t.created_at,t.transaction_type,
      coalesce(sum(case when e.direction='DEBIT' then e.amount_paise else -e.amount_paise end)
        filter(where e.account_code='CUSTOMER_ACCOUNTS_RECEIVABLE'),0) as principal,
      coalesce(sum(case when e.direction='DEBIT' then e.amount_paise else -e.amount_paise end)
        filter(where e.account_code='CUSTOMER_INTEREST_RECEIVABLE'),0) as interest
    from public.ledger_transactions t
    join public.ledger_entries e on e.transaction_id=t.id and e.organization_id=t.organization_id
    where t.credit_account_id=p_account and t.status='POSTED'
      and e.account_code in ('CUSTOMER_ACCOUNTS_RECEIVABLE','CUSTOMER_INTEREST_RECEIVABLE')
    group by t.id
  ), totals as (
    select count(*) as version,
      count(*) filter(where month_start is null or business_date>=month_start and business_date<month_end) as n,
      coalesce(sum(principal) filter(where business_date<month_start),0) as opening_p,
      coalesce(sum(interest) filter(where business_date<month_start),0) as opening_i,
      coalesce(sum(principal) filter(where month_end is null or business_date<month_end),0) as closing_p,
      coalesce(sum(interest) filter(where month_end is null or business_date<month_end),0) as closing_i
    from legs
  ), page as (
    select * from legs
    where month_start is null or business_date>=month_start and business_date<month_end
    order by business_date,occurred_at,created_at,id limit 500 offset p_offset
  ), items as (
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id',p.id,'date',p.business_date,
      'kind',case when p.transaction_type::text='PRINCIPAL_INCREASE' and l.transaction_id is not null
        then 'OPENING_PRINCIPAL' else p.transaction_type::text end,
      'p',p.principal,'i',p.interest,'vehicle',b.vehicle,'receipt',coalesce(b.id,r.id),
      'method',coalesce(b.method,r.method),'reason',a.reason,'original',v.original_transaction_id
    )) order by p.business_date,p.occurred_at,p.created_at,p.id) as lines
    from page p
    left join app_private.bunk_bills b on b.transaction_id=p.id
    left join app_private.bunk_entries r on r.transaction_id=p.id
    left join app_private.bunk_adjustments a on a.transaction_id=p.id
    left join app_private.bunk_opening_lots l on l.transaction_id=p.id
    left join public.financial_reversals v on v.reversal_transaction_id=p.id
  )
  select jsonb_build_object(
    'stationId',p_station,'userId',actor,'accountId',p_account,'month',period,'currentMonth',current_period,
    'version',version,'count',n,'openingP',opening_p,'openingI',opening_i,
    'closingP',closing_p,'closingI',closing_i,'rows',coalesce(lines,'[]'::jsonb)
  ) into result from totals cross join items;
  return result;
end;
$$;
revoke all on function app_private.bunk_statement(uuid,uuid,text,integer) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_statement(uuid,uuid,text,integer) to authenticated;

create function public.bunk_statement(
  p_station uuid, p_account uuid, p_month text default 'current', p_offset integer default 0
) returns jsonb language sql stable security invoker set search_path='' as $$
  select app_private.bunk_statement(p_station,p_account,p_month,p_offset);
$$;
revoke all on function public.bunk_statement(uuid,uuid,text,integer) from public,anon,authenticated,service_role;
grant execute on function public.bunk_statement(uuid,uuid,text,integer) to authenticated;
