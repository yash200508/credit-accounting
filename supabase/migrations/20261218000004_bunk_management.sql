-- Identity changes use existing phone-confirmed Auth users. No passwords, tokens or
-- client-supplied user IDs may be used to link a financial account.
create function app_private.bunk_manage(st public.stations, ar public.app_role, my_account uuid,
  op text, body jsonb, ceiling_paise bigint, business_day date)
returns uuid language plpgsql set search_path='' as $$
declare
  actor uuid:=auth.uid();
  admin boolean:=ar in ('OWNER','MANAGER');
  target uuid;
  account public.credit_accounts;
  customer_name text:=nullif(btrim(body->>'name'),'');
  phone_number text:=regexp_replace(body->>'phone','[ ()-]','','g');
  requested_role public.app_role:=(body->>'role')::public.app_role;
  link_user uuid;
  limit_paise bigint:=(body->>'limit')::bigint;
  rate numeric:=(body->>'rateBps')::numeric/10000;
  grace integer:=(body->>'graceDays')::integer;
  due integer:=(body->>'dueDays')::integer;
  activate boolean:=(body->>'active')::boolean;
begin
  if phone_number ~ '^[0-9]{10}$' then phone_number:='+91'||phone_number; end if;
  if op in ('driver','customer','link') and (phone_number is null or phone_number !~ '^\+[1-9][0-9]{7,14}$') then
    raise exception 'BUNK_INVALID_PHONE';
  end if;
  if op in ('driver','product','customer') and (customer_name is null or length(customer_name)>100) then
    raise exception 'BUNK_INVALID_NAME';
  end if;
  if op in ('customer','policy','terms') and (limit_paise is null or limit_paise not between 0 and 100000000000) then
    raise exception 'BUNK_INVALID_LIMIT';
  end if;
  if op='product' and ar='OWNER' then
    insert into public.fuel_products(organization_id,station_id,product_code,display_name,created_by,updated_by)
      values(st.organization_id,st.id,'F'||upper(left(replace(gen_random_uuid()::text,'-',''),30)),customer_name,actor,actor)
      returning id into target;
    insert into app_private.bunk_products(station_id,fuel_product_id,nozzle,rate_paise,stock_ml,capacity_ml)
      values(st.id,target,upper(btrim(body->>'nozzle')),(body->>'rate')::bigint,(body->>'stock')::bigint,
        (body->>'capacity')::bigint);
  elsif op='price' and ar='OWNER' then
    update app_private.bunk_products p set rate_paise=(body->>'rate')::bigint
      where p.station_id=st.id and p.fuel_product_id=(body->>'productId')::uuid
      returning p.fuel_product_id into target;
    if not found then raise exception 'BUNK_PRODUCT_UNAVAILABLE'; end if;
  elsif op='policy' and ar='OWNER' then
    insert into public.app_settings(organization_id,station_id,setting_key,setting_value,is_protected,created_by,updated_by)
      values(st.organization_id,st.id,'bunk.manager_ceiling',to_jsonb(limit_paise),true,actor,actor)
      on conflict(organization_id,station_id,setting_key) do update
        set setting_value=excluded.setting_value,updated_by=actor returning id into target;
  elsif op='customer' and admin then
    if ar='MANAGER' and limit_paise>ceiling_paise then raise exception 'BUNK_MANAGER_LIMIT'; end if;
    select c.credit_account_id into target from public.create_customer_with_credit_account(
      st.id,split_part(customer_name,' ',1),coalesce(nullif(btrim(substr(customer_name,
      length(split_part(customer_name,' ',1))+1)),''),'-'),phone_number,
      p_display_name=>customer_name,p_credit_limit_paise=>limit_paise,p_default_annual_interest_rate=>0,
      p_request_id=>(body->>'key')::uuid) c;
    insert into public.interest_policies(organization_id,customer_id,annual_rate,grace_days,
      interest_enabled,effective_from,created_by,updated_by)
      select st.organization_id,ac.customer_id,0,0,false,business_day,actor,actor
      from public.credit_accounts ac where ac.id=target;
  elsif op='terms' and ar='OWNER' then
    select * into account from public.credit_accounts ac where ac.home_station_id=st.id and ac.id=(body->>'customerId')::uuid for update;
    if not found or rate is null or rate not between 0 and 1 or rate<>round(rate,4)
       or grace is null or due is null or limit_paise<app_private.bunk_reserved(account.id)+(
        select outstanding_principal_paise from app_private.calculate_credit_account_balance(account.id)
       ) then raise exception 'BUNK_INVALID_TERMS'; end if;
    target:=account.id;
    update public.customer_account_settings set credit_limit_paise=limit_paise,
      grace_days=grace,due_days=due,default_annual_interest_rate=rate,updated_by=actor
      where customer_id=account.customer_id;
    update public.interest_policies set effective_to=business_day+1,updated_by=actor
      where customer_id=account.customer_id and is_active and effective_from<=business_day
       and (effective_to is null or effective_to>business_day+1);
    update public.interest_policies set is_active=false,updated_by=actor
      where customer_id=account.customer_id and is_active and effective_from=business_day+1;
    insert into public.interest_policies(organization_id,customer_id,annual_rate,grace_days,
      interest_enabled,effective_from,created_by,updated_by)
      values(st.organization_id,account.customer_id,rate,grace,rate>0,business_day+1,actor,actor);
  elsif op='driver' and (admin or ar='CUSTOMER') then
    select * into account from public.credit_accounts ac where ac.home_station_id=st.id and ac.is_active
      and ac.id=(body->>'customerId')::uuid and (admin or ac.id=my_account);
    if not found then raise exception 'BUNK_ACCOUNT_UNAVAILABLE'; end if;
    if exists(select 1 from public.customer_drivers d where d.organization_id=st.organization_id and d.phone=phone_number)
       then raise exception 'BUNK_DUPLICATE_DRIVER'; end if;
    insert into public.customer_drivers(organization_id,customer_id,first_name,last_name,phone,created_by,updated_by)
      values(st.organization_id,account.customer_id,split_part(customer_name,' ',1),
        coalesce(nullif(btrim(substr(customer_name,length(split_part(customer_name,' ',1))+1)),''),'-'),phone_number,actor,actor)
      returning id into target;
    insert into public.driver_permissions(driver_id,customer_id,organization_id,created_by,updated_by,
      valid_from,transaction_limit_paise,daily_limit_paise)
      values(target,account.customer_id,st.organization_id,actor,actor,
        (statement_timestamp() at time zone 'UTC')::date,(body->>'transactionLimit')::bigint,(body->>'dailyLimit')::bigint);
  elsif op='toggle_driver' and (admin or ar='CUSTOMER') and activate is not null then
    update public.customer_drivers d set status=(case when activate then 'ACTIVE' else 'REVOKED' end)::public.driver_status,
      updated_by=actor from public.credit_accounts ac
      where ac.customer_id=d.customer_id and ac.home_station_id=st.id and d.id=(body->>'id')::uuid
        and (admin or ac.id=my_account) returning d.id into target;
    if not found then raise exception 'BUNK_DRIVER_UNAVAILABLE'; end if;
    if not activate then
      update public.qr_credentials set status='REVOKED',revoked_at=clock_timestamp()
        where status='ACTIVE' and driver_id=target;
      update app_private.bunk_requests set status='CANCELLED'
        where driver_id=target and status in ('PENDING','APPROVED');
    end if;
  elsif op='link' and admin and (requested_role in ('CUSTOMER','DRIVER')
    or (ar='OWNER' and requested_role in ('MANAGER','ATTENDANT'))) then
    select id into link_user from auth.users where phone in (phone_number,substr(phone_number,2))
      and phone_confirmed_at is not null and deleted_at is null and (banned_until is null or banned_until<=clock_timestamp())
      for update;
    if not found then raise exception 'BUNK_PHONE_NOT_VERIFIED'; end if;
    if exists(select 1 from public.organization_memberships where organization_id=st.organization_id and user_id=link_user)
      then raise exception 'BUNK_EXISTING_MEMBERSHIP'; end if;
    if requested_role='CUSTOMER' then
      update public.customers set auth_user_id=link_user,updated_by=actor where home_station_id=st.id
        and phone=phone_number and auth_user_id is null and status='ACTIVE'
        returning id,coalesce(display_name,first_name||' '||last_name) into target,customer_name;
    elsif requested_role='DRIVER' then
      update public.customer_drivers d set auth_user_id=link_user,updated_by=actor
        from public.credit_accounts a where d.customer_id=a.customer_id and a.home_station_id=st.id
        and d.phone=phone_number and d.auth_user_id is null and d.status='ACTIVE'
        returning d.id,d.first_name||' '||d.last_name into target,customer_name;
    else
      insert into public.station_memberships(organization_id,station_id,user_id,status,created_by,updated_by)
        values(st.organization_id,st.id,link_user,'ACTIVE',actor,actor) returning id into target;
    end if;
    if target is null then raise exception 'BUNK_LINK_UNAVAILABLE'; end if;
    insert into public.profiles(user_id,display_name,phone) values(link_user,coalesce(customer_name,requested_role::text),phone_number)
      on conflict(user_id) do nothing;
    insert into public.organization_memberships(organization_id,user_id,status,created_by,updated_by)
      values(st.organization_id,link_user,'ACTIVE',actor,actor);
    insert into public.role_assignments(organization_id,station_id,user_id,role,created_by)
      values(st.organization_id,case when requested_role in ('MANAGER','ATTENDANT') then st.id end,link_user,requested_role,actor);
  else
    raise exception 'BUNK_FORBIDDEN';
  end if;
  return target;
end;
$$;
revoke all on function app_private.bunk_manage(public.stations,public.app_role,uuid,text,jsonb,bigint,date)
  from public,anon,authenticated,service_role;
