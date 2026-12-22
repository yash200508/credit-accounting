begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(15);

-- Synthetic ledger with a carried balance, and more than one page in the
-- current station month. The station's local calendar determines cutoff.
do $fixture$
declare
  a public.credit_accounts;
  st public.stations;
  actor uuid:='10000000-0000-0000-0000-000000000001';
  tx uuid;
  stamp timestamptz;
begin
  select * into strict a from public.credit_accounts where id='a3000000-0000-0000-0000-000000000001';
  select * into strict st from public.stations where id=a.home_station_id;
  for n in 0..501 loop
    tx:=gen_random_uuid();
    stamp:=(date_trunc('month',statement_timestamp() at time zone st.time_zone_name)
      + (n-1)*interval '1 microsecond') at time zone st.time_zone_name;
    insert into public.ledger_transactions(id,organization_id,station_id,credit_account_id,
      customer_id,transaction_type,status,amount_paise,created_by,occurred_at)
    values(tx,a.organization_id,st.id,a.id,a.customer_id,'PRINCIPAL_INCREASE','POSTED',100,actor,stamp);
    insert into app_private.bunk_adjustments(transaction_id,station_id,account_id,created_by,
      reason,principal_before,principal_after)
    values(tx,st.id,a.id,actor,'Statement fixture',n*100,(n+1)*100);
    insert into public.ledger_entries(organization_id,transaction_id,account_code,direction,amount_paise)
    values (a.organization_id,tx,'CUSTOMER_ACCOUNTS_RECEIVABLE','DEBIT',100),
           (a.organization_id,tx,'PRINCIPAL_ADJUSTMENT','CREDIT',100);
  end loop;
end;
$fixture$;
set constraints all immediate;
set constraints all deferred;

create function pg_temp.denied(person text,account_id uuid,period text,expected text)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
  perform set_config('request.jwt.claim.sub',person,true);
  if period='paper' then
    perform public.bunk_paper_archive('a1000000-0000-0000-0000-000000000001',account_id,0);
  else
    perform public.bunk_statement('a1000000-0000-0000-0000-000000000001',account_id,period,0);
  end if;
  return false;
exception when raise_exception then return sqlerrm=expected;
end;
$$;

select ok(not has_function_privilege('anon','public.bunk_statement(uuid,uuid,text,integer)','EXECUTE'),'No anonymous statements');
select ok(not has_function_privilege('anon','public.bunk_paper_archive(uuid,uuid,integer)','EXECUTE'),'No anonymous archives');
set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',true);
select set_config('bunk.test_account','a3000000-0000-0000-0000-000000000001',true);
select set_config('bunk.test_station','a1000000-0000-0000-0000-000000000001',true);
create temp table sample_statement as
  select public.bunk_statement(current_setting('bunk.test_station')::uuid,
    current_setting('bunk.test_account')::uuid) as page;
reset role;
select ok((select page @> '{"count":501,"version":502,"openingP":100,"openingI":0,"closingP":50200,"closingI":0}'
  from sample_statement),'Carries last month forward and includes the whole current month');
select ok((select jsonb_array_length(page->'rows')=500 from sample_statement),'First page includes 500 postings');
select ok((select page#>>'{rows,0,kind}'='PRINCIPAL_INCREASE' and page#>>'{rows,0,reason}'='Statement fixture'
  from sample_statement),'Adjustment includes the signed principal and reason');
select ok((select jsonb_array_length(public.bunk_statement(current_setting('bunk.test_station')::uuid,
  current_setting('bunk.test_account')::uuid,page->>'month',500)->'rows')=1 from sample_statement),
  'Second page contains the final posting');
select ok(public.bunk_statement(current_setting('bunk.test_station')::uuid,
  current_setting('bunk.test_account')::uuid,'all') @> '{"count":502,"openingP":0,"closingP":50200}',
  'Full ledger includes every posting');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000005','a3000000-0000-0000-0000-000000000002','all','BUNK_NO_ACCESS'),
  'Customer cannot request a different account');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000006',current_setting('bunk.test_account')::uuid,'all','BUNK_NO_ACCESS'),
  'Driver cannot request the customer ledger');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000004',current_setting('bunk.test_account')::uuid,'all','BUNK_NO_ACCESS'),
  'Attendant cannot request the customer ledger');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000002',current_setting('bunk.test_account')::uuid,'all','BUNK_NO_ACCESS'),
  'Owner in another organization cannot request the ledger');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000005',current_setting('bunk.test_account')::uuid,'2026-13','BUNK_INVALID_STATEMENT'),
  'Invalid month rejected');
select ok(pg_temp.denied('10000000-0000-0000-0000-000000000003',current_setting('bunk.test_account')::uuid,'paper','BUNK_NO_ACCESS'),
  'Station managers cannot read the paper archive');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
select ok(public.bunk_statement(current_setting('bunk.test_station')::uuid,
  current_setting('bunk.test_account')::uuid,'all') @> '{"closingP":50200}','Station manager can retrieve the account');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select ok(public.bunk_statement(current_setting('bunk.test_station')::uuid,
  current_setting('bunk.test_account')::uuid,'all') @> '{"closingP":50200}','Organization owner can retrieve the account');
reset role;
select * from finish();
rollback;
