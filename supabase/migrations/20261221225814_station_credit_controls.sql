-- Include opening principal even when the account has no fuel sales yet.
create or replace function app_private.post_interest_for_account_date(
  target_run_id uuid,
  target_credit_account_id uuid,
  target_business_date date
)
returns table (
  interest_accrual_id uuid,
  was_created boolean,
  posted_interest_paise bigint,
  ledger_transaction_id uuid,
  raw_interest_paise numeric(38, 18),
  closing_fractional_carry_paise numeric(38, 18)
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_run public.interest_accrual_runs%rowtype;
  target_account public.credit_accounts%rowtype;
  active_policy record;
  existing_accrual public.interest_accruals%rowtype;
  first_fuel_business_date date;
  previous_accrual record;
  expected_business_date date;
  calculated_eligible_principal_paise numeric := 0;
  calculated_raw_interest_paise numeric := 0;
  calculated_component_count integer := 0;
  calculated_daily_component_count integer := 0;
  calculated_retroactive_component_count integer := 0;
  calculated_opening_carry_paise numeric(38, 18) := 0;
  previous_cumulative_raw_paise numeric := 0;
  previous_cumulative_posted_paise numeric := 0;
  calculated_posted_interest_paise_numeric numeric;
  calculated_posted_interest_paise bigint;
  calculated_closing_carry_paise numeric(38, 18);
  calculated_cumulative_raw_paise numeric := 0;
  calculated_cumulative_posted_paise_numeric numeric := 0;
  calculated_cumulative_posted_paise bigint;
  new_interest_accrual_id uuid := gen_random_uuid();
  new_ledger_transaction_id uuid;
  posting_timestamp timestamptz := statement_timestamp();
begin
  if target_business_date is null then
    raise exception 'IAC_INVALID_DATE'
      using errcode = '22023';
  end if;

  select run.*
  into target_run
  from public.interest_accrual_runs as run
  where run.id = target_run_id
    and run.status = 'STARTED';

  if not found then
    raise exception 'IAC_RUN_NOT_FOUND_OR_FINAL'
      using errcode = 'P0001';
  end if;

  if target_business_date > target_run.latest_completed_business_date then
    raise exception 'IAC_BUSINESS_DATE_NOT_COMPLETED'
      using errcode = 'P0001';
  end if;

  select account.*
  into target_account
  from public.credit_accounts as account
  where account.id = target_credit_account_id
    and account.organization_id = target_run.organization_id
    and account.home_station_id = target_run.station_id
  for update;

  if not found then
    raise exception 'IAC_ACCOUNT_NOT_FOUND_OR_STATION_MISMATCH'
      using errcode = 'P0001';
  end if;

  select accrual.*
  into existing_accrual
  from public.interest_accruals as accrual
  where accrual.credit_account_id = target_credit_account_id
    and accrual.business_date = target_business_date
    and accrual.calculation_version = 1;

  if found then
    return query
    select
      existing_accrual.id,
      false,
      existing_accrual.posted_interest_paise,
      existing_accrual.ledger_transaction_id,
      existing_accrual.raw_interest_paise,
      existing_accrual.closing_fractional_carry_paise;
    return;
  end if;

  select min(transaction.business_date)
  into first_fuel_business_date
  from public.ledger_transactions as transaction
  where transaction.credit_account_id = target_credit_account_id
    and transaction.organization_id = target_run.organization_id
    and transaction.transaction_type in ('FUEL_CREDIT','PRINCIPAL_INCREASE')
    and transaction.status = 'POSTED';

  if first_fuel_business_date is null then
    raise exception 'IAC_NO_PRINCIPAL_HISTORY'
      using errcode = 'P0001';
  end if;

  select
    accrual.business_date,
    accrual.closing_fractional_carry_paise,
    accrual.cumulative_raw_interest_paise,
    accrual.cumulative_posted_interest_paise
  into previous_accrual
  from public.interest_accruals as accrual
  where accrual.credit_account_id = target_credit_account_id
    and accrual.calculation_version = 1
    and accrual.business_date < target_business_date
  order by accrual.business_date desc
  limit 1;

  if found then
    expected_business_date := previous_accrual.business_date + 1;
    calculated_opening_carry_paise :=
      previous_accrual.closing_fractional_carry_paise;
    previous_cumulative_raw_paise :=
      previous_accrual.cumulative_raw_interest_paise;
    previous_cumulative_posted_paise :=
      previous_accrual.cumulative_posted_interest_paise;
  else
    expected_business_date := first_fuel_business_date;
  end if;

  if target_business_date <> expected_business_date then
    raise exception 'IAC_DATE_SEQUENCE'
      using
        errcode = 'P0001',
        detail = format(
          'Expected %s before %s.',
          expected_business_date,
          target_business_date
        );
  end if;

  select *
  into active_policy
  from app_private.resolve_effective_interest_policy(
    target_run.organization_id,
    target_account.customer_id,
    target_business_date
  );

  select
    coalesce(
      sum(component.source_remaining_principal_paise::numeric)
        filter (where component.component_kind = 'DAILY'),
      0
    ),
    coalesce(sum(component.raw_interest_paise), 0),
    count(*)::integer,
    count(*) filter (
      where component.component_kind = 'DAILY'
    )::integer,
    count(*) filter (
      where component.component_kind = 'RETROACTIVE_CATCH_UP'
    )::integer
  into
    calculated_eligible_principal_paise,
    calculated_raw_interest_paise,
    calculated_component_count,
    calculated_daily_component_count,
    calculated_retroactive_component_count
  from app_private.calculate_interest_components(
    target_credit_account_id,
    target_business_date
  ) as component;

  if calculated_eligible_principal_paise
       not between 0::numeric and 9223372036854775807::numeric
  then
    raise exception 'IAC_ELIGIBLE_PRINCIPAL_OVERFLOW'
      using errcode = '22003';
  end if;

  if calculated_raw_interest_paise < 0
     or calculated_raw_interest_paise >
       99999999999999999999.999999999999999999::numeric
  then
    raise exception 'IAC_RAW_INTEREST_OVERFLOW'
      using errcode = '22003';
  end if;

  calculated_cumulative_raw_paise :=
    previous_cumulative_raw_paise
      + calculated_raw_interest_paise;

  if calculated_cumulative_raw_paise < 0
     or calculated_cumulative_raw_paise >
       99999999999999999999.999999999999999999::numeric
  then
    raise exception 'IAC_CUMULATIVE_RAW_INTEREST_OVERFLOW'
      using errcode = '22003';
  end if;

  calculated_cumulative_posted_paise_numeric :=
    round(calculated_cumulative_raw_paise, 0);
  calculated_posted_interest_paise_numeric :=
    calculated_cumulative_posted_paise_numeric
      - previous_cumulative_posted_paise;

  if calculated_posted_interest_paise_numeric
       not between 0::numeric and 9223372036854775807::numeric
  then
    raise exception 'IAC_POSTED_INTEREST_OVERFLOW'
      using errcode = '22003';
  end if;

  calculated_posted_interest_paise :=
    calculated_posted_interest_paise_numeric::bigint;
  calculated_closing_carry_paise :=
    calculated_cumulative_raw_paise
      - calculated_cumulative_posted_paise_numeric;

  if calculated_cumulative_posted_paise_numeric
       not between 0::numeric and 9223372036854775807::numeric
  then
    raise exception 'IAC_CUMULATIVE_INTEREST_OVERFLOW'
      using errcode = '22003';
  end if;

  calculated_cumulative_posted_paise :=
    calculated_cumulative_posted_paise_numeric::bigint;

  if calculated_posted_interest_paise > 0 then
    new_ledger_transaction_id := gen_random_uuid();

    insert into public.ledger_transactions (
      id,
      organization_id,
      station_id,
      credit_account_id,
      customer_id,
      transaction_type,
      status,
      amount_paise,
      currency_code,
      occurred_at,
      business_date,
      created_by,
      created_at
    )
    values (
      new_ledger_transaction_id,
      target_run.organization_id,
      target_run.station_id,
      target_credit_account_id,
      target_account.customer_id,
      'INTEREST_CHARGE',
      'POSTED',
      calculated_posted_interest_paise,
      'INR',
      posting_timestamp,
      target_business_date,
      null,
      posting_timestamp
    );

    insert into public.ledger_entries (
      organization_id,
      transaction_id,
      account_code,
      direction,
      amount_paise,
      currency_code,
      created_at
    )
    values
      (
        target_run.organization_id,
        new_ledger_transaction_id,
        'CUSTOMER_INTEREST_RECEIVABLE',
        'DEBIT',
        calculated_posted_interest_paise,
        'INR',
        posting_timestamp
      ),
      (
        target_run.organization_id,
        new_ledger_transaction_id,
        'INTEREST_INCOME',
        'CREDIT',
        calculated_posted_interest_paise,
        'INR',
        posting_timestamp
      );
  end if;

  insert into public.interest_accruals (
    id,
    run_id,
    organization_id,
    station_id,
    credit_account_id,
    customer_id,
    business_date,
    active_policy_id,
    annual_rate,
    grace_days,
    grace_policy,
    interest_enabled,
    day_count_basis,
    eligible_principal_paise,
    raw_interest_paise,
    opening_fractional_carry_paise,
    posted_interest_paise,
    closing_fractional_carry_paise,
    cumulative_raw_interest_paise,
    cumulative_posted_interest_paise,
    component_count,
    daily_component_count,
    retroactive_component_count,
    ledger_transaction_id,
    calculation_version,
    currency_code,
    created_at
  )
  values (
    new_interest_accrual_id,
    target_run_id,
    target_run.organization_id,
    target_run.station_id,
    target_credit_account_id,
    target_account.customer_id,
    target_business_date,
    active_policy.policy_id,
    active_policy.annual_rate,
    active_policy.grace_days,
    active_policy.grace_policy,
    active_policy.interest_enabled,
    active_policy.day_count_basis,
    calculated_eligible_principal_paise::bigint,
    calculated_raw_interest_paise,
    calculated_opening_carry_paise,
    calculated_posted_interest_paise,
    calculated_closing_carry_paise,
    calculated_cumulative_raw_paise,
    calculated_cumulative_posted_paise,
    calculated_component_count,
    calculated_daily_component_count,
    calculated_retroactive_component_count,
    new_ledger_transaction_id,
    1,
    'INR',
    posting_timestamp
  );

  insert into public.interest_accrual_components (
    interest_accrual_id,
    organization_id,
    station_id,
    credit_account_id,
    customer_id,
    source_transaction_id,
    source_business_date,
    eligibility_business_date,
    interest_business_date,
    accrual_business_date,
    component_kind,
    source_remaining_principal_paise,
    raw_interest_paise,
    source_policy_id,
    rate_policy_id,
    annual_rate,
    grace_days,
    grace_policy,
    interest_enabled,
    day_count_basis,
    calculation_version,
    created_at
  )
  select
    new_interest_accrual_id,
    component.organization_id,
    component.station_id,
    target_credit_account_id,
    component.customer_id,
    component.source_transaction_id,
    component.source_business_date,
    component.eligibility_business_date,
    component.interest_business_date,
    component.accrual_business_date,
    component.component_kind,
    component.source_remaining_principal_paise,
    component.raw_interest_paise,
    component.source_policy_id,
    component.rate_policy_id,
    component.annual_rate,
    component.grace_days,
    component.grace_policy,
    component.interest_enabled,
    component.day_count_basis,
    1,
    posting_timestamp
  from app_private.calculate_interest_components(
    target_credit_account_id,
    target_business_date
  ) as component;

  if calculated_posted_interest_paise > 0 then
    insert into public.audit_events (
      actor_user_id,
      actor_role,
      organization_id,
      station_id,
      action_category,
      action,
      entity_type,
      entity_id,
      reason,
      before_state,
      after_state,
      request_id,
      source_application,
      occurred_at
    )
    values (
      null,
      null,
      target_run.organization_id,
      target_run.station_id,
      'FINANCIAL',
      'interest.accrued',
      'interest_accrual',
      new_interest_accrual_id,
      'Trusted daily simple-interest accrual',
      null,
      jsonb_build_object(
        'business_date', target_business_date,
        'credit_account_id', target_credit_account_id,
        'customer_id', target_account.customer_id,
        'eligible_principal_paise',
          calculated_eligible_principal_paise::bigint,
        'annual_rate', active_policy.annual_rate::text,
        'grace_days', active_policy.grace_days,
        'grace_policy', active_policy.grace_policy,
        'interest_enabled', active_policy.interest_enabled,
        'raw_interest_paise',
          calculated_raw_interest_paise::text,
        'posted_interest_paise',
          calculated_posted_interest_paise,
        'ledger_transaction_id',
          new_ledger_transaction_id,
        'interest_accrual_run_id', target_run_id,
        'trigger_source', target_run.trigger_source,
        'correlation_request_id', target_run.request_id,
        'calculation_version', 1
      ),
      target_run.request_id,
      'postgres-interest-accrual',
      posting_timestamp
    );
  end if;

  return query
  select
    new_interest_accrual_id,
    true,
    calculated_posted_interest_paise,
    new_ledger_transaction_id,
    calculated_raw_interest_paise,
    calculated_closing_carry_paise;
end;
$$;

create or replace function app_private.run_interest_accrual_for_station(
  target_station_id uuid,
  target_requested_at timestamptz,
  target_trigger_source public.interest_accrual_trigger_source,
  target_request_id uuid,
  target_max_catch_up_days integer
)
returns table (
  interest_accrual_run_id uuid,
  run_status public.interest_accrual_run_status,
  result_code text,
  accounts_examined integer,
  account_days_processed integer,
  accrual_rows_created integer,
  components_created integer,
  interest_posted_paise bigint,
  more_dates_pending boolean
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_station public.stations%rowtype;
  existing_run public.interest_accrual_runs%rowtype;
  new_run_id uuid := gen_random_uuid();
  calculated_station_local_date date;
  calculated_latest_completed_date date;
  account_row record;
  posting_result record;
  next_business_date date;
  first_fuel_business_date date;
  last_accrual_business_date date;
  processed_for_account integer;
  calculated_accounts_examined integer := 0;
  calculated_account_days_processed integer := 0;
  calculated_accrual_rows_created integer := 0;
  calculated_components_created integer := 0;
  calculated_interest_posted_paise numeric := 0;
  calculated_more_dates_pending boolean := false;
  calculated_first_business_date date;
  calculated_last_business_date date;
  final_status public.interest_accrual_run_status;
  final_result_code text;
  failure_sqlstate text;
begin
  if target_requested_at is null
     or target_request_id is null
     or target_trigger_source is null
  then
    raise exception 'IAC_INVALID_DATE'
      using errcode = '22023';
  end if;

  if target_max_catch_up_days not between 1 and 3660 then
    raise exception 'IAC_CATCH_UP_LIMIT_INVALID'
      using errcode = '22023';
  end if;

  select station.*
  into target_station
  from public.stations as station
  where station.id = target_station_id;

  if not found then
    raise exception 'IAC_STATION_NOT_FOUND'
      using errcode = 'P0001';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(target_station_id::text, 24072026)
  );

  select run.*
  into existing_run
  from public.interest_accrual_runs as run
  where run.organization_id = target_station.organization_id
    and run.station_id = target_station_id
    and run.request_id = target_request_id;

  if found then
    return query
    select
      existing_run.id,
      existing_run.status,
      existing_run.result_code,
      existing_run.accounts_examined,
      existing_run.account_days_processed,
      existing_run.accrual_rows_created,
      existing_run.components_created,
      existing_run.interest_posted_paise,
      existing_run.more_dates_pending;
    return;
  end if;

  calculated_station_local_date :=
    (target_requested_at at time zone target_station.time_zone_name)::date;
  calculated_latest_completed_date :=
    calculated_station_local_date - 1;

  insert into public.interest_accrual_runs (
    id,
    organization_id,
    station_id,
    trigger_source,
    request_id,
    requested_at,
    station_time_zone_name,
    station_local_date,
    latest_completed_business_date,
    max_catch_up_days,
    status
  )
  values (
    new_run_id,
    target_station.organization_id,
    target_station_id,
    target_trigger_source,
    target_request_id,
    target_requested_at,
    target_station.time_zone_name,
    calculated_station_local_date,
    calculated_latest_completed_date,
    target_max_catch_up_days,
    'STARTED'
  );

  begin
    for account_row in
      select account.id
      from public.credit_accounts as account
      where account.organization_id = target_station.organization_id
        and account.home_station_id = target_station_id
        and exists (
          select 1
          from public.ledger_transactions as transaction
          where transaction.credit_account_id = account.id
            and transaction.organization_id = account.organization_id
            and transaction.transaction_type in ('FUEL_CREDIT','PRINCIPAL_INCREASE')
            and transaction.status = 'POSTED'
            and transaction.business_date
              <= calculated_latest_completed_date
        )
      order by account.id
    loop
      calculated_accounts_examined :=
        calculated_accounts_examined + 1;

      select min(transaction.business_date)
      into first_fuel_business_date
      from public.ledger_transactions as transaction
      where transaction.credit_account_id = account_row.id
        and transaction.organization_id =
          target_station.organization_id
        and transaction.transaction_type in ('FUEL_CREDIT','PRINCIPAL_INCREASE')
        and transaction.status = 'POSTED';

      select max(accrual.business_date)
      into last_accrual_business_date
      from public.interest_accruals as accrual
      where accrual.credit_account_id = account_row.id
        and accrual.calculation_version = 1;

      next_business_date := coalesce(
        last_accrual_business_date + 1,
        first_fuel_business_date
      );
      processed_for_account := 0;

      while next_business_date
              <= calculated_latest_completed_date
        and processed_for_account < target_max_catch_up_days
      loop
        select *
        into posting_result
        from app_private.post_interest_for_account_date(
          new_run_id,
          account_row.id,
          next_business_date
        );

        calculated_account_days_processed :=
          calculated_account_days_processed + 1;
        processed_for_account := processed_for_account + 1;
        calculated_first_business_date := least(
          coalesce(
            calculated_first_business_date,
            next_business_date
          ),
          next_business_date
        );
        calculated_last_business_date := greatest(
          coalesce(
            calculated_last_business_date,
            next_business_date
          ),
          next_business_date
        );

        if posting_result.was_created then
          calculated_accrual_rows_created :=
            calculated_accrual_rows_created + 1;
          calculated_interest_posted_paise :=
            calculated_interest_posted_paise
              + posting_result.posted_interest_paise;

          select
            calculated_components_created + count(*)::integer
          into calculated_components_created
          from public.interest_accrual_components as component
          where component.interest_accrual_id =
            posting_result.interest_accrual_id;
        end if;

        next_business_date := next_business_date + 1;
      end loop;

      if next_business_date <= calculated_latest_completed_date then
        calculated_more_dates_pending := true;
      end if;
    end loop;

    if calculated_interest_posted_paise
         not between 0::numeric and 9223372036854775807::numeric
    then
      raise exception 'IAC_RUN_INTEREST_OVERFLOW'
        using errcode = '22003';
    end if;

    if calculated_more_dates_pending then
      final_status := 'COMPLETED_WITH_REMAINING';
      final_result_code := 'IAC_CATCHUP_LIMIT';
    else
      final_status := 'COMPLETED';
      final_result_code := 'IAC_COMPLETED';
    end if;

    update public.interest_accrual_runs
    set
      first_business_date = calculated_first_business_date,
      last_business_date = calculated_last_business_date,
      accounts_examined = calculated_accounts_examined,
      account_days_processed =
        calculated_account_days_processed,
      accrual_rows_created =
        calculated_accrual_rows_created,
      components_created = calculated_components_created,
      interest_posted_paise =
        calculated_interest_posted_paise::bigint,
      more_dates_pending = calculated_more_dates_pending,
      status = final_status,
      result_code = final_result_code,
      completed_at = statement_timestamp()
    where id = new_run_id;
  exception
    when others then
      get stacked diagnostics failure_sqlstate = returned_sqlstate;

      calculated_accounts_examined := 0;
      calculated_account_days_processed := 0;
      calculated_accrual_rows_created := 0;
      calculated_components_created := 0;
      calculated_interest_posted_paise := 0;
      calculated_more_dates_pending := true;
      calculated_first_business_date := null;
      calculated_last_business_date := null;
      final_status := 'FAILED';
      final_result_code := 'IAC_SCHEDULER_FAILURE';

      update public.interest_accrual_runs
      set
        accounts_examined = 0,
        account_days_processed = 0,
        accrual_rows_created = 0,
        components_created = 0,
        interest_posted_paise = 0,
        more_dates_pending = true,
        status = final_status,
        result_code = final_result_code,
        error_code = failure_sqlstate,
        error_message =
          'Accrual execution failed; inspect database logs using the request ID.',
        completed_at = statement_timestamp()
      where id = new_run_id;
  end;

  select run.*
  into existing_run
  from public.interest_accrual_runs as run
  where run.id = new_run_id;

  return query
  select
    existing_run.id,
    existing_run.status,
    existing_run.result_code,
    existing_run.accounts_examined,
    existing_run.account_days_processed,
    existing_run.accrual_rows_created,
    existing_run.components_created,
    existing_run.interest_posted_paise,
    existing_run.more_dates_pending;
end;
$$;

-- Return only authorizations backed by this exact credential. No directory search,
-- no phone-only disclosure, and never include the voucher or its digest in a response.
create function app_private.bunk_match_advances(st public.stations, body jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare
  phone_number text:=regexp_replace(body->>'phone','[ ()-]','','g');
  voucher text:=upper(translate(body->>'code',' -',''));
  token text:=nullif(body->>'token','');
  cred public.qr_credentials;
  matches jsonb;
begin
  if token is not null then
    select * into cred from public.qr_credentials c where c.organization_id=st.organization_id
      and c.status='ACTIVE' and (c.expires_at is null or c.expires_at>clock_timestamp())
      and c.token_hash=encode(sha256(convert_to(token,'UTF8')),'hex');
    if not found then raise exception 'BUNK_QR_INVALID'; end if;
  else
    if phone_number ~ '^[0-9]{10}$' then phone_number:='+91'||phone_number; end if;
    if phone_number is null or phone_number !~ '^[+][1-9][0-9]{7,14}$'
      or voucher is null or voucher !~ '^[0-9A-F]{16}$' then
      raise exception 'BUNK_ADVANCE_UNAVAILABLE';
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'customerId',a.id,'customer',coalesce(c.display_name,c.first_name||' '||c.last_name),
    'driverId',r.driver_id,'driver',d.first_name||' '||d.last_name,
    'vehicle',r.vehicle,'productId',r.fuel_product_id,'rate',r.rate_paise,
    'amount',r.amount_paise,'status',r.status,'expires',r.expires_at,'at',r.created_at,
    'advance',true,'mine',false) order by r.expires_at,r.id),'[]') into matches
  from app_private.bunk_requests r
  join public.credit_accounts a on a.id=r.credit_account_id and a.is_active and a.home_station_id=st.id
  join public.customers c on c.id=a.customer_id and c.status='ACTIVE' and c.auth_user_id=r.advance_by
  left join public.customer_drivers d on d.id=r.driver_id and d.customer_id=c.id and d.status='ACTIVE'
  where r.station_id=st.id and r.advance_by is not null and r.status='APPROVED'
    and r.expires_at>clock_timestamp() and (r.driver_id is null or d.id is not null)
    and ((token is not null and (
      (r.driver_id is not null and cred.driver_id=r.driver_id)
      or (r.driver_id is null and cred.customer_id=c.id)))
      or (token is null and c.phone=phone_number and r.voucher_digest=sha256(convert_to(voucher,'UTF8'))));
  if token is null and jsonb_array_length(matches)=0 then raise exception 'BUNK_ADVANCE_UNAVAILABLE'; end if;
  return matches;
