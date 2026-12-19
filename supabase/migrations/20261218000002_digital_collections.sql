-- Preserve the existing deferred checks, requiring exactly one matching settlement
-- debit. Digital collections are not physical cash.
create or replace function app_private.assert_ledger_transaction_balanced()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_transaction_id uuid;
  transaction_row public.ledger_transactions%rowtype;
  repayment_row public.customer_repayments%rowtype;
  entry_count bigint;
  debit_total numeric;
  credit_total numeric;
  ar_debit_count bigint;
  ar_debit_total numeric;
  ar_credit_count bigint;
  ar_credit_total numeric;
  fuel_revenue_credit_count bigint;
  fuel_revenue_credit_total numeric;
  interest_debit_count bigint;
  interest_debit_total numeric;
  interest_credit_count bigint;
  interest_credit_total numeric;
  interest_income_credit_count bigint;
  interest_income_credit_total numeric;
  settlement_debit_count bigint;
  settlement_debit_total numeric;
  allocation_total numeric;
  principal_allocation_total numeric;
  interest_allocation_total numeric;
  expected_entry_count bigint;
begin
  if tg_table_name = 'ledger_transactions' then
    target_transaction_id := coalesce(new.id, old.id);
  else
    target_transaction_id := coalesce(new.transaction_id, old.transaction_id);
  end if;

  select transaction.*
  into transaction_row
  from public.ledger_transactions as transaction
  where transaction.id = target_transaction_id;

  if not found then
    return null;
  end if;

  select
    count(*)::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.direction = 'DEBIT'
    ), 0),
    coalesce(sum(entry.amount_paise) filter (
      where entry.direction = 'CREDIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
        and entry.direction = 'DEBIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
        and entry.direction = 'DEBIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
        and entry.direction = 'CREDIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'CUSTOMER_ACCOUNTS_RECEIVABLE'
        and entry.direction = 'CREDIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'FUEL_SALES_REVENUE'
        and entry.direction = 'CREDIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'FUEL_SALES_REVENUE'
        and entry.direction = 'CREDIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'CUSTOMER_INTEREST_RECEIVABLE'
        and entry.direction = 'DEBIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'CUSTOMER_INTEREST_RECEIVABLE'
        and entry.direction = 'DEBIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'CUSTOMER_INTEREST_RECEIVABLE'
        and entry.direction = 'CREDIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'CUSTOMER_INTEREST_RECEIVABLE'
        and entry.direction = 'CREDIT'
    ), 0),
    count(*) filter (
      where entry.account_code = 'INTEREST_INCOME'
        and entry.direction = 'CREDIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code = 'INTEREST_INCOME'
        and entry.direction = 'CREDIT'
    ), 0),
    count(*) filter (
      where entry.account_code in ('CASH_ON_HAND','DIGITAL_CLEARING')
        and entry.direction = 'DEBIT'
    )::bigint,
    coalesce(sum(entry.amount_paise) filter (
      where entry.account_code in ('CASH_ON_HAND','DIGITAL_CLEARING')
        and entry.direction = 'DEBIT'
    ), 0)
  into
    entry_count,
    debit_total,
    credit_total,
    ar_debit_count,
    ar_debit_total,
    ar_credit_count,
    ar_credit_total,
    fuel_revenue_credit_count,
    fuel_revenue_credit_total,
    interest_debit_count,
    interest_debit_total,
    interest_credit_count,
    interest_credit_total,
    interest_income_credit_count,
    interest_income_credit_total,
    settlement_debit_count,
    settlement_debit_total
  from public.ledger_entries as entry
  where entry.transaction_id = target_transaction_id;

  if transaction_row.status <> 'POSTED' then
    return null;
  end if;

  if debit_total <> credit_total
     or debit_total <> transaction_row.amount_paise
  then
    raise exception 'ledger transaction is not balanced'
      using errcode = '23514';
  end if;

  if transaction_row.transaction_type = 'FUEL_CREDIT'
     and (
       entry_count <> 2
       or ar_debit_count <> 1
       or ar_debit_total <> transaction_row.amount_paise
       or fuel_revenue_credit_count <> 1
       or fuel_revenue_credit_total <> transaction_row.amount_paise
     )
  then
    raise exception 'fuel-credit ledger shape is invalid'
      using errcode = '23514';
  elsif transaction_row.transaction_type = 'INTEREST_CHARGE'
     and (
       entry_count <> 2
       or interest_debit_count <> 1
       or interest_debit_total <> transaction_row.amount_paise
       or interest_income_credit_count <> 1
       or interest_income_credit_total <> transaction_row.amount_paise
     )
  then
    raise exception 'interest-charge ledger shape is invalid'
      using errcode = '23514';
  elsif transaction_row.transaction_type = 'CUSTOMER_REPAYMENT' then
    select repayment.*
    into repayment_row
    from public.customer_repayments as repayment
    where repayment.transaction_id = target_transaction_id;

    if not found then
      raise exception 'repayment ledger has no business detail'
        using errcode = '23514';
    end if;

    select
      coalesce(sum(allocation.amount_paise), 0),
      coalesce(sum(allocation.amount_paise) filter (
        where allocation.component = 'PRINCIPAL'
      ), 0),
      coalesce(sum(allocation.amount_paise) filter (
        where allocation.component = 'INTEREST'
      ), 0)
    into
      allocation_total,
      principal_allocation_total,
      interest_allocation_total
    from public.repayment_allocations as allocation
    where allocation.repayment_id = repayment_row.id;

    expected_entry_count :=
      1
      + case when principal_allocation_total > 0 then 1 else 0 end
      + case when interest_allocation_total > 0 then 1 else 0 end;

    if repayment_row.total_amount_paise <> transaction_row.amount_paise
       or allocation_total <> transaction_row.amount_paise
       or entry_count <> expected_entry_count
       or settlement_debit_count <> 1
       or not exists (
         select 1 from public.ledger_entries e
         where e.transaction_id=target_transaction_id and e.direction='DEBIT'
           and e.account_code=case when repayment_row.payment_method='CASH'
             then 'CASH_ON_HAND'::public.ledger_account_code
             else 'DIGITAL_CLEARING'::public.ledger_account_code end
       )
       or settlement_debit_total <> transaction_row.amount_paise
       or ar_credit_count
         <> (
           case when principal_allocation_total > 0 then 1 else 0 end
         )
       or ar_credit_total <> principal_allocation_total
       or interest_credit_count
         <> (
           case when interest_allocation_total > 0 then 1 else 0 end
         )
       or interest_credit_total <> interest_allocation_total
    then
      raise exception 'repayment ledger shape is invalid'
        using errcode = '23514';
    end if;
  end if;

  return null;
