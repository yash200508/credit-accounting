create function app_private.bunk_check_spend(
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
      join public.organization_memberships m on m.user_id=d.auth_user_id and m.organization_id=d.organization_id
      join public.role_assignments ra on ra.user_id=m.user_id and ra.organization_id=m.organization_id
      where dp.driver_id=driver and dp.customer_id=acc.customer_id and d.status='ACTIVE'
        and dp.valid_from<=today and (dp.expires_on is null or dp.expires_on>=today)
        and m.status='ACTIVE' and ra.role='DRIVER';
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

create function app_private.bunk_command(op text, body jsonb)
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

  if op<>'lookup' then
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
  if op in ('request','sale','repay','open_shift','decide','start_fill','entry')
    and exists(select 1 from app_private.bunk_entries e where e.station_id=st.id
      and e.kind='DAY_CLOSE' and e.business_date=business_day)
    and not (op='entry' and coalesce(category='DISPUTE',false)) then
    raise exception 'BUNK_DAY_CLOSED';
  end if;
  if staff then
    select * into sh from app_private.bunk_shifts where station_id=st.id and created_by=actor and status='OPEN';
    if ar='ATTENDANT' and op in ('request','start_fill','sale','repay') and sh.id is null then
      raise exception 'BUNK_SHIFT_REQUIRED'; end if;
  end if;

  if op in ('customer','terms','driver','toggle_driver','price','product','policy','link') then
    result:=app_private.bunk_manage(st,ar,my_account,op,body,ceiling_paise,business_day);

  elsif op in ('issue_qr','revoke_qr') and ar in ('CUSTOMER','DRIVER') then
    select * into strict acc from public.credit_accounts where id=my_account;
    update public.qr_credentials set status='REVOKED',revoked_at=clock_timestamp()
      where status='ACTIVE' and ((my_driver is null and customer_id=acc.customer_id) or driver_id=my_driver);
    update app_private.bunk_requests set status='CANCELLED' where credit_account_id=my_account
      and driver_id is not distinct from my_driver and status in ('APPROVED','PENDING');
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
        or (op='start_fill' and r.created_by=actor and r.status='APPROVED' and r.shift_id is not distinct from sh.id)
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
          (status='DISPENSING' or (status in ('APPROVED','PENDING') and expires_at>clock_timestamp())))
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
      (case when op in ('sale','repay','entry') then 'FINANCIAL'
            when op in ('lookup','issue_qr','revoke_qr') then 'CREDENTIAL'
            when op='link' then 'MEMBERSHIP' else 'SYSTEM' end)::public.audit_action_category,
      'bunk.'||op,'station_command',result,coalesce(k,gen_random_uuid()),'station-api',
      case when op='cancel_fill' then description end,
      jsonb_strip_nulls(jsonb_build_object('amount',amount,'approved',decision,'transactionId',tx,
        'rate',case when op in ('product','price') then (body->>'rate')::bigint end,
        'limit',case when op in ('customer','policy','terms') then (body->>'limit')::bigint end)));
  if op<>'lookup' then
    update app_private.bunk_commands set complete=true,result_id=result where station_id=st.id and key=k;
  end if;
  return output||jsonb_strip_nulls(jsonb_build_object('id',result));
end;
$$;
revoke all on function app_private.bunk_command(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_command(text,jsonb) to authenticated;

create function public.bunk(action text, payload jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select app_private.bunk_command(action,payload);
$$;
revoke all on function public.bunk(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.bunk(text,jsonb) to authenticated;
