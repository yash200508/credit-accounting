-- Disposable fixtures only. A customer book must never create day book activity.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(4);
do $book$
declare
  st uuid:='a1000000-0000-0000-0000-000000000001';
  owner_uid uuid:='10000000-0000-0000-0000-000000000001';
  manager_uid uuid:='10000000-0000-0000-0000-000000000003';
  person uuid:=gen_random_uuid();
  today date:=(statement_timestamp() at time zone 'Asia/Kolkata')::date;
  base jsonb:=jsonb_build_object('stationId',st);
  template jsonb;
  settled jsonb;
  opening jsonb;
  partial_book jsonb;
  doc jsonb;
  payload jsonb;
  bad jsonb;
  reviewed jsonb;
  result jsonb;
  previous_state jsonb;
  current_state jsonb;
  account uuid;
  pending uuid;
  linked uuid;
  archive jsonb;
begin
  -- Existing customers and stock at this station block the original station
  -- handover, but do not prevent migrating a new or unused customer account.
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  perform public.bunk('product',base||jsonb_build_object('name','Book test fuel','nozzle','T-1',
    'rate',10000,'stock',4000000,'capacity',5000000,'key',gen_random_uuid()));
  perform public.bunk('customer',base||jsonb_build_object('name','Book Transfer','phone','+919111223310',
    'limit',999999,'key',gen_random_uuid()));
  select a.id into strict account from public.credit_accounts a join public.customers c on a.customer_id=c.id
    where a.home_station_id=st and c.phone='+919111223310';
  previous_state:=public.bunk('state',base);
  template:=jsonb_build_object('limitPaise',300000,'graceDays',1,'rateBps',3650,'dueDays',2,
    'mode','recorded','phone','','principalPaise',0,'interestPaise',0,'bookRef','Book A');
  settled:=template||jsonb_build_object('legacyId',501,'scope','full','name','Book Settled',
    'history',jsonb_build_array(
       jsonb_build_object('day',today-2,'kind','CREDIT','paise',50000,'ref','F1'),
       jsonb_build_object('day',today-1,'kind','PAYMENT','paise',50000,'ref','F2')));
  opening:=template||jsonb_build_object('legacyId',502,'scope','opening','name','Book Transfer',
    'customerId',account,'phone','+919111223310','openingDay',today-10,'openingPrincipalPaise',200000,
    'openingInterestPaise',800,'principalPaise',200000,'interestPaise',800,'history','[]'::jsonb);
  -- Opening interest 500 + daily interest 200 + 80 + 40 - 100 paid - 200 waived = 520.
  partial_book:=template||jsonb_build_object('legacyId',503,'scope','partial','name','Book Partial',
    'mode','calculate','openingDay',today-5,'openingPrincipalPaise',100000,'openingInterestPaise',500,
    'principalPaise',80000,'interestPaise',520,'history',jsonb_build_array(
       jsonb_build_object('day',today-2,'kind','PAYMENT','paise',20000,'ref','P1'),
       jsonb_build_object('day',today-2,'kind','INTEREST_PAYMENT','paise',100,'ref','P1'),
       jsonb_build_object('day',today-2,'kind','WAIVER','paise',200,'ref','P2'),
       jsonb_build_object('day',today-1,'kind','RATE','paise',1825,'ref','P3')));
  doc:=jsonb_build_object('bookRef','Bundle A','cutover',today,'accounts',jsonb_build_array(settled,opening,partial_book));
  payload:=base||jsonb_build_object('book',doc,'key',gen_random_uuid(),'confirm','Fixture A North');
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000004',true);
  begin perform public.bunk('credit_book_review',payload); raise exception 'Attendant accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise;end if;end;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
  begin perform public.bunk('credit_book_review',payload); raise exception 'Other organization accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',manager_uid::text,true);
  reviewed:=public.bunk('credit_book_review',payload);
  if not (reviewed @> '{"matched":true,"principal":280000,"interest":1320,"accounts":3}')
    or (reviewed#>>'{checks,2,interest}')::bigint<>520 then raise exception 'Unexpected totals %',reviewed; end if;
  payload:=payload||jsonb_build_object('review',reviewed->>'review');
  begin perform public.bunk('credit_book_commit',payload); raise exception 'Manager posted';
  exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  begin perform public.bunk('credit_book_commit',payload); raise exception 'Missing owner review';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_REVIEW' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,cashPaise}','0')); raise exception 'Station cash accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_INPUT' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,1,name}','"Wrong customer"')); raise exception 'Incorrect customer';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_ACCOUNT' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,2,legacyId}','502')); raise exception 'Duplicate account';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_DUPLICATE' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,1,mode}','"calculate"')); raise exception 'Opening interest recalculated';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_SCOPE' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,2,openingDay}',to_jsonb(today-1))); raise exception 'Unordered date accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_DAY' then raise;end if;end;
  begin perform public.bunk('credit_book_review',jsonb_set(payload,'{book,accounts,2,history,2,paise}','9999')); raise exception 'Excess waiver accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_OVERPAYMENT' then raise;end if;end;
  bad:=jsonb_set(payload,'{book,accounts,2,interestPaise}','519');
  reviewed:=public.bunk('credit_book_review',bad);
  if reviewed->>'matched'<>'false' then raise exception 'Incorrect interest matched'; end if;
  begin perform public.bunk('credit_book_commit',bad||jsonb_build_object('review',reviewed->>'review')); raise exception 'Mismatch posted';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_REVIEW' then raise;end if;end;
  reviewed:=public.bunk('credit_book_review',payload);
  payload:=payload||jsonb_build_object('review',reviewed->>'review');
  begin perform public.bunk('credit_book_commit',jsonb_set(payload,'{book,bookRef}','"Changed"')); raise exception 'Book substitution';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_REVIEW' then raise;end if;end;
  if exists(select from app_private.bunk_credit_books) or exists(select from public.customers where display_name='Book Settled')
    then raise exception 'Review or failed commit wrote records'; end if;
  result:=public.bunk('credit_book_commit',payload);
  if result is distinct from public.bunk('credit_book_commit',payload)
     or result->>'posted'<>'true' then raise exception 'Unsafe replay'; end if;
  begin perform public.bunk('credit_book_commit',jsonb_set(payload,'{book,bookRef}','"Changed"')); raise exception 'Key reused';
  exception when raise_exception then if sqlerrm<>'BUNK_KEY_CONFLICT' then raise;end if;end;
  begin perform public.bunk('credit_book_commit',payload||jsonb_build_object('key',gen_random_uuid())); raise exception 'Duplicate post';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_DUPLICATE' then raise;end if;end;
  current_state:=public.bunk('state',base);
  if current_state?'bookOpening'
    or (current_state->'daily') is distinct from previous_state->'daily'
    or (current_state->'products') is distinct from previous_state->'products'
    or (current_state->'suppliers') is distinct from previous_state->'suppliers'
    or exists(select from app_private.bunk_paper_register)
    or exists(select from app_private.bunk_journal)
    or (select count(*) from jsonb_array_elements(current_state->'customers') c
        where (c->>'paperHistory')::boolean)<>3
    then raise exception 'Operational totals changed or missing archives'; end if;
  select account_id into strict linked from app_private.bunk_opening_accounts where station_id=st and legacy_id=503;
  if not exists(select from jsonb_array_elements(current_state->'customers') c where c->>'id'=linked::text
      and c->>'phone'='' and c->>'principal'='80000' and c->>'interest'='520' and c->>'daysLate'='3')
      or (select count(*) from public.customers where phone='+919111223310')<>1
      or not (public.bunk_statement(st,account,'all') @> '{"closingP":200000,"closingI":800,"count":2}')
      or not (public.bunk_paper_archive(st,account) @>
         '{"closingP":200000,"closingI":800,"rows":[{"kind":"OPENING_PRINCIPAL"},{"kind":"OPENING_INTEREST"}]}')
      or not (public.bunk_statement(st,linked,'all') @> '{"closingP":80000,"closingI":520}') then
    raise exception 'Incorrect posted balances or identity';
  end if;
  archive:=public.bunk_paper_archive(st,linked);
  if not archive @> '{"closingP":80000,"closingI":520,"rows":[{"kind":"WAIVER","i":-200},{"kind":"INTEREST_PAYMENT","i":-100}]}'
    then raise exception 'Missing waiver or interest collection'; end if;
  perform set_config('request.jwt.claim.sub',manager_uid::text,true);
  begin perform public.bunk_paper_archive(st,linked); raise exception 'Manager saw original pages';
  exception when raise_exception then if sqlerrm<>'BUNK_NO_ACCESS' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  insert into auth.users(id,phone,phone_confirmed_at) values(person,'919111223311',now());
  perform public.bunk_link_paper_phone(base||jsonb_build_object('phone','+919111223311','customerId',linked,'key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub',person::text,true);
  if (public.bunk_paper_archive(st,linked)->'rows') is distinct from archive->'rows' then raise exception 'Customer history mismatch'; end if;
  begin perform public.bunk_paper_archive(st,account); raise exception 'Customer read another book';
  exception when raise_exception then if sqlerrm<>'BUNK_NO_ACCESS' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  perform public.bunk('repay',base||jsonb_build_object('customerId',linked,'method','CASH','principal',10000,'interest',100,'key',gen_random_uuid()));
  if public.bunk_paper_archive(st,linked) is distinct from archive
     or not (public.bunk_statement(st,linked,'all') @> '{"closingP":70000,"closingI":420}')
    then raise exception 'Repayment changed archive'; end if;
  -- A second, independent customer can be brought in after billing has started.
  bad:=jsonb_set(payload,'{book,accounts}',jsonb_build_array(opening||'{"legacyId":504}'));
  begin perform public.bunk('credit_book_review',bad); raise exception 'Used account reimported';
  exception when raise_exception then if sqlerrm<>'BUNK_CREDIT_BOOK_USED' then raise;end if;end;
  bad:=jsonb_set(bad,'{book,accounts}',jsonb_build_array((opening-'customerId')||
    '{"legacyId":504,"phone":"","name":"Later customer","principalPaise":0,"openingPrincipalPaise":0,"interestPaise":0,"openingInterestPaise":0}'))
    ||jsonb_build_object('key',gen_random_uuid());
  reviewed:=public.bunk('credit_book_review',bad);
  perform public.bunk('credit_book_commit',bad||jsonb_build_object('review',reviewed->>'review'));
  select account_id into strict pending from app_private.bunk_opening_accounts where station_id=st and legacy_id=504;
  if not public.bunk_paper_archive(st,pending) @> '{"count":1,"closingP":0,"closingI":0}' then
    raise exception 'Zero balance opening lost';
  end if;
end;
$book$;
set constraints all immediate;
select is((select count(*) from app_private.bunk_credit_books),2::bigint,'Two independent books, no station restart');
select is((select count(*) from app_private.bunk_opening_accounts),4::bigint,'Three scopes and zero opening preserved');
select ok(not has_table_privilege('authenticated','app_private.bunk_credit_books','SELECT'),'No direct batch reads');
select ok(not has_function_privilege('authenticated','app_private.post_opening_account(public.stations,uuid,date,uuid,jsonb,boolean)','EXECUTE'),'No bypass of owner review');
select * from finish();
rollback;