end;
$$;
revoke all on function app_private.bunk_match_advances(public.stations,jsonb)
  from public, anon, authenticated, service_role;

-- Only the station gateway calls this command, after checking the owner and
-- taking the station lock. Reject stale form submissions and reserved credit.
create function app_private.bunk_adjust_principal(st public.stations,body jsonb)
returns uuid language plpgsql set search_path='' as $$
declare
  acc public.credit_accounts;
  actor uuid:=auth.uid();
  desired bigint:=(body->>'principal')::bigint;
  expected bigint:=(body->>'expectedPrincipal')::bigint;
  why text:=btrim(body->>'reason');
  bal record;
  delta bigint;
  tx uuid:=gen_random_uuid();
begin
  if not app_private.is_organization_owner(st.organization_id) then raise exception 'BUNK_FORBIDDEN'; end if;
  select * into acc from public.credit_accounts where id=(body->>'customerId')::uuid
    and organization_id=st.organization_id and home_station_id=st.id and is_active for update;
  if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
  select * into strict bal from app_private.calculate_credit_account_obligations(acc.id);
  if expected is distinct from bal.outstanding_principal_paise then raise exception 'BUNK_BALANCE_CHANGED'; end if;
  if desired is null or desired<0 or desired=expected or desired>100000000000
     or desired>bal.credit_limit_paise-app_private.bunk_reserved(acc.id)
     or why is null or length(why) not between 5 and 160 or why ~ '[[:cntrl:]]' then
    raise exception 'BUNK_INVALID_ADJUSTMENT';
  end if;
  delta:=desired-expected;
  insert into public.ledger_transactions(id,organization_id,station_id,credit_account_id,customer_id,
      transaction_type,status,amount_paise,created_by,occurred_at)
    values(tx,st.organization_id,st.id,acc.id,acc.customer_id,
      (case when delta>0 then 'PRINCIPAL_INCREASE' else 'PRINCIPAL_DECREASE' end)::public.ledger_transaction_type,
      'POSTED',abs(delta),actor,statement_timestamp());
  insert into app_private.bunk_adjustments(transaction_id,station_id,account_id,created_by,reason,principal_before,principal_after)
    values(tx,st.id,acc.id,actor,why,expected,desired);
  insert into public.ledger_entries(organization_id,transaction_id,account_code,direction,amount_paise) values
    (st.organization_id,tx,'CUSTOMER_ACCOUNTS_RECEIVABLE',
      (case when delta>0 then 'DEBIT' else 'CREDIT' end)::public.ledger_entry_direction,abs(delta)),
    (st.organization_id,tx,'PRINCIPAL_ADJUSTMENT',
      (case when delta>0 then 'CREDIT' else 'DEBIT' end)::public.ledger_entry_direction,abs(delta));
  return tx;
