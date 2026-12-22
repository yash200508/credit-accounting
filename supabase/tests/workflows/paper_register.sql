-- Paper cutover runs exclusively in a rollback-only synthetic station.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(3);
do $paper$
declare
  owner_uid uuid:='10000000-0000-0000-0000-000000000001';
  person uuid:=gen_random_uuid();
  st uuid:=gen_random_uuid();
  today date:=(now() at time zone 'Asia/Kolkata')::date;
  phone text:='+15550228811';
  item jsonb;
  doc jsonb;
  payload jsonb;
  review jsonb;
  result jsonb;
  s jsonb;
  linked uuid;
  terms jsonb;
  form jsonb;
  base jsonb:=jsonb_build_object('stationId',st);
begin
  insert into public.stations(id,organization_id,station_code,display_name,time_zone_name,created_by,updated_by)
    values(st,'a0000000-0000-0000-0000-000000000001','PAPER-ONLY','Paper fixture','Asia/Kolkata',owner_uid,owner_uid);
  insert into auth.users(id,phone,phone_confirmed_at) values(person,substr(phone,2),null);
  -- 100000 paise for two days, 50000 for two days at 36.50%, one grace day.
  item:=jsonb_build_object('legacyId',1,'bookRef','Book A page 5','name','Fixture Paper','phone',phone,'limitPaise',200000,
    'dueDays',2,'graceDays',1,'rateBps',3650,'principalPaise',50000,'interestPaise',300,'mode','calculate',
    'history',jsonb_build_array(jsonb_build_object('day',today-5,'ref','A.5.1','kind','CREDIT','paise',100000),
        jsonb_build_object('day',today-2,'ref','A.5.2','kind','PAYMENT','paise',50000)));
  doc:=jsonb_build_object('cutover',today,'bookRef','Day book 2','accounts',jsonb_build_array(item),
    'cashPaise',40000,'bankPaise',50000,'suppliers','[{"name":"Depot","ref":"B.2","paise":30000}]'::jsonb,
    'pumps','[{"name":"Petrol","nozzle":"P1","ratePaise":10600,"stockMl":250000,"costPaise":2000000,"capacityMl":500000,"meterMl":91000}]'::jsonb,
    'archive',jsonb_build_array(jsonb_build_object('day',today-1,'ref','B.2','kind','SALE','paise',50000)));
  payload:=base||jsonb_build_object('book',doc,'key',gen_random_uuid(),'confirm','Paper fixture');
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
  begin perform public.bunk('paper_review',payload);raise exception 'Manager accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  begin
    perform public.bunk('paper_review',jsonb_set(payload,'{book,accounts,0,history}',
      (item->'history')||jsonb_build_array((item#>'{history,1}')||'{"ref":" A.5.2 "}'::jsonb)));
    raise exception 'Duplicate repayment accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_DUPLICATE' then raise;end if;end;
  begin
    perform public.bunk('paper_review',jsonb_set(payload,'{book,archive}',(doc->'archive')||(doc->'archive')));
    raise exception 'Duplicate archive accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_DUPLICATE' then raise;end if;end;
  review:=public.bunk('paper_review',payload);
  if review->>'matched'<>'true' or (review->>'interest')::bigint<>300 or exists(select from public.customers where home_station_id=st)
    then raise exception 'Preview mismatch %',review; end if;
  if (public.bunk('paper_review',jsonb_set(payload,'{book,accounts,0,principalPaise}','40000'))->>'matched')::boolean
    then raise exception 'Unbalanced paper was accepted'; end if;
  payload:=payload||jsonb_build_object('review',review->>'review');
  begin perform public.bunk('paper_commit',jsonb_set(payload,'{book,cashPaise}','1'));raise exception 'Review bypassed';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_REVIEW' then raise;end if;end;
  result:=public.bunk('paper_commit',payload);
  if result is distinct from public.bunk('paper_commit',payload) then raise exception 'Replay mismatch'; end if;
  s:=public.bunk('state',base);
  linked:=(s#>>'{customers,0,id}')::uuid;
  if not (public.bunk_statement(st,linked,'all') @> '{"closingP":50000,"closingI":300,"rows":[{"kind":"OPENING_PRINCIPAL"},{"kind":"OPENING_INTEREST"}]}')
    or not (public.bunk_paper_archive(st,linked) @> '{"closingP":50000,"closingI":300,"count":4}')
    then raise exception 'Opening postings and paper register disagree'; end if;
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000005',true);
  begin perform public.bunk_paper_archive(st,linked); raise exception 'Other customer read the register';
  exception when raise_exception then if sqlerrm<>'BUNK_NO_ACCESS' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  if (s#>>'{customers,0,principal}')::int<>50000 or (s#>>'{customers,0,interest}')::int<>300
    or (s#>>'{customers,0,daysLate}')::integer<>3 or (s#>>'{customers,0,paperHistory}')::boolean is not true
    or s#>>'{suppliers,0,due}'<>'30000' or s#>>'{products,0,stock}'<>'250000'
    or (s#>>'{daily,0,sales}')::bigint<>0 or (s#>>'{daily,0,collections}')::bigint<>0
    or (select sum(interest_delta) from app_private.bunk_paper_lines where account_id=linked)<>300
    then raise exception 'Incorrect opening or double counted station';end if;
  perform public.bunk('entry',base||jsonb_build_object('kind','SUPPLIER_PAYMENT','label','Depot','method','CASH','amount',12000,'key',gen_random_uuid()));
  if public.bunk('state',base)#>>'{suppliers,0,due}'<>'18000' then raise exception 'Supplier mismatch';end if;
  begin perform public.bunk('open_shift',base||jsonb_build_object('key',gen_random_uuid(),'nozzle','P1','opening',0,'float',0));raise exception 'Meter bypass';
  exception when raise_exception then if sqlerrm<>'BUNK_PAPER_METER' then raise;end if;end;
  form:=base||jsonb_build_object('customerId',linked,'phone',phone,'role','CUSTOMER','key',gen_random_uuid());
  begin perform public.bunk('link',form);raise exception 'Unverified link';
  exception when raise_exception then if sqlerrm<>'BUNK_PHONE_NOT_VERIFIED' then raise;end if;end;
  update auth.users set phone_confirmed_at=now() where id=person;
  perform public.bunk('link',form);
  terms:=base||jsonb_build_object('customerId',linked,'limit',200000,'rateBps',3650,'graceDays',1,'dueDays',2,
    'blockAfterDays',2,'overdueReminders',true,'key',gen_random_uuid());
  perform public.bunk('terms',terms);
  perform set_config('request.jwt.claim.sub',person::text,true);
  perform public.bunk_notifications('preferences',base||'{"whatsapp":true}'::jsonb);
  perform app_private.notification_worker('daily');
  perform app_private.notification_worker('daily');
  if (select count(*) from app_private.notification_outbox where account_id=linked and kind='reminder')<>1
     then raise exception 'Wrong number of reminders';end if;
  form:=base||jsonb_build_object('key',gen_random_uuid(),'productId',s#>>'{products,0,id}',
    'amount',5000,'minutes',60,'vehicle','AP 16 ZX 1548');
  begin perform public.bunk('preapprove',form);raise exception 'Overdue approval bypass';
  exception when raise_exception then if sqlerrm<>'BUNK_OVERDUE_BLOCKED' then raise;end if;end;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  perform public.bunk('terms',terms||jsonb_build_object('key',gen_random_uuid(),'overdueReminders',false));
  if app_private.notification_overdue(linked,today) then raise exception 'Reminders enabled after opt-out'; end if;
  perform public.bunk('repay',base||jsonb_build_object('customerId',linked,'method','CASH','principal',50000,'interest',125,'key',gen_random_uuid()));
  perform set_config('request.jwt.claim.sub',person::text,true);
  perform public.bunk('preapprove',form);
  if not (public.bunk_statement(st,linked,'all') @>
    '{"closingP":0,"closingI":175,"rows":[{"kind":"CUSTOMER_REPAYMENT","p":-50000,"i":-125,"method":"CASH"}]}')
    or not (public.bunk_paper_archive(st,linked) @> '{"closingP":50000,"closingI":300,"count":4}')
    then raise exception 'Split repayment or reservation changed paper history'; end if;
  if public.bunk('state',base)?'bookOpening' or app_private.bunk_overdue_blocked(linked) then raise exception 'Wrong account state'; end if;
end;
$paper$;
set constraints all immediate;
select is((select count(*) from app_private.bunk_paper_register),1::bigint,'Paper handover commits once');
select is((select count(*) from app_private.bunk_paper_lines),4::bigint,'Original movements and calculated interest intervals retained');
select ok(not has_table_privilege('authenticated','app_private.bunk_paper_lines','SELECT'),'No raw access to other registers');
select * from finish();
rollback;
