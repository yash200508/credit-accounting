-- Run as PostgREST would, including deferred constraint evaluation on commit.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(3);
do $fixture$
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  perform public.bunk('customer',jsonb_build_object('stationId','a1000000-0000-0000-0000-000000000001',
    'name','Previous customer','phone','+919111222400','limit',300000,'key',gen_random_uuid()));
  update public.customers set address='Previous Road' where phone='+919111222400';
end;
$fixture$;
set local role authenticated;
do $books$
declare
  st uuid:='a1000000-0000-0000-0000-000000000001';
  owner_uid uuid:='10000000-0000-0000-0000-000000000001';
  manager_uid uuid:='10000000-0000-0000-0000-000000000003';
  today date:=(statement_timestamp() at time zone 'Asia/Kolkata')::date;
  base jsonb:=jsonb_build_object('stationId',st);
  opening jsonb;
  legacy jsonb;
  payload jsonb;
  bad jsonb;
  reviewed jsonb;
  response jsonb;
  account uuid;
  role_num integer;
begin
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  opening:=jsonb_build_object('legacyId',2,'autoId',true,'scope','opening','name','River Farm',
    'address','16 North Road','phone','','limitPaise',300000,'graceDays',1,'rateBps',3650,'dueDays',2,
    'mode','recorded','bookRef','Book A','openingDay',today-10,'openingPrincipalPaise',200000,
    'openingInterestPaise',800,'principalPaise',200000,'interestPaise',800,'history','[]'::jsonb);
  legacy:=(opening-array['autoId','address'])||'{"legacyId":1,"name":"Older customer"}';
  payload:=base||jsonb_build_object('book',jsonb_build_object('bookRef','Transfer','cutover',today,
    'accounts',jsonb_build_array(opening,legacy)),'key',gen_random_uuid(),'confirm','Fixture A North');
  reviewed:=public.bunk('credit_book_review',payload);
  payload:=payload||jsonb_build_object('review',reviewed->>'review');
  response:=public.bunk('credit_book_commit',payload);
  if response is distinct from public.bunk('credit_book_commit',payload) then raise exception 'Unsafe retry'; end if;
  payload:=jsonb_set(payload,'{book,accounts}',jsonb_build_array(opening||'{"legacyId":1}'))
    ||jsonb_build_object('key',gen_random_uuid());
  bad:=jsonb_set(jsonb_set(payload,'{book,accounts,0,name}','" river  FARM "'),'{book,accounts,0,address}','"16  NORTH Road "');
  begin perform public.bunk('credit_book_review',bad); raise exception 'Repeated customer';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_DUPLICATE' then raise;end if;end;
  begin perform public.bunk('credit_book_review',bad||'{"stationId":"a1000000-0000-0000-0000-000000000002"}'); raise exception 'Repeated customer across stations';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_DUPLICATE' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,0,address}','""')); raise exception 'No contact';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_INPUT' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,0,address}',to_jsonb(repeat('a',501)))); raise exception 'Long address';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_INPUT' then raise;end if;end;
  payload:=jsonb_set(payload,'{book,accounts,0,address}','"17 North Road"');
  reviewed:=public.bunk('credit_book_review',payload);
  if reviewed#>>'{checks,0,legacyId}' is distinct from '1' then raise exception 'Draft reference changed'; end if;
  payload:=payload||jsonb_build_object('review',reviewed->>'review');
  begin perform public.bunk('credit_book_commit',jsonb_set(payload,'{book,accounts,0,address}','"18 North Road"')); raise exception 'Address substitution';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_REVIEW' then raise;end if;end;
  response:=public.bunk('credit_book_commit',payload);
  if not public.bunk('state',base) @> '{"customers":[{"address":"17 North Road","phone":""}]}' then
    raise exception 'Owner cannot see address or pending phone exposed'; end if;
  perform set_config('request.jwt.claim.sub',manager_uid::text,true);
  if not public.bunk('state',base) @> '{"customers":[{"address":"16 North Road"}]}' then
    raise exception 'Manager cannot see address'; end if;
  for role_num in 4..6 loop
    perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-00000000000'||role_num,true);
    if exists(select from jsonb_array_elements(public.bunk('state',base)->'customers') c where c?'address') then
      raise exception 'Address visible in non-staff state'; end if;
  end loop;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  select (c->>'id')::uuid into strict account from jsonb_array_elements(public.bunk('state',base)->'customers') c
    where c->>'phone'='+919111222400';
  payload:=jsonb_set(payload,'{book,accounts}',jsonb_build_array((opening-'address')||jsonb_build_object(
    'name','Previous customer','phone','+919111222400','customerId',account)))||jsonb_build_object('key',gen_random_uuid());
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,0,address}','"Replacement Road"')); raise exception 'Overwrote existing address';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_ACCOUNT' then raise;end if;end;
  begin perform public.bunk('credit_book_review',payload#-'{book,accounts,0,customerId}'); raise exception 'Implicitly matched existing phone';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_DUPLICATE' then raise;end if;end;
  reviewed:=public.bunk('credit_book_review',payload);
  perform public.bunk('credit_book_commit',payload||jsonb_build_object('review',reviewed->>'review'));
  if not public.bunk('state',base) @> '{"customers":[{"address":"Previous Road","phone":"+919111222400","principal":200000}]}' then
    raise exception 'Existing registration lost'; end if;
  set constraints all immediate;
end;
$books$;
set constraints all immediate;
reset role;
select is((select count(*) from app_private.bunk_opening_accounts),4::bigint,'Stable IDs for repeated drafts');
select ok(not has_function_privilege('authenticated','app_private.check_opening_interest()','EXECUTE'),'Trigger-only reconciliation');
select ok(not has_table_privilege('authenticated','app_private.bunk_credit_books','SELECT'),'Credit books remain private');
select * from finish();
rollback;