end;
$$;
revoke all on function app_private.bunk_adjust_principal(public.stations,jsonb)
  from public, anon, authenticated, service_role;

-- Verify the exact posting shape in addition to the existing deferred balance checks.
create function app_private.bunk_check_adjustment() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if not exists (
    select from app_private.bunk_adjustments b
    join public.ledger_entries e on e.transaction_id=b.transaction_id
    where b.transaction_id=new.id and b.station_id=new.station_id and b.account_id=new.credit_account_id
      and b.created_by=new.created_by and abs(b.principal_after-b.principal_before)=new.amount_paise
      and (b.principal_after>b.principal_before)=(new.transaction_type='PRINCIPAL_INCREASE')
    group by b.transaction_id
    having count(*)=2
      and count(*) filter(where e.account_code='CUSTOMER_ACCOUNTS_RECEIVABLE'
        and (e.direction='DEBIT')=(new.transaction_type='PRINCIPAL_INCREASE'))=1
      and count(*) filter(where e.account_code='PRINCIPAL_ADJUSTMENT'
        and (e.direction='CREDIT')=(new.transaction_type='PRINCIPAL_INCREASE'))=1
  ) then raise exception 'BUNK_INVALID_ADJUSTMENT'; end if;
  return null;
end;
$$;
revoke all on function app_private.bunk_check_adjustment() from public, anon, authenticated, service_role;
create constraint trigger check_adjustment_shape after insert on public.ledger_transactions
  deferrable initially deferred for each row
  when (new.transaction_type in ('PRINCIPAL_INCREASE','PRINCIPAL_DECREASE'))
  execute function app_private.bunk_check_adjustment();