end;
$$;

-- The gateway verifies staff scope, account, positive split, unique external
-- reference and command replay. This helper is not a client capability.
create function app_private.bunk_digital_repayment(
  st public.stations, acc public.credit_accounts, k uuid, principal bigint,
  interest bigint, method public.repayment_payment_method, ref text
) returns uuid language plpgsql set search_path='' as $$
declare
  actor uuid:=auth.uid();
  tx uuid:=gen_random_uuid();
  payment uuid:=gen_random_uuid();
  idem uuid;
  total bigint:=principal+interest;
  bal record;
begin
  if total<=0 or principal<0 or interest<0 or ref is null or method='CASH' then
    raise exception 'BUNK_INVALID_REPAYMENT';
  end if;
  insert into public.idempotency_keys (organization_id,station_id,credit_account_id,
    operation,idempotency_key,request_fingerprint,amount_paise,created_by)
  values(st.organization_id,st.id,acc.id,'CUSTOMER_REPAYMENT',k,
    encode(sha256(convert_to(jsonb_build_array(st.id,acc.id,principal,interest,method,ref)::text,'UTF8')),'hex'),
    total,actor) returning id into idem;
  perform 1 from public.credit_accounts a join public.customers c on c.id=a.customer_id
    where a.id=acc.id and a.home_station_id=st.id and a.is_active and c.status='ACTIVE'
      and a.organization_id=st.organization_id for update of a;
  if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
  select * into strict bal from app_private.calculate_credit_account_obligations(acc.id);
  if principal>bal.outstanding_principal_paise or interest>bal.outstanding_interest_paise then
    raise exception 'BUNK_OVERPAYMENT';
  end if;

  insert into public.ledger_transactions(id,organization_id,station_id,credit_account_id,
    customer_id,transaction_type,status,amount_paise,created_by,occurred_at)
  values(tx,st.organization_id,st.id,acc.id,acc.customer_id,'CUSTOMER_REPAYMENT','POSTED',
    total,actor,statement_timestamp());
  insert into public.customer_repayments(id,organization_id,station_id,transaction_id,credit_account_id,
    customer_id,idempotency_id,total_amount_paise,allocation_mode,payment_method,payer_type,
    received_by,source_reference)
  values(payment,st.organization_id,st.id,tx,acc.id,acc.customer_id,idem,total,
    (case when interest=0 then 'PRINCIPAL_ONLY' when principal=0 then 'INTEREST_ONLY'
      else 'SPLIT' end)::public.repayment_allocation_mode,method,'CUSTOMER',actor,ref);
  insert into public.repayment_allocations(organization_id,repayment_id,credit_account_id,component,amount_paise)
    select st.organization_id,payment,acc.id,component::public.repayment_allocation_component,amt
    from (values ('PRINCIPAL',principal),('INTEREST',interest)) v(component,amt)
    where amt>0;
  insert into public.ledger_entries(organization_id,transaction_id,account_code,direction,amount_paise)
    select st.organization_id,tx,code::public.ledger_account_code,direction::public.ledger_entry_direction,amt
    from (values ('DIGITAL_CLEARING','DEBIT',total),
                 ('CUSTOMER_ACCOUNTS_RECEIVABLE','CREDIT',principal),
                 ('CUSTOMER_INTEREST_RECEIVABLE','CREDIT',interest)) v(code,direction,amt)
    where amt>0;
  update public.idempotency_keys set status='COMPLETED',response_transaction_id=tx,
    response_repayment_id=payment,response_outstanding_interest_paise=bal.outstanding_interest_paise-interest,
    response_outstanding_principal_paise=bal.outstanding_principal_paise-principal,
    response_total_due_paise=bal.total_due_paise-total,response_available_credit_paise=bal.available_credit_paise+principal,
    response_posted_at=statement_timestamp(),completed_at=clock_timestamp()
  where id=idem;
  return tx;
end;
$$;
revoke all on function app_private.bunk_digital_repayment(public.stations,public.credit_accounts,uuid,
 bigint,bigint,public.repayment_payment_method,text) from public,anon,authenticated,service_role;
