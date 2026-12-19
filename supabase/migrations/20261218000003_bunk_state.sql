-- Projections stay private. Never rely on interface filtering to hide other accounts.
do $$
declare t text;
begin
  foreach t in array array['bunk_products','bunk_shifts','bunk_requests','bunk_receipts','bunk_commands'] loop
    execute format('alter table app_private.%I add column updated_at timestamptz not null default now()',t);
    execute format('create trigger book_timestamp before update on app_private.%I
        for each row execute function app_private.set_updated_at()',t);
  end loop;
end;
$$;

create function app_private.bunk_reserved(account uuid, excluding uuid default null)
returns bigint language sql stable set search_path='' as $$
  select coalesce(sum(amount_paise),0)::bigint from app_private.bunk_requests
  where credit_account_id=account and id is distinct from excluding
    and (status='DISPENSING' or (status='APPROVED' and expires_at>clock_timestamp()));
$$;

-- Existing governed reversals may not consume funds already promised at the pump.
create function app_private.bunk_protect_reservations() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists (select 1 from app_private.bunk_products p where p.station_id=new.station_id)
    and (select available_credit_paise from app_private.calculate_credit_account_balance(new.credit_account_id))
      < app_private.bunk_reserved(new.credit_account_id) then
    raise exception 'BUNK_CREDIT_RESERVED';
  end if;
  return new;
end;
$$;
create trigger preserve_reservations after insert on public.financial_reversals
  for each row execute function app_private.bunk_protect_reservations();

create function app_private.bunk_state(
  st public.stations, ar public.app_role, my_account uuid, my_driver uuid,
  ceiling_paise bigint, before_time timestamptz
) returns jsonb language plpgsql stable set search_path='' as $$
declare
  actor uuid:=auth.uid();
  admin boolean:=ar in ('OWNER','MANAGER');
  staff boolean:=admin or ar='ATTENDANT';
  data jsonb;
begin
  data:=jsonb_build_object(
    'role',ar,'name',(select display_name from public.profiles where user_id=actor),
    'station',st.display_name,'stationId',st.id,'userId',actor,'timeZone',st.time_zone_name,
    'managerLimit',case when admin then ceiling_paise end,
    'stations',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'name',s.display_name)
        order by s.display_name) from public.stations s where s.organization_id=st.organization_id
        and s.is_active and (s.id=st.id or ar='OWNER' or app_private.is_station_manager(s.id)
          or app_private.is_station_attendant(s.id))),'[]'),
    'products',coalesce((select jsonb_agg(jsonb_build_object('id',p.fuel_product_id,'name',f.display_name,
        'rate',p.rate_paise,'stock',case when staff then p.stock_ml end,
        'capacity',case when staff then p.capacity_ml end,'nozzle',p.nozzle) order by p.nozzle)
      from app_private.bunk_products p join public.fuel_products f on f.id=p.fuel_product_id
      where p.station_id=st.id and f.is_active),'[]'),
    'customers',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,
        'name',coalesce(c.display_name,c.first_name||' '||c.last_name),'phone',c.phone,
        'limit',b.credit_limit_paise,'principal',b.outstanding_principal_paise,
        'interest',b.outstanding_interest_paise,'available',b.available_credit_paise-app_private.bunk_reserved(a.id),
        'dueDays',cs.due_days,'graceDays',cs.grace_days,'rateBps',cs.default_annual_interest_rate*10000)
        order by c.first_name,c.id)
      from public.credit_accounts a join public.customers c on c.id=a.customer_id
      join public.customer_account_settings cs on cs.customer_id=c.id
      cross join lateral app_private.calculate_credit_account_obligations(a.id) b
      where a.home_station_id=st.id and (admin or (ar='CUSTOMER' and a.id=my_account))),'[]'),
    'drivers',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'name',concat_ws(' ',d.first_name,d.last_name),
        'customerId',a.id,'active',d.status='ACTIVE') order by d.first_name,d.id)
      from public.customer_drivers d join public.credit_accounts a on a.customer_id=d.customer_id
      where a.home_station_id=st.id and (admin or (ar='CUSTOMER' and a.id=my_account) or d.id=my_driver)),'[]')
  );
  -- Aggregate before applying the activity feed limit. Keep zero-sales dates in the series.
  if admin then
    select data||jsonb_build_object('team',coalesce(jsonb_agg(staff_member order by staff_member.name),'[]'))
    into data from (
      select distinct a.user_id as id,p.display_name as name,a.role
      from public.role_assignments a
      join public.profiles p on p.user_id=a.user_id
      join public.organization_memberships m on m.organization_id=st.organization_id
        and m.user_id=a.user_id and m.status='ACTIVE'
      join public.station_memberships sm on sm.station_id=st.id and sm.user_id=a.user_id and sm.status='ACTIVE'
      where a.organization_id=st.organization_id and a.station_id=st.id
        and a.role in ('MANAGER','ATTENDANT')
    ) staff_member;
    with days as (
      select (statement_timestamp() at time zone st.time_zone_name)::date - n as day
      from generate_series(0,13) n
    ), sales as (
      select (b.created_at at time zone st.time_zone_name)::date as day,
        sum(b.amount_paise) sales,sum(b.volume_ml) volume,count(*) bills
      from app_private.bunk_bills b
      where b.station_id=st.id and b.created_at>=((select min(day) from days)::timestamp at time zone st.time_zone_name)
        and not exists(select from public.financial_reversals rv where rv.original_transaction_id=b.transaction_id)
      group by 1
    ), payments as (
      select e.business_date as day,sum(e.amount_paise) collections,count(*) repayments
      from app_private.bunk_entries e where e.station_id=st.id and e.kind='REPAYMENT'
        and e.business_date>=(select min(day) from days)
        and not exists(select from public.financial_reversals rv where rv.original_transaction_id=e.transaction_id)
      group by 1
    )
    select data||jsonb_build_object('daily',jsonb_agg(jsonb_build_object('day',day,
      'sales',coalesce(sales.sales,0),'bills',coalesce(bills,0),'volume',coalesce(volume,0),
      'collections',coalesce(collections,0),'repayments',coalesce(repayments,0)) order by day))
    into data from days left join sales using(day) left join payments using(day);
    select data||jsonb_build_object('suppliers',coalesce(jsonb_agg(s order by s.name),'[]'))
    into data from (select min(label) as name,
      sum(case when kind='PURCHASE' then amount_paise else -amount_paise end) as due
      from app_private.bunk_entries where station_id=st.id and kind in ('PURCHASE','SUPPLIER_PAYMENT')
      group by lower(label)) s;
  end if;
  select data||jsonb_build_object('requests',coalesce(jsonb_agg(r.row_data order by r.at_time desc),'[]')) into data
  from (
    select q.created_at at_time,jsonb_build_object('id',q.id,'customerId',a.id,
      'customer',coalesce(c.display_name,c.first_name||' '||c.last_name),
      'driver',d.first_name||' '||d.last_name,'vehicle',q.vehicle,'productId',q.fuel_product_id,
      'amount',q.amount_paise,'rate',q.rate_paise,'status',case
        when q.status in ('PENDING','APPROVED') and q.expires_at<=clock_timestamp() then 'EXPIRED'
        else q.status end,
      'expires',q.expires_at,'at',q.created_at,'mine',q.created_by=actor) row_data
    from app_private.bunk_requests q join public.credit_accounts a on a.id=q.credit_account_id
      join public.customers c on c.id=a.customer_id left join public.customer_drivers d on d.id=q.driver_id
    where q.station_id=st.id and q.created_at<before_time and (admin or (staff and q.created_by=actor)
      or (ar='CUSTOMER' and a.id=my_account) or q.driver_id=my_driver)
    order by (q.status='DISPENSING' or (q.status in ('PENDING','APPROVED') and q.expires_at>clock_timestamp())) desc,
      q.created_at desc,q.id limit 300
  ) r;

  select data||jsonb_build_object('bills',coalesce(jsonb_agg(b.row_data order by b.at_time desc),'[]')) into data
  from (
    select b.created_at at_time,jsonb_build_object('id',b.id,'at',b.created_at,
      'productId',b.fuel_product_id,'rate',b.rate_paise,'nozzle',b.nozzle,'shiftId',b.shift_id,
      'customerId',a.id,'customer',coalesce(c.display_name,c.first_name||' '||c.last_name),
      'requestId',b.request_id,'approvedAmount',q.amount_paise,
      'driverId',b.driver_id,'vehicle',b.vehicle,'amount',b.amount_paise,
      'volume',b.volume_ml,'method',b.method,'reference',case when staff then b.reference end,
      'staff',p.display_name,'transactionId',b.transaction_id,'reversed',rv.id is not null) row_data
    from app_private.bunk_bills b left join app_private.bunk_requests q on q.id=b.request_id
      left join public.credit_accounts a on a.id=b.credit_account_id
      left join public.customers c on c.id=a.customer_id left join public.profiles p on p.user_id=b.created_by
      left join public.financial_reversals rv on rv.original_transaction_id=b.transaction_id
    where b.station_id=st.id and b.created_at<before_time and (admin or (staff and b.created_by=actor)
      or (ar='CUSTOMER' and a.id=my_account) or b.driver_id=my_driver)
    order by b.created_at desc,b.id limit 300
  ) b;

  select data||jsonb_build_object('entries',coalesce(jsonb_agg(e.row_data order by e.at_time desc),'[]')) into data
  from (
    select e.created_at at_time,jsonb_build_object('id',e.id,'at',e.created_at,
      'kind',e.kind,'label',e.label,'amount',e.amount_paise,'customerId',e.credit_account_id,'mine',e.created_by=actor,
      'method',e.method,'staff',p.display_name,'shiftId',e.shift_id,'productId',e.fuel_product_id,
      'volume',e.volume_ml,'transactionId',e.transaction_id,'reversed',rv.id is not null,
      'reference',case when staff then e.reference end,'principal',alloc.principal,'interest',alloc.interest) row_data
    from app_private.bunk_entries e left join public.profiles p on p.user_id=e.created_by
      left join public.financial_reversals rv on rv.original_transaction_id=e.transaction_id
      left join lateral (select sum(x.amount_paise) filter(where x.component='PRINCIPAL') principal,
        sum(x.amount_paise) filter(where x.component='INTEREST') interest
        from public.customer_repayments r join public.repayment_allocations x on x.repayment_id=r.id
        where r.transaction_id=e.transaction_id) alloc on true
    where e.station_id=st.id and e.created_at<before_time and (admin or e.created_by=actor
      or (ar='CUSTOMER' and e.credit_account_id=my_account))
    order by e.created_at desc,e.id limit 300
  ) e;

  select data||jsonb_build_object('shifts',coalesce(jsonb_agg(s.row_data order by s.at_time desc),'[]')) into data
  from (
    select sh.created_at at_time,jsonb_build_object('id',sh.id,'staff',p.display_name,'nozzle',sh.nozzle,
      'opening',sh.opening_ml,'float',sh.float_paise,'status',sh.status,'mine',sh.created_by=actor,
      'closing',sh.closing_ml,'cash',sh.cash_paise,'at',sh.created_at,
      'expectedCash',sh.expected_cash_paise,'expectedMeter',sh.expected_meter_ml) row_data
    from app_private.bunk_shifts sh left join public.profiles p on p.user_id=sh.created_by
    where sh.station_id=st.id and sh.created_at<before_time and staff and (admin or sh.created_by=actor)
    order by sh.created_at desc,sh.id limit 300
  ) s;
  return data;
end;
$$;
revoke all on function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz),
  app_private.bunk_reserved(uuid,uuid),app_private.bunk_protect_reservations() from public,anon,authenticated,service_role;