-- Increases form new dated lots. Decreases reduce principal FIFO without adding
-- to cash, fuel sales, interest payments or collection figures.
create or replace function app_private.principal_lots_as_of(
  target_credit_account_id uuid,
  target_business_date date
)
returns table (
  organization_id uuid,
  station_id uuid,
  customer_id uuid,
  source_transaction_id uuid,
  source_business_date date,
  source_occurred_at timestamptz,
  source_principal_paise bigint,
  source_remaining_principal_paise bigint,
  source_policy_id uuid,
  grace_days integer,
  grace_policy public.interest_grace_policy_type,
  eligibility_business_date date
)
language sql
stable
security definer
set search_path = ''
as $$
  with account_scope as (
    select
      account.id,
      account.organization_id,
      account.home_station_id as station_id,
      account.customer_id
    from public.credit_accounts as account
    where account.id = target_credit_account_id
  ),
  fuel_lots as (
    select
      account.organization_id,
      account.station_id,
      account.customer_id,
      transaction.id as source_transaction_id,
      transaction.business_date as source_business_date,
      transaction.occurred_at as source_occurred_at,
      transaction.amount_paise as source_principal_paise,
      coalesce(
        sum(transaction.amount_paise::numeric) over (
          order by
            transaction.business_date,
            transaction.occurred_at,
            transaction.id
          rows between unbounded preceding and 1 preceding
        ),
        0::numeric
      ) as prior_principal_paise
    from account_scope as account
    join public.ledger_transactions as transaction
      on transaction.credit_account_id = account.id
     and transaction.organization_id = account.organization_id
     and transaction.transaction_type in ('FUEL_CREDIT','PRINCIPAL_INCREASE')
     and transaction.status = 'POSTED'
     and transaction.business_date <= target_business_date
    where not exists (
      select 1
      from public.financial_reversals as reversal
      where reversal.original_transaction_id = transaction.id
        and reversal.reversal_business_date <= target_business_date
    )
  ),
  principal_repaid as (
    select coalesce(sum(
      case
        when transaction.transaction_type in ('CUSTOMER_REPAYMENT','PRINCIPAL_DECREASE')
             and entry.direction = 'CREDIT'
          then entry.amount_paise::numeric
        when transaction.transaction_type = 'FINANCIAL_REVERSAL'
             and entry.direction = 'DEBIT'
             and original.transaction_type = 'CUSTOMER_REPAYMENT'
          then -entry.amount_paise::numeric
        else 0::numeric
      end
    ), 0::numeric) as amount_paise
    from account_scope as account
    join public.ledger_transactions as transaction
      on transaction.credit_account_id = account.id
     and transaction.organization_id = account.organization_id
     and transaction.status = 'POSTED'
     and transaction.business_date <= target_business_date
    join public.ledger_entries as entry
      on entry.transaction_id = transaction.id
     and entry.organization_id = transaction.organization_id
     and entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
    left join public.financial_reversals as reversal
      on reversal.reversal_transaction_id = transaction.id
    left join public.ledger_transactions as original
      on original.id = reversal.original_transaction_id
     and original.organization_id = reversal.organization_id
  )
  select
    lot.organization_id,
    lot.station_id,
    lot.customer_id,
    lot.source_transaction_id,
    lot.source_business_date,
    lot.source_occurred_at,
    lot.source_principal_paise,
    greatest(
      0::numeric,
      lot.source_principal_paise::numeric
        - greatest(
          0::numeric,
          repayment.amount_paise - lot.prior_principal_paise
        )
    )::bigint as source_remaining_principal_paise,
    source_policy.policy_id,
    source_policy.grace_days,
    source_policy.grace_policy,
    lot.source_business_date
      + source_policy.grace_days as eligibility_business_date
  from fuel_lots as lot
  cross join principal_repaid as repayment
  cross join lateral app_private.resolve_effective_interest_policy(
    lot.organization_id,
    lot.customer_id,
    lot.source_business_date
  ) as source_policy
  order by
    lot.source_business_date,
    lot.source_occurred_at,
    lot.source_transaction_id;
$$;

create or replace function app_private.calculate_interest_components(
  target_credit_account_id uuid,
  target_accrual_business_date date
)
returns table (
  organization_id uuid,
  station_id uuid,
  customer_id uuid,
  source_transaction_id uuid,
  source_business_date date,
  eligibility_business_date date,
  interest_business_date date,
  accrual_business_date date,
  component_kind public.interest_accrual_component_kind,
  source_remaining_principal_paise bigint,
  raw_interest_paise numeric(38, 18),
  source_policy_id uuid,
  rate_policy_id uuid,
  annual_rate numeric(9, 8),
  grace_days integer,
  grace_policy public.interest_grace_policy_type,
  interest_enabled boolean,
  day_count_basis smallint
)
language sql
stable
security definer
set search_path = ''
as $$
  with target_lots as (
    select *
    from app_private.principal_lots_as_of(
      target_credit_account_id,
      target_accrual_business_date
    )
  ),
  source_lots as (
    select
      lot.*,
      coalesce(
        sum(lot.source_principal_paise::numeric) over (
          order by
            lot.source_business_date,
            lot.source_occurred_at,
            lot.source_transaction_id
          rows between unbounded preceding and 1 preceding
        ),
        0::numeric
      ) as prior_principal_paise
    from target_lots as lot
  ),
  repayment_by_date as (
    select
      transaction.business_date,
      sum(
        case
          when transaction.transaction_type in ('CUSTOMER_REPAYMENT','PRINCIPAL_DECREASE')
               and entry.direction = 'CREDIT'
            then entry.amount_paise::numeric
          when transaction.transaction_type = 'FINANCIAL_REVERSAL'
               and entry.direction = 'DEBIT'
               and original.transaction_type = 'CUSTOMER_REPAYMENT'
            then -entry.amount_paise::numeric
          else 0::numeric
        end
      ) as repaid_principal_paise
    from public.ledger_transactions as transaction
    join public.ledger_entries as entry
      on entry.transaction_id = transaction.id
     and entry.organization_id = transaction.organization_id
     and entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
    left join public.financial_reversals as reversal
      on reversal.reversal_transaction_id = transaction.id
    left join public.ledger_transactions as original
      on original.id = reversal.original_transaction_id
     and original.organization_id = reversal.organization_id
    where transaction.credit_account_id = target_credit_account_id
      and transaction.status = 'POSTED'
      and transaction.business_date <= target_accrual_business_date
    group by transaction.business_date
  ),
  repayment_cumulative as (
    select
      repayment.business_date,
      sum(repayment.repaid_principal_paise) over (
        order by repayment.business_date
        rows between unbounded preceding and current row
      ) as repaid_principal_paise
    from repayment_by_date as repayment
  ),
  daily_components as (
    select
      lot.organization_id,
      lot.station_id,
      lot.customer_id,
      lot.source_transaction_id,
      lot.source_business_date,
      lot.eligibility_business_date,
      target_accrual_business_date as interest_business_date,
      target_accrual_business_date as accrual_business_date,
      'DAILY'::public.interest_accrual_component_kind
        as component_kind,
      lot.source_remaining_principal_paise,
      lot.source_policy_id,
      lot.grace_days,
      lot.grace_policy
    from source_lots as lot
    where lot.source_remaining_principal_paise > 0
      and target_accrual_business_date
        >= lot.eligibility_business_date
  ),
  retroactive_dates as (
    select
      threshold_lot.organization_id,
      threshold_lot.station_id,
      threshold_lot.customer_id,
      threshold_lot.source_transaction_id,
      threshold_lot.source_business_date,
      threshold_lot.eligibility_business_date,
      generated_date::date as interest_business_date,
      target_accrual_business_date as accrual_business_date,
      'RETROACTIVE_CATCH_UP'
        ::public.interest_accrual_component_kind as component_kind,
      threshold_lot.source_policy_id,
      threshold_lot.grace_days,
      threshold_lot.grace_policy,
      threshold_lot.source_principal_paise,
      threshold_lot.prior_principal_paise
    from source_lots as threshold_lot
    cross join lateral generate_series(
      threshold_lot.source_business_date::timestamp,
      (
        threshold_lot.eligibility_business_date - 1
      )::timestamp,
      interval '1 day'
    ) as generated_date
    where threshold_lot.source_remaining_principal_paise > 0
      and threshold_lot.grace_policy = 'RETROACTIVE_AFTER_GRACE'
      and target_accrual_business_date
        = threshold_lot.eligibility_business_date
  ),
  retroactive_components as (
    select
      retroactive.organization_id,
      retroactive.station_id,
      retroactive.customer_id,
      retroactive.source_transaction_id,
      retroactive.source_business_date,
      retroactive.eligibility_business_date,
      retroactive.interest_business_date,
      retroactive.accrual_business_date,
      retroactive.component_kind,
      calculated_lot.source_remaining_principal_paise,
      retroactive.source_policy_id,
      retroactive.grace_days,
      retroactive.grace_policy
    from retroactive_dates as retroactive
    left join lateral (
      select repayment.repaid_principal_paise
      from repayment_cumulative as repayment
      where repayment.business_date
        <= retroactive.interest_business_date
      order by repayment.business_date desc
      limit 1
    ) as repayment_at_date on true
    cross join lateral (
      select greatest(
        0::numeric,
        retroactive.source_principal_paise::numeric
          - greatest(
            0::numeric,
            coalesce(
              repayment_at_date.repaid_principal_paise,
              0::numeric
            ) - retroactive.prior_principal_paise
          )
      )::bigint as source_remaining_principal_paise
    ) as calculated_lot
    where calculated_lot.source_remaining_principal_paise > 0
  ),
  unpriced_components as (
    select * from daily_components
    union all
    select * from retroactive_components
  )
  select
    component.organization_id,
    component.station_id,
    component.customer_id,
    component.source_transaction_id,
    component.source_business_date,
    component.eligibility_business_date,
    component.interest_business_date,
    component.accrual_business_date,
    component.component_kind,
    component.source_remaining_principal_paise,
    (
      case
        when rate_policy.interest_enabled
          then (
            component.source_remaining_principal_paise::numeric(38, 18)
            * rate_policy.annual_rate::numeric(38, 18)
            / rate_policy.day_count_basis::numeric(38, 18)
          )
        else 0::numeric
      end
    )::numeric(38, 18) as raw_interest_paise,
    component.source_policy_id,
    rate_policy.policy_id as rate_policy_id,
    rate_policy.annual_rate,
    component.grace_days,
    component.grace_policy,
    rate_policy.interest_enabled,
    rate_policy.day_count_basis
  from unpriced_components as component
  cross join lateral app_private.resolve_effective_interest_policy(
    component.organization_id,
    component.customer_id,
    component.interest_business_date
  ) as rate_policy
  order by
    component.interest_business_date,
    component.source_business_date,
    component.source_transaction_id,
    component.component_kind;
