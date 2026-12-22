-- Constraint triggers run at transaction end, after PostgREST has returned
-- to the authenticated role. Only this trigger can inspect private opening
-- details. Clients retain no direct access to the function or its base tables.
alter function app_private.check_opening_interest() security definer;
alter function app_private.check_opening_interest() set search_path='';
revoke all on function app_private.check_opening_interest() from public,anon,authenticated,service_role;

-- Handwritten ledgers use names and contact details. A draft's numeric reference
-- is local to that draft. Only the accounting archive needs a station-wide number.
create function app_private.book_identity_text(v text) returns text
language sql immutable set search_path='' as $$
  select lower(btrim(regexp_replace(coalesce(v,''),'[[:space:]]+',' ','g')));
$$;
revoke all on function app_private.book_identity_text(text) from public,anon,authenticated,service_role;

create or replace function app_private.bunk_credit_book(op text, body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  st public.stations;
  actor uuid:=auth.uid();
  doc jsonb:=body->'book';
  posting boolean:=op='credit_book_commit';
  request_key uuid;
  saved app_private.bunk_commands;
  command_hash bytea;
  review_digest text;
  versions jsonb[]:='{}';
  version jsonb;
  customer uuid;
  recorded_address text;
  item_address text;
  addresses text[]:='{}';
  name_key text;
  address_key text;
  identity_key text;
  identities text[]:='{}';
  automatic boolean;
  next_number bigint:=1;
  reserved text[];
  normalized jsonb[]:='{}';
  batch uuid;
  cutoff date;
  item jsonb;
  acct uuid;
  balance jsonb;
  reports jsonb[]:='{}';
  replays jsonb[]:='{}';
  seq integer:=0;
  matched boolean:=true;
  principal bigint:=0;
  interest bigint:=0;
  row_count integer:=0;
  summary jsonb;
begin
  if actor is null or op is null or op not in ('credit_book_review','credit_book_commit') then
    raise exception 'BUNK_FORBIDDEN';
  end if;
  select s.* into st from public.stations s
    where s.id=(body->>'stationId')::uuid and s.is_active
      and (app_private.is_organization_owner(s.organization_id)
          or (not posting and app_private.is_station_manager(s.id)));
  if not found then raise exception 'BUNK_FORBIDDEN'; end if;
  if jsonb_typeof(doc) is distinct from 'object' or octet_length(doc::text)>5000000
     or (doc-array['bookRef','cutover','accounts'])<>'{}'::jsonb
     or jsonb_typeof(doc->'bookRef') is distinct from 'string'
     or length(btrim(doc->>'bookRef')) not between 1 and 120 or doc->>'bookRef' ~ '[[:cntrl:]]'
     or jsonb_typeof(doc->'accounts') is distinct from 'array'
     or jsonb_array_length(doc->'accounts') not between 1 and 1000 then
    raise exception 'BUNK_PAPER_INPUT';
  end if;
  if posting then
    request_key:=(body->>'key')::uuid;
    if request_key is null then raise exception 'BUNK_KEY_REQUIRED'; end if;
    command_hash:=sha256(convert_to(body::text,'UTF8'));
    -- Use the same station lock order as ordinary station commands. Serialize
    -- registration with changes to permissions, limits and customer requests.
    perform pg_advisory_xact_lock(hashtextextended(st.id::text,124));
    -- Phone uniqueness spans the organization. Also serialize address-only
    -- customer imports at sibling stations, where pending phones are synthetic.
    perform pg_advisory_xact_lock(hashtextextended(st.organization_id::text,125));
    select s.* into st from public.stations s
      join public.organizations o on o.id=s.organization_id and o.is_active
      join public.organization_memberships m on m.organization_id=o.id
        and m.user_id=actor and m.status='ACTIVE'
      join public.role_assignments r on r.organization_id=o.id
        and r.user_id=m.user_id and r.role='OWNER'
      where s.id=(body->>'stationId')::uuid and s.is_active
        and app_private.is_organization_owner(s.organization_id)
      for update of s for share of o,m,r;
    if not found then raise exception 'BUNK_FORBIDDEN'; end if;
    select * into saved from app_private.bunk_commands c
      where c.station_id=st.id and c.key=request_key;
    if found then
      if saved.actor<>actor or saved.action<>op or saved.digest<>command_hash or not saved.complete
        then raise exception 'BUNK_KEY_CONFLICT'; end if;
      select b.summary into strict summary from app_private.bunk_credit_books b
        where b.station_id=st.id and b.batch_id=saved.result_id;
      return summary;
    end if;
    if body->>'confirm' is distinct from st.display_name then raise exception 'BUNK_CREDIT_BOOK_REVIEW'; end if;
  end if;

  cutoff:=(statement_timestamp() at time zone st.time_zone_name)::date;
  if doc->>'cutover' is distinct from cutoff::text or
     (clock_timestamp() at time zone st.time_zone_name)::date<>cutoff then raise exception 'BUNK_PAPER_DAY'; end if;
  if exists(select from jsonb_array_elements(doc->'accounts') v group by v->>'legacyId' having count(*)>1)
     or exists(select from jsonb_array_elements(doc->'accounts') v where v->>'phone'<>''
               group by v->>'phone' having count(*)>1)
     or exists(select from jsonb_array_elements(doc->'accounts') v where v->>'customerId'<>''
               group by v->>'customerId' having count(*)>1)
    then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE'; end if;

  select array(select v->>'legacyId' from jsonb_array_elements(doc->'accounts') v
               where v->'autoId' is distinct from 'true'::jsonb) into reserved;
  for item in select value from jsonb_array_elements(doc->'accounts') loop
    if (item?'autoId' and jsonb_typeof(item->'autoId') is distinct from 'boolean')
       or (item?'address' and jsonb_typeof(item->'address') is distinct from 'string')
       or length(item->>'address')>500 or item->>'address' ~ '[[:cntrl:]]' then
      raise exception 'BUNK_PAPER_INPUT';
    end if;
    automatic:=coalesce((item->>'autoId')::boolean,false);
    item_address:=nullif(btrim(item->>'address'),'');
    item:=item-array['address','autoId'];
    -- Validate the original draft reference and report it back unchanged.
    balance:=app_private.replay_register(item,cutoff,true);
    acct:=nullif(item->>'customerId','')::uuid;
    customer:=null;
    recorded_address:=null;
    if automatic and acct is null and item->>'phone'='' and item_address is null then
      raise exception 'BUNK_PAPER_INPUT';
    end if;
    if (not automatic and exists(select from app_private.bunk_opening_accounts o where o.station_id=st.id
            and o.legacy_id=(item->>'legacyId')::bigint))
       or exists(select from public.customer_drivers d
            where d.organization_id=st.organization_id and d.phone=item->>'phone')
       or (acct is null and exists(select from public.customers c
            where c.organization_id=st.organization_id and c.phone=item->>'phone'))
      then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE'; end if;
    if acct is not null then
      if posting then
        perform 1 from public.credit_accounts a
          join public.customers c on c.id=a.customer_id
          join public.customer_account_settings cs on cs.customer_id=c.id
          where a.id=acct and a.home_station_id=st.id and a.organization_id=st.organization_id
          for update of a,c,cs;
      end if;
      select jsonb_build_array(a.id,c.auth_user_id,to_jsonb(cs),c.address),c.id,c.address
        into version,customer,recorded_address
        from public.credit_accounts a
        join public.customers c on c.id=a.customer_id and c.home_station_id=st.id
        join public.customer_account_settings cs on cs.customer_id=c.id
        where a.id=acct and a.home_station_id=st.id and a.organization_id=st.organization_id
          and a.is_active and c.status='ACTIVE'
          and coalesce(c.display_name,c.first_name||' '||c.last_name)=item->>'name'
          and (case when c.phone like 'pending:%' then '' else c.phone end)=item->>'phone'
          and (item_address is null or c.address is null or
            app_private.book_identity_text(c.address)=app_private.book_identity_text(item_address));
      if not found then raise exception 'BUNK_CREDIT_BOOK_ACCOUNT'; end if;
      versions:=array_append(versions,version);
      if exists(select from app_private.bunk_opening_accounts o where o.account_id=acct)
         or exists(select from public.ledger_transactions t where t.credit_account_id=acct)
         or exists(select from public.interest_accruals i where i.credit_account_id=acct)
         or exists(select from app_private.bunk_requests r where r.credit_account_id=acct)
        then raise exception 'BUNK_CREDIT_BOOK_USED'; end if;
    end if;
    name_key:=app_private.book_identity_text(item->>'name');
    address_key:=app_private.book_identity_text(coalesce(recorded_address,item_address));
    -- A name alone can refer to several people. With no address, the phone
    -- check above is authoritative. Legacy files may lack both contact fields.
    if address_key<>'' then
      identity_key:=jsonb_build_array(name_key,address_key)::text;
      if identity_key=any(identities) or exists(
          select from public.customers c
          where c.organization_id=st.organization_id and c.id is distinct from customer
            and app_private.book_identity_text(coalesce(c.display_name,c.first_name||' '||c.last_name))=name_key
            and app_private.book_identity_text(c.address)=address_key)
        then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE'; end if;
      identities:=array_append(identities,identity_key);
    end if;
    matched:=matched and (balance->>'matched')::boolean;
    principal:=principal+(balance->>'principal')::bigint;
    interest:=interest+(balance->>'interest')::bigint;
    row_count:=row_count+jsonb_array_length(balance->'lines');
    reports:=array_append(reports,(balance-'lines'-'lots')||jsonb_build_object('legacyId',item->'legacyId'));
    if posting then
      -- Allocate under the station lock, skipping both posted references and
      -- genuine legacy numbers elsewhere in this same batch.
      if automatic then
        while next_number::text=any(reserved) or exists(
          select from app_private.bunk_opening_accounts o
          where o.station_id=st.id and o.legacy_id=next_number) loop
          next_number:=next_number+1;
        end loop;
        if next_number>999999999 then raise exception 'BUNK_PAPER_INPUT'; end if;
        item:=jsonb_set(item,'{legacyId}',to_jsonb(next_number));
        next_number:=next_number+1;
      end if;
      normalized:=array_append(normalized,item);
      addresses:=array_append(addresses,item_address);
      replays:=array_append(replays,balance);
    end if;
  end loop;
  -- Review is read-only. Bind the result to this user and the current account
  -- settings; a manager's prepared draft needs its own fresh owner review.
  review_digest:=encode(sha256(convert_to(jsonb_build_array(
    'credit-book-v1',st.id,actor,doc,to_jsonb(versions),to_jsonb(reports))::text,'UTF8')),'hex');
  summary:=jsonb_build_object('accounts',cardinality(reports),'count',row_count,
    'principal',principal,'interest',interest,'day',cutoff,'bookRef',doc->>'bookRef');
  if not posting then
    return summary||jsonb_build_object('matched',matched,'checks',to_jsonb(reports),'review',review_digest);
  end if;
  if matched is not true or body->>'review' is distinct from review_digest then
    raise exception 'BUNK_CREDIT_BOOK_REVIEW';
  end if;
  insert into app_private.bunk_commands(station_id,key,actor,action,digest)
    values(st.id,request_key,actor,op,command_hash);
  -- The review and retry hashes above bind the original submitted document,
  -- including address. The immutable financial archive retains its prior
  -- schema and the resolved number used for reconciliation and recovery.
  doc:=jsonb_set(doc,'{accounts}',to_jsonb(normalized));
  batch:=gen_random_uuid();
  summary:=summary||jsonb_build_object('posted',true,'batch',batch);
  insert into app_private.bunk_credit_books(batch_id,station_id,owner_id,cutover,digest,book,summary)
    values(batch,st.id,actor,cutoff,sha256(convert_to(doc::text,'UTF8')),doc,summary);
  for item in select value from jsonb_array_elements(doc->'accounts') loop
    seq:=seq+1;
    balance:=replays[seq];
    acct:=app_private.post_opening_account(st,actor,cutoff,batch,
      (item-'history')||jsonb_build_object('rateBps',balance->'rateBps','lots',balance->'lots'),true);
    if addresses[seq] is not null then
      update public.customers c set address=addresses[seq],updated_by=actor
        from public.credit_accounts a where a.id=acct and a.customer_id=c.id
          and c.home_station_id=st.id and c.organization_id=st.organization_id and c.address is null;
    end if;
    insert into app_private.bunk_paper_lines(station_id,account_id,seq,business_date,kind,principal_delta,interest_delta,reference)
      select st.id,acct,n,(v->>'day')::date,v->>'kind',(v->>'p')::bigint,(v->>'i')::bigint,v->>'ref'
      from jsonb_array_elements(balance->'lines') with ordinality as lines(v,n);
    if not exists(select from app_private.bunk_paper_lines l where l.account_id=acct
          having sum(l.principal_delta)=(balance->>'principal')::bigint
             and sum(l.interest_delta)=(balance->>'interest')::bigint)
      then raise exception 'OPENING_RECONCILIATION_FAILED'; end if;
  end loop;
  update app_private.bunk_commands set complete=true,result_id=batch
    where station_id=st.id and key=request_key;
  return summary;
exception when unique_violation then raise exception 'BUNK_CREDIT_BOOK_DUPLICATE';
end;
$$;
revoke all on function app_private.bunk_credit_book(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_credit_book(text,jsonb) to authenticated;

-- Individual archives are discoverable even with no station-wide handover.
create or replace function app_private.bunk_state(st public.stations, ar public.app_role, my_account uuid,
  my_driver uuid, ceiling_paise bigint, before_time timestamptz)
returns jsonb language plpgsql stable set search_path='' as $$
declare
  data jsonb:=app_private.bunk_state_before_register(st,ar,my_account,my_driver,ceiling_paise,before_time);
  header jsonb;
  suppliers jsonb;
begin
  select summary into header from app_private.bunk_paper_register where station_id=st.id;
  if header is not null and ar in ('OWNER','MANAGER') then
    select coalesce(jsonb_agg(x order by x.name),'[]') into suppliers from (
      select min(label) as name,sum(amount) as due from (
        select v->>'name' as label,(v->>'due')::bigint as amount from jsonb_array_elements(data->'suppliers') v
        union all
        select btrim(v->>'name'),(v->>'paise')::bigint from app_private.bunk_paper_register r
          cross join lateral jsonb_array_elements(r.register->'suppliers') v where r.station_id=st.id
      ) t group by lower(label)
    ) x;
    data:=data||jsonb_build_object('suppliers',suppliers);
  end if;
  if header is not null and ar='OWNER' then data:=data||jsonb_build_object('bookOpening',header); end if;
  if ar in ('OWNER','MANAGER','CUSTOMER') then
    data:=jsonb_set(data,'{customers}',(select coalesce(jsonb_agg(item||jsonb_build_object(
      'phone',case when item->>'phone' like 'pending:%' then '' else item->>'phone' end,
      'paperHistory',ar<>'MANAGER' and
      exists(select from app_private.bunk_paper_lines l where l.station_id=st.id and l.account_id=(item->>'id')::uuid))
      || case when ar in ('OWNER','MANAGER') then jsonb_build_object('address',coalesce(c.address,''))
              else '{}'::jsonb end
      order by ord),'[]') from jsonb_array_elements(data->'customers') with ordinality as t(item,ord)
      left join public.credit_accounts a on a.id=(item->>'id')::uuid and a.home_station_id=st.id
      left join public.customers c on c.id=a.customer_id and c.home_station_id=st.id
        and c.organization_id=st.organization_id));
  end if;
  return data;
end;
$$;
revoke all on function app_private.bunk_state(public.stations,public.app_role,uuid,uuid,bigint,timestamptz)
  from public,anon,authenticated,service_role;