$$;

revoke all on function app_private.principal_lots_as_of(uuid, date)
  from public, anon, authenticated, service_role;
revoke all on function
  app_private.calculate_interest_components(uuid, date)
  from public, anon, authenticated, service_role;


create or replace function app_private.bunk_state(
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
        'customerId',a.id,'active',d.status='ACTIVE',
        'transactionLimit',dp.transaction_limit_paise,'dailyLimit',dp.daily_limit_paise) order by d.first_name,d.id)
      from public.customer_drivers d join public.credit_accounts a on a.customer_id=d.customer_id
      left join public.driver_permissions dp on dp.driver_id=d.id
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
      'advance',q.advance_by is not null,'driverId',q.driver_id,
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
  if admin or ar='CUSTOMER' then
    select data||jsonb_build_object('adjustments',coalesce(jsonb_agg(j.row_data order by j.at_time desc),'[]'))
      into data from (
        select b.created_at at_time,jsonb_build_object('id',b.transaction_id,'customerId',b.account_id,
          'at',b.created_at,'delta',b.principal_after-b.principal_before,'reason',b.reason) row_data
        from app_private.bunk_adjustments b
        where b.station_id=st.id and (admin or b.account_id=my_account) and b.created_at<before_time
        order by b.created_at desc,b.transaction_id limit 300
      ) j;
  end if;
  return data;
end;
$$;
revoke all on function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz),
  app_private.bunk_reserved(uuid,uuid),app_private.bunk_protect_reservations() from public,anon,authenticated,service_role;


create or replace function app_private.bunk_check_spend(
  st public.stations, acc public.credit_accounts, approver uuid,
  driver uuid, amount bigint, exclude_request uuid
) returns void language plpgsql set search_path='' as $$
declare
  cap public.driver_permissions;
  day_start timestamptz:=date_trunc('day',clock_timestamp(),st.time_zone_name);
  today date:=(clock_timestamp() at time zone 'UTC')::date;
  driver_used numeric;
begin
  perform 1 from public.credit_accounts a join public.customers c on c.id=a.customer_id
    join public.organization_memberships m on m.user_id=c.auth_user_id and m.organization_id=c.organization_id
    join public.role_assignments ra on ra.user_id=m.user_id and ra.organization_id=m.organization_id
    where a.id=acc.id and a.is_active and a.home_station_id=st.id and c.status='ACTIVE'
      and m.status='ACTIVE' and ra.role='CUSTOMER' and (approver is null or approver=c.auth_user_id)
    for update of a;
  if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
  if amount is null or amount<=0 or amount+app_private.bunk_reserved(acc.id,exclude_request)>
      (select available_credit_paise from app_private.calculate_credit_account_balance(acc.id))
    then raise exception 'BUNK_INSUFFICIENT_CREDIT'; end if;
  if driver is not null then
    select dp.* into cap from public.driver_permissions dp join public.customer_drivers d on d.id=dp.driver_id
      where dp.driver_id=driver and dp.customer_id=acc.customer_id and d.status='ACTIVE'
        and dp.valid_from<=today and (dp.expires_on is null or dp.expires_on>=today)
        -- An unlinked driver has no QR account but can present a customer-issued voucher.
        and (d.auth_user_id is null or exists (
          select from public.organization_memberships m join public.role_assignments ra
            on ra.user_id=m.user_id and ra.organization_id=m.organization_id
          where m.organization_id=d.organization_id and m.user_id=d.auth_user_id
            and m.status='ACTIVE' and ra.role='DRIVER'));
    if not found then raise exception 'BUNK_DRIVER_UNAVAILABLE'; end if;
    select coalesce(sum(b.amount_paise),0) into driver_used from app_private.bunk_bills b
      where b.driver_id=driver and b.created_at>=day_start;
    select driver_used + coalesce(sum(q.amount_paise),0) into driver_used from app_private.bunk_requests q
      where q.driver_id=driver and q.id is distinct from exclude_request
        and (q.status='DISPENSING' or (q.status='APPROVED' and q.expires_at>clock_timestamp()));
    if amount>cap.transaction_limit_paise or driver_used+amount>cap.daily_limit_paise
      then raise exception 'BUNK_DRIVER_LIMIT'; end if;
  end if;
end;
$$;
revoke all on function app_private.bunk_check_spend(public.stations,public.credit_accounts,uuid,uuid,bigint,uuid)
  from public,anon,authenticated,service_role;

create or replace function app_private.bunk_command(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=auth.uid();
  requested_station uuid:=(body->>'stationId')::uuid;
  st public.stations;
  ar public.app_role;
  admin boolean;
  staff boolean;
  my_account uuid;
  my_driver uuid;
  business_day date;
  ceiling_paise bigint;
  cmd app_private.bunk_commands;
  k uuid:=(body->>'key')::uuid;
  fingerprint bytea;
  result uuid;
  output jsonb:='{}'::jsonb;
  acc public.credit_accounts;
  token text;
  credential public.qr_credentials;
  driver uuid;
  vehicle text:=nullif(upper(btrim(body->>'vehicle')),'');
  prod app_private.bunk_products;
  sh app_private.bunk_shifts;
  q app_private.bunk_requests;
  amount bigint:=(body->>'amount')::bigint;
  volume bigint:=(body->>'volume')::bigint;
  method text:=body->>'method';
  ref text:=nullif(upper(btrim(body->>'reference')),'');
  nozzle_code text:=nullif(upper(btrim(body->>'nozzle')),'');
  price bigint;
  tx uuid;
  principal bigint:=coalesce((body->>'principal')::bigint,0);
  interest bigint:=coalesce((body->>'interest')::bigint,0);
  category text:=body->>'kind';
  description text:=nullif(btrim(body->>'label'),'');
  expected_cash bigint;
  expected_meter bigint;
  acct_name text;
  decision boolean;
  prior text;
  minutes integer;
  voucher text;
begin
  if actor is null or op is null or jsonb_typeof(body) is distinct from 'object' then
    raise exception 'BUNK_AUTH_REQUIRED';
  end if;
  -- Choose only a station this session can actually access. Staff role assignments
  -- and customer/driver links are read from the database on every call.
  select s.* into st from public.stations s
    where s.is_active and (requested_station is null or s.id=requested_station)
    and (app_private.is_organization_owner(s.organization_id) or app_private.is_station_manager(s.id)
      or app_private.is_station_attendant(s.id) or exists (
        select 1 from public.credit_accounts a where a.home_station_id=s.id and a.is_active
          and (app_private.is_customer(a.customer_id) or app_private.is_driver_linked_to_customer(a.customer_id))))
    order by s.id limit 1;
  if not found then raise exception 'BUNK_NO_ACCESS'; end if;

  -- A short station-local transaction lock serializes day close, handovers,
  -- driver revocation, stock mutation, idempotency and approval decisions.
  if op<>'state' then
    if requested_station is null then raise exception 'BUNK_STATION_REQUIRED'; end if;
    perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
    if not exists(select 1 from public.stations s where s.id=st.id and s.is_active) then
      raise exception 'BUNK_NO_ACCESS'; end if;
  end if;
  if app_private.is_organization_owner(st.organization_id) then ar:='OWNER';
  elsif app_private.is_station_manager(st.id) then ar:='MANAGER';
  elsif app_private.is_station_attendant(st.id) then ar:='ATTENDANT';
  else
    select a.id into my_account from public.credit_accounts a where a.home_station_id=st.id
      and a.is_active and app_private.is_customer(a.customer_id);
    if found then ar:='CUSTOMER';
    else
      select a.id,d.id into my_account,my_driver from public.credit_accounts a
        join public.customer_drivers d on d.customer_id=a.customer_id and d.auth_user_id=actor
        where a.is_active and a.home_station_id=st.id and app_private.is_driver_linked_to_customer(a.customer_id);
      if not found then raise exception 'BUNK_NO_ACCESS'; end if;
      ar:='DRIVER';
    end if;
  end if;
  business_day:=(statement_timestamp() at time zone st.time_zone_name)::date;
  admin:=ar in ('MANAGER','OWNER');
  staff:=admin or ar='ATTENDANT';
  ceiling_paise:=coalesce((select setting_value::bigint from public.app_settings
    where station_id=st.id and setting_key='bunk.manager_ceiling'),0);
  if op='state' then
    return app_private.bunk_state(st,ar,my_account,my_driver,ceiling_paise,
      coalesce((body->>'before')::timestamptz,'infinity'::timestamptz));
  end if;

  if op not in ('lookup','find_advance') then
    if k is null then raise exception 'BUNK_KEY_REQUIRED'; end if;
    fingerprint:=sha256(convert_to(body::text,'UTF8'));
    select * into cmd from app_private.bunk_commands where station_id=st.id and key=k;
    if found then
      if cmd.actor<>actor or cmd.action<>op or cmd.digest<>fingerprint or not cmd.complete then
        raise exception 'BUNK_KEY_CONFLICT'; end if;
      if op='issue_qr' then raise exception 'BUNK_ROTATE_QR'; end if;
      return jsonb_strip_nulls(jsonb_build_object('id',cmd.result_id));
    end if;
    insert into app_private.bunk_commands(station_id,key,actor,action,digest) values(st.id,k,actor,op,fingerprint);
  end if;
  if op in ('request','sale','repay','open_shift','decide','start_fill','entry','preapprove','redeem','adjust_principal')
    and exists(select 1 from app_private.bunk_entries e where e.station_id=st.id
      and e.kind='DAY_CLOSE' and e.business_date=business_day)
    and not (op='entry' and coalesce(category='DISPUTE',false)) then
    raise exception 'BUNK_DAY_CLOSED';
  end if;
  if staff then
    select * into sh from app_private.bunk_shifts where station_id=st.id and created_by=actor and status='OPEN';
    if ar='ATTENDANT' and op in ('request','start_fill','sale','repay','redeem','find_advance') and sh.id is null then
      raise exception 'BUNK_SHIFT_REQUIRED'; end if;
  end if;

  if op='driver_limits' and (admin or ar='CUSTOMER') then
    if not (body ?& array['transactionLimit','dailyLimit'])
       or coalesce((body->>'transactionLimit')::bigint,0) not between 0 and 100000000000
       or coalesce((body->>'dailyLimit')::bigint,0) not between 0 and 100000000000 then
      raise exception 'BUNK_INVALID_LIMIT';
    end if;
    update public.driver_permissions dp set transaction_limit_paise=(body->>'transactionLimit')::bigint,
      daily_limit_paise=(body->>'dailyLimit')::bigint, updated_by=actor
    from public.credit_accounts a
    where dp.driver_id=(body->>'id')::uuid and dp.customer_id=a.customer_id
      and a.is_active and a.home_station_id=st.id and (admin or a.id=my_account)
    returning dp.driver_id into result;
    if not found then raise exception 'BUNK_DRIVER_UNAVAILABLE'; end if;

  elsif op='adjust_principal' and ar='OWNER' then
    result:=app_private.bunk_adjust_principal(st,body);
    tx:=result;

  elsif op='preapprove' and ar='CUSTOMER' then
    if (body->>'customerId')::uuid is not null and (body->>'customerId')::uuid<>my_account
      then raise exception 'BUNK_FORBIDDEN'; end if;
    minutes:=(body->>'minutes')::integer;
    if minutes is null or minutes not between 15 and 1440 then raise exception 'BUNK_INVALID_MINUTES'; end if;
    driver:=(body->>'driverId')::uuid;
    select * into strict acc from public.credit_accounts where id=my_account;
    perform app_private.bunk_check_spend(st,acc,actor,driver,amount,null);
    select p.* into prod from app_private.bunk_products p
      join public.fuel_products f on f.id=p.fuel_product_id and f.is_active
      where p.station_id=st.id and p.fuel_product_id=(body->>'productId')::uuid;
    if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
    voucher:=upper(encode(extensions.gen_random_bytes(8),'hex'));
    insert into app_private.bunk_requests(station_id,created_by,credit_account_id,driver_id,
      vehicle,fuel_product_id,rate_paise,amount_paise,status,advance_by,voucher_digest,expires_at)
      values(st.id,actor,acc.id,driver,vehicle,prod.fuel_product_id,prod.rate_paise,amount,
        'APPROVED',actor,sha256(convert_to(voucher,'UTF8')),clock_timestamp()+make_interval(mins=>minutes))
      returning id into result;
    output:=jsonb_build_object('code',voucher);

  elsif op='cancel_advance' and ar='CUSTOMER' then
    update app_private.bunk_requests set status='CANCELLED',voucher_digest=null
      where station_id=st.id and credit_account_id=my_account and advance_by=actor
        and id=(body->>'id')::uuid and status='APPROVED' and expires_at>clock_timestamp()
      returning id into result;
    if not found then raise exception 'BUNK_ADVANCE_UNAVAILABLE'; end if;

  elsif op='find_advance' and staff then
    if body->>'token' is not null then raise exception 'BUNK_ADVANCE_UNAVAILABLE'; end if;
    output:=jsonb_build_object('advances',app_private.bunk_match_advances(st,body));

  elsif op='redeem' and staff then
    -- This transition is also start_fill. A second device cannot claim the
    -- authorization and no new credit request or customer decision is issued.
    if not (app_private.bunk_match_advances(st,body) @> jsonb_build_array(jsonb_build_object('id',body->>'id')))
      then raise exception 'BUNK_ADVANCE_UNAVAILABLE'; end if;
    select * into q from app_private.bunk_requests r
      where r.station_id=st.id and r.id=(body->>'id')::uuid and r.status='APPROVED'
        and r.advance_by is not null and r.expires_at>clock_timestamp() for update;
    if not found then raise exception 'BUNK_ADVANCE_UNAVAILABLE'; end if;
    if vehicle is distinct from q.vehicle then raise exception 'BUNK_VEHICLE_MISMATCH'; end if;
    select * into strict acc from public.credit_accounts where id=q.credit_account_id;
    perform app_private.bunk_check_spend(st,acc,q.advance_by,q.driver_id,q.amount_paise,q.id);
    select p.* into prod from app_private.bunk_products p join public.fuel_products f on f.id=p.fuel_product_id
      where p.station_id=st.id and p.fuel_product_id=q.fuel_product_id and f.is_active
        and (sh.id is null or sh.nozzle=p.nozzle)
        and not exists (select from app_private.bunk_shifts s where s.station_id=st.id
          and s.nozzle=p.nozzle and s.status='OPEN' and s.created_by<>actor);
    if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
    update app_private.bunk_requests set status='DISPENSING',created_by=actor,
        shift_id=sh.id,voucher_digest=null where id=q.id and expires_at>clock_timestamp()
      returning id into result;
    if not found then raise exception 'BUNK_REQUEST_EXPIRED'; end if;
    amount:=q.amount_paise;

  elsif op in ('customer','terms','driver','toggle_driver','price','product','policy','link') then
    if op='terms' and ar='OWNER' and body?'targetAvailable' then
      select * into acc from public.credit_accounts where home_station_id=st.id
        and id=(body->>'customerId')::uuid and is_active for update;
      if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
      if (body->>'targetAvailable')::bigint is null or (body->>'targetAvailable')::bigint<0
        or (body->>'targetAvailable')::bigint is distinct from (body->>'limit')::bigint
          - (select outstanding_principal_paise from app_private.calculate_credit_account_balance(acc.id))
          - app_private.bunk_reserved(acc.id) then raise exception 'BUNK_BALANCE_CHANGED'; end if;
    end if;
    if op='driver' and (coalesce((body->>'transactionLimit')::bigint,0) not between 0 and 100000000000
        or coalesce((body->>'dailyLimit')::bigint,0) not between 0 and 100000000000)
      then raise exception 'BUNK_INVALID_LIMIT'; end if;
    result:=app_private.bunk_manage(st,ar,my_account,op,body,ceiling_paise,business_day);

  elsif op in ('issue_qr','revoke_qr') and ar in ('CUSTOMER','DRIVER') then
    select * into strict acc from public.credit_accounts where id=my_account;
    update public.qr_credentials set status='REVOKED',revoked_at=clock_timestamp()
      where status='ACTIVE' and ((my_driver is null and customer_id=acc.customer_id) or driver_id=my_driver);
    update app_private.bunk_requests set status='CANCELLED' where credit_account_id=my_account
      and advance_by is null and driver_id is not distinct from my_driver and status in ('APPROVED','PENDING');
    if op='issue_qr' then
      token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
      insert into public.qr_credentials(organization_id,customer_id,driver_id,token_hash,created_by,expires_at)
        values(st.organization_id,case when my_driver is null then acc.customer_id end,my_driver,
        encode(sha256(convert_to(token,'UTF8')),'hex'),actor,clock_timestamp()+interval '30 days')
        returning id into result;
      output:=jsonb_build_object('token',token);
    end if;

  elsif op in ('request','lookup') and staff then
    select * into credential from public.qr_credentials z where z.organization_id=st.organization_id
      and z.token_hash=encode(sha256(convert_to(body->>'token','UTF8')),'hex') and z.status='ACTIVE'
      and (z.expires_at is null or z.expires_at>clock_timestamp());
    if not found then raise exception 'BUNK_QR_INVALID'; end if;
    select a.* into acc from public.credit_accounts a join public.customers c on c.id=a.customer_id
      where a.home_station_id=st.id and a.is_active and c.status='ACTIVE'
        and (c.id=credential.customer_id or exists(select 1 from public.customer_drivers d
          join public.driver_permissions dp on dp.driver_id=d.id
          where d.id=credential.driver_id and d.customer_id=c.id and d.status='ACTIVE'
            and dp.valid_from<=(clock_timestamp() at time zone 'UTC')::date
            and (dp.expires_on is null or dp.expires_on>=(clock_timestamp() at time zone 'UTC')::date)));
    if not found then raise exception 'BUNK_QR_INVALID'; end if;
    driver:=credential.driver_id;
    update public.qr_credentials set last_used_at=clock_timestamp() where id=credential.id;
    if op='lookup' then
      if ar='ATTENDANT' and sh.id is not null then
        insert into app_private.bunk_collection_matches as m
          values(st.id,actor,sh.id,credential.id,acc.id,clock_timestamp()+interval '5 minutes')
          on conflict on constraint bunk_collection_matches_pkey do update
          set shift_id=excluded.shift_id, credential_id=excluded.credential_id,
              account_id=excluded.account_id,expires_at=excluded.expires_at;
      end if;
      select jsonb_build_object('id',acc.id,'name',coalesce(c.display_name,c.first_name||' '||c.last_name),
        'driver',d.first_name||' '||d.last_name,'available',bal.available_credit_paise-app_private.bunk_reserved(acc.id),
        'principal',bal.outstanding_principal_paise,'interest',bal.outstanding_interest_paise)
        into output from public.customers c cross join app_private.calculate_credit_account_obligations(acc.id) bal
        left join public.customer_drivers d on d.id=driver where c.id=acc.customer_id;
      output:=output||jsonb_build_object('advances',app_private.bunk_match_advances(st,body));
    else
      perform app_private.bunk_check_spend(st,acc,null,driver,amount,null);
      select p.* into prod from app_private.bunk_products p join public.fuel_products f on f.id=p.fuel_product_id
        where p.station_id=st.id and p.fuel_product_id=(body->>'productId')::uuid and f.is_active
        and (sh.id is null or sh.nozzle=p.nozzle);
      if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
      if vehicle is null then raise exception 'BUNK_VEHICLE_REQUIRED'; end if;
      insert into app_private.bunk_requests(station_id,created_by,credit_account_id,driver_id,credential_id,
        shift_id,vehicle,fuel_product_id,rate_paise,amount_paise)
        values(st.id,actor,acc.id,driver,credential.id,sh.id,vehicle,prod.fuel_product_id,prod.rate_paise,amount)
        returning id into result;
    end if;
  elsif (op='decide' and ar='CUSTOMER') or (op='start_fill' and staff) or (op='cancel_fill' and admin) then
    select * into q from app_private.bunk_requests r where r.station_id=st.id and r.id=(body->>'id')::uuid
      and ((op='decide' and r.credit_account_id=my_account and r.status='PENDING')
        or (op='start_fill' and r.created_by=actor and r.advance_by is null and r.status='APPROVED' and r.shift_id is not distinct from sh.id)
        or (op='cancel_fill' and r.status in ('APPROVED','DISPENSING','PENDING'))) for update;
    if not found then raise exception 'BUNK_REQUEST_UNAVAILABLE'; end if;
    if op='cancel_fill' then
      if description is null or length(description)<5 or length(description)>200 then raise exception 'BUNK_REASON_REQUIRED'; end if;
      update app_private.bunk_requests set status='CANCELLED' where id=q.id;
    else
      if q.expires_at<=clock_timestamp() then raise exception 'BUNK_REQUEST_EXPIRED'; end if;
      decision:=case when op='start_fill' then true else (body->>'approve')::boolean end;
      if decision is null then raise exception 'BUNK_DECISION_REQUIRED'; end if;
      if decision then
        if not exists(select 1 from public.qr_credentials c where c.id=q.credential_id and c.status='ACTIVE'
          and (c.expires_at is null or c.expires_at>clock_timestamp())) then raise exception 'BUNK_QR_INVALID'; end if;
        select * into strict acc from public.credit_accounts where id=q.credit_account_id;
        perform app_private.bunk_check_spend(st,acc,case when op='decide' then actor end,q.driver_id,q.amount_paise,q.id);
        if q.expires_at<=clock_timestamp() then raise exception 'BUNK_REQUEST_EXPIRED'; end if;
      end if;
      update app_private.bunk_requests set status=case when op='start_fill' then 'DISPENSING'
        when decision then 'APPROVED' else 'REJECTED' end where id=q.id;
    end if;
    result:=q.id;
  elsif op in ('sale','repay') and staff then
    if method is null or method not in ('CREDIT','CASH','UPI','CARD','BANK')
      or (op='repay' and method='CREDIT') then raise exception 'BUNK_PAYMENT_METHOD'; end if;
    if method not in ('CASH','CREDIT') then
      if ref is null then raise exception 'BUNK_REFERENCE_REQUIRED'; end if;
      insert into app_private.bunk_receipts(station_id,method,reference) values(st.id,method,ref);
    else ref:=null;
    end if;
    if op='sale' then
      select p.* into prod from app_private.bunk_products p join public.fuel_products f on f.id=p.fuel_product_id
        where p.station_id=st.id and p.fuel_product_id=(body->>'productId')::uuid and p.nozzle=nozzle_code
          and f.is_active and (sh.id is null or sh.nozzle=p.nozzle)
          and not exists(select 1 from app_private.bunk_shifts s where s.station_id=st.id
            and s.nozzle=p.nozzle and s.status='OPEN' and s.created_by<>actor) for update of p;
      if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
      price:=prod.rate_paise;
      if method='CREDIT' then
        select * into q from app_private.bunk_requests r where r.station_id=st.id
          and r.id=(body->>'requestId')::uuid and r.status='DISPENSING' and r.created_by=actor
          and r.shift_id is not distinct from sh.id and r.fuel_product_id=prod.fuel_product_id
          and r.vehicle=upper(btrim(body->>'vehicle')) and r.amount_paise>=amount for update;
        if not found then raise exception 'BUNK_APPROVAL_REQUIRED'; end if;
        price:=q.rate_paise;
        driver:=q.driver_id;
        select * into strict acc from public.credit_accounts where id=q.credit_account_id;
        select f.transaction_id into strict tx from public.post_fuel_credit_transaction(
          acc.id,st.id,prod.fuel_product_id,amount,k,q.id::text) f;
        update app_private.bunk_requests set status='COMPLETED' where id=q.id;
      elsif body->>'requestId' is not null then raise exception 'BUNK_REQUEST_MISMATCH';
      end if;
      -- Accept either exact entry convention. Both directions use integer paise
      -- and millilitres with numeric rounding to the nearest representable unit.
      if amount is null or volume is null or amount<=0 or volume<=0 or volume>prod.stock_ml
        or (round(volume::numeric*price/1000)<>amount and round(amount::numeric*1000/price)<>volume)
        then raise exception 'BUNK_PRICE_OR_STOCK'; end if;
      update app_private.bunk_products set stock_ml=stock_ml-volume
        where station_id=st.id and fuel_product_id=prod.fuel_product_id;
      insert into app_private.bunk_bills(station_id,created_by,shift_id,credit_account_id,driver_id,
        request_id,transaction_id,vehicle,fuel_product_id,nozzle,rate_paise,volume_ml,amount_paise,method,reference)
        values(st.id,actor,sh.id,acc.id,driver,q.id,tx,vehicle,prod.fuel_product_id,prod.nozzle,
          price,volume,amount,method,ref) returning id into result;
      if method<>'CREDIT' then
        insert into app_private.bunk_journal(station_id,source_id,debit,credit,amount_paise)
          values(st.id,result,case when method='CASH' then 'CASH_ON_HAND' else 'DIGITAL_CLEARING' end,
            'FUEL_SALES_REVENUE',amount);
      end if;
    else
      select * into acc from public.credit_accounts a where a.id=(body->>'customerId')::uuid
        and a.home_station_id=st.id and a.is_active;
      if not found or principal<0 or interest<0 or principal+interest<=0 then raise exception 'BUNK_INVALID_REPAYMENT'; end if;
      if ar='ATTENDANT' then
        delete from app_private.bunk_collection_matches m using public.qr_credentials z
          where m.station_id=st.id and m.actor=auth.uid() and m.shift_id=sh.id and m.account_id=acc.id
            and m.expires_at>clock_timestamp() and z.id=m.credential_id and z.status='ACTIVE'
            and (z.expires_at is null or z.expires_at>clock_timestamp())
            and (body->>'driverId' is null or z.driver_id=(body->>'driverId')::uuid);
        if not found then raise exception 'BUNK_QR_INVALID'; end if;
      end if;
      amount:=principal+interest;
      if method='CASH' then
        select f.transaction_id into strict tx from public.post_customer_repayment(
          acc.id,st.id,amount,case when principal=0 then 'INTEREST_ONLY' when interest=0 then 'PRINCIPAL_ONLY'
            else 'SPLIT' end,k,principal,interest,(body->>'driverId')::uuid) f;
      else
        if body->>'driverId' is not null then raise exception 'BUNK_DIGITAL_CUSTOMER_ONLY'; end if;
        tx:=app_private.bunk_digital_repayment(st,acc,k,principal,interest,method::public.repayment_payment_method,ref);
      end if;
      select coalesce(display_name,first_name||' '||last_name) into acct_name from public.customers where id=acc.customer_id;
      insert into app_private.bunk_entries(station_id,created_by,business_date,shift_id,credit_account_id,
        transaction_id,kind,label,amount_paise,method,reference)
        values(st.id,actor,business_day,sh.id,acc.id,tx,'REPAYMENT',left(acct_name,200),amount,method,ref)
        returning id into result;
    end if;

  elsif op='open_shift' and staff then
    insert into app_private.bunk_shifts(station_id,created_by,nozzle,opening_ml,float_paise)
      values(st.id,actor,nozzle_code,(body->>'opening')::bigint,(body->>'float')::bigint) returning id into result;
  elsif op='close_shift' and staff then
    if sh.id is null or sh.id is distinct from (body->>'id')::uuid or body->>'cash' is null
       or body->>'closing' is null then raise exception 'BUNK_SHIFT_REQUIRED'; end if;
    if exists(select 1 from app_private.bunk_requests where shift_id=sh.id and status='DISPENSING')
      then raise exception 'BUNK_ACTIVE_FILL'; end if;
    update app_private.bunk_requests set status='CANCELLED'
      where shift_id=sh.id and status in ('APPROVED','PENDING');
    select sh.float_paise+coalesce(sum(b.amount_paise) filter(where b.method='CASH'),0),
      sh.opening_ml+coalesce(sum(b.volume_ml),0) into expected_cash,expected_meter
      from app_private.bunk_bills b where b.shift_id=sh.id;
    select expected_cash+coalesce(sum(case when e.kind='REPAYMENT' then e.amount_paise else -e.amount_paise end),0)
      into expected_cash from app_private.bunk_entries e where e.shift_id=sh.id and e.method='CASH'
        and e.kind in ('REPAYMENT','EXPENSE','SUPPLIER_PAYMENT');
    update app_private.bunk_shifts set status='SUBMITTED',closing_ml=(body->>'closing')::bigint,
      cash_paise=(body->>'cash')::bigint,expected_cash_paise=expected_cash,expected_meter_ml=expected_meter,
      submitted_at=clock_timestamp() where id=sh.id returning id into result;
  elsif op='verify_shift' and admin then
    update app_private.bunk_shifts set status='CLOSED',verified_by=actor,verified_at=clock_timestamp()
      where station_id=st.id and status='SUBMITTED' and id=(body->>'id')::uuid
        and (ar='OWNER' or (expected_cash_paise=cash_paise and expected_meter_ml=closing_ml))
        returning id into result;
    if not found then raise exception 'BUNK_SHIFT_UNAVAILABLE_OR_OWNER_REQUIRED'; end if;
  elsif op='entry' then
    if category in ('CHECK_IN','CHECK_OUT') and staff then
      select kind into prior from app_private.bunk_entries where created_by=actor and station_id=st.id
        and kind in ('CHECK_IN','CHECK_OUT') order by created_at desc limit 1;
      if (category='CHECK_IN')=(coalesce(prior,'CHECK_OUT')='CHECK_IN') then raise exception 'BUNK_ATTENDANCE_ORDER'; end if;
    elsif category='DAY_CLOSE' and admin then
      if exists(select 1 from app_private.bunk_shifts where station_id=st.id and status<>'CLOSED')
        or exists(select 1 from app_private.bunk_requests where station_id=st.id and
          (status='DISPENSING' or (advance_by is null and status in ('APPROVED','PENDING') and expires_at>clock_timestamp())))
        then raise exception 'BUNK_DAY_PENDING'; end if;
    elsif category='DISPUTE' and description is not null then null;
    elsif category in ('EXPENSE','PURCHASE','SUPPLIER_PAYMENT') and admin then
      if amount is null or amount<=0 or description is null then raise exception 'BUNK_INVALID_ENTRY'; end if;
      if category='PURCHASE' then
        if volume is null or volume<=0 then raise exception 'BUNK_INVALID_QUANTITY'; end if;
        update app_private.bunk_products p set stock_ml=p.stock_ml+volume where p.station_id=st.id
          and p.fuel_product_id=(body->>'productId')::uuid returning * into prod;
        if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
        method:=null;
      else
        if category='SUPPLIER_PAYMENT' and amount>(select coalesce(sum(case when kind='PURCHASE' then amount_paise
          else -amount_paise end),0) from app_private.bunk_entries where station_id=st.id and lower(label)=lower(description)
          and kind in ('PURCHASE','SUPPLIER_PAYMENT')) then raise exception 'BUNK_SUPPLIER_OVERPAYMENT'; end if;
        method:=coalesce(method,'CASH');
      end if;
    else raise exception 'BUNK_FORBIDDEN'; end if;
    if category not in ('EXPENSE','PURCHASE','SUPPLIER_PAYMENT') then amount:=0; method:=null; end if;
    insert into app_private.bunk_entries(station_id,created_by,business_date,shift_id,credit_account_id,kind,
      label,amount_paise,method,fuel_product_id,volume_ml)
      values(st.id,actor,business_day,sh.id,my_account,category,coalesce(description,category),amount,method,
        prod.fuel_product_id,case when category='PURCHASE' then volume end) returning id into result;
    if amount>0 then
      insert into app_private.bunk_journal(station_id,source_id,debit,credit,amount_paise)
        values(st.id,result,case category when 'PURCHASE' then 'INVENTORY' when 'EXPENSE' then 'EXPENSE'
          else 'SUPPLIER_PAYABLE' end,case when category='PURCHASE' then 'SUPPLIER_PAYABLE'
          when method='CASH' then 'CASH_ON_HAND' else 'DIGITAL_CLEARING' end,amount);
    end if;
  else raise exception 'BUNK_FORBIDDEN'; end if;

  insert into public.audit_events(actor_user_id,actor_role,organization_id,station_id,action_category,
    action,entity_type,entity_id,request_id,source_application,reason,after_state)
    values(actor,ar,st.organization_id,st.id,
      (case when op in ('sale','repay','entry','adjust_principal') then 'FINANCIAL'
            when op in ('lookup','find_advance','issue_qr','revoke_qr') then 'CREDENTIAL'
            when op='link' then 'MEMBERSHIP' else 'SYSTEM' end)::public.audit_action_category,
      'bunk.'||op,'station_command',result,coalesce(k,gen_random_uuid()),'station-api',
      case when op='cancel_fill' then description when op='adjust_principal' then btrim(body->>'reason') end,
      jsonb_strip_nulls(jsonb_build_object('amount',amount,'approved',decision,'transactionId',tx,
        'transactionLimit',case when op in ('driver','driver_limits') then (body->>'transactionLimit')::bigint end,
        'dailyLimit',case when op in ('driver','driver_limits') then (body->>'dailyLimit')::bigint end,
        'rate',case when op in ('product','price') then (body->>'rate')::bigint end,
        'limit',case when op in ('customer','policy','terms') then (body->>'limit')::bigint end)));
  if op not in ('lookup','find_advance') then
    update app_private.bunk_commands set complete=true,result_id=result where station_id=st.id and key=k;
  end if;
  return output||jsonb_strip_nulls(jsonb_build_object('id',result));
end;
$$;
revoke all on function app_private.bunk_command(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_command(text,jsonb) to authenticated;
