-- Synthetic station only. Impersonate PostgREST roles and roll back every change.
begin;
create extension if not exists pgtap with schema extensions;
set local search_path=public,extensions;
select plan(7);
select ok(not has_schema_privilege('anon','app_private','USAGE')
  and not has_function_privilege('anon','public.sheet_inbox(uuid,text,jsonb)','EXECUTE')
  and not has_function_privilege('anon','public.bunk(text,jsonb)','EXECUTE'),
  'An anonymous form sender can neither read nor post accounts');
select ok(not has_table_privilege('authenticated','app_private.sheet_links','SELECT')
  and not has_table_privilege('authenticated','app_private.sheet_responses','SELECT')
  and not has_function_privilege('authenticated','app_private.sheet_decide(uuid,jsonb,uuid)','EXECUTE')
  and not has_function_privilege('authenticated','app_private.bunk_credit_book_before_sheet(text,jsonb)','EXECUTE'),
  'No direct reads or decision bypass');
do $test$
declare
  st uuid:='a1000000-0000-0000-0000-000000000001';
  owner_uid uuid:='10000000-0000-0000-0000-000000000001';
  source_id text:='Test_Registration_123';
  source jsonb:=jsonb_build_object('sheetId',source_id);
  today date:=(statement_timestamp() at time zone 'Asia/Kolkata')::date;
  cells jsonb:=jsonb_build_array('Sample','', 'Test Lane','Ref','10000','30','0','18.25','calculate',
    '8000','45','full','','','','','','','','');
  book jsonb:=jsonb_build_object('bookRef','Test export','cutover',today,'accounts',jsonb_build_array(jsonb_build_object(
    'legacyId',1,'autoId',true,'scope','full','name','Sample','address','Test Lane','phone','',
    'limitPaise',1000000,'graceDays',0,'rateBps',1825,'dueDays',30,'mode','calculate','bookRef','Ref',
    'principalPaise',800000,'interestPaise',4500,'history',jsonb_build_array(
      jsonb_build_object('day',today-10,'kind','CREDIT','paise',1000000,'ref','R1'),
      jsonb_build_object('day',today-5,'kind','PAYMENT','paise',200000,'ref','R2')))));
  incoming jsonb;
  token text;
  old_token text;
  index_no integer;
  snapshot jsonb;
  selected jsonb;
  payload jsonb;
  result jsonb;
  commands text;
begin
  set local role authenticated;
  for index_no in 3..6 loop
    perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-00000000000'||index_no,true);
    foreach commands in array array['list','status','connect','disconnect','dismiss'] loop
      begin
        perform public.sheet_inbox(st,commands,source);
        raise exception 'Non-owner gained inbox access';
      exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise; end if; end;
    end loop;
  end loop;
  perform set_config('request.jwt.claim.sub',owner_uid::text,true);
  begin
    perform public.sheet_inbox('b1000000-0000-0000-0000-000000000001','list');
    raise exception 'Wrong organization';
  exception when raise_exception then if sqlerrm<>'BUNK_FORBIDDEN' then raise; end if; end;
  if public.sheet_inbox(st,'list') is distinct from '{"connected":false,"rows":[],"version":"0","count":0}'::jsonb
    then raise exception 'Nonempty inbox'; end if;
  token:=public.sheet_inbox(st,'connect',source)->>'token';
  snapshot:=public.sheet_inbox(st,'status');
  if snapshot?'rows' or snapshot?'token' or snapshot?'lastSync' or snapshot->>'sheetId'<>source_id
    then raise exception 'Status leaked data'; end if;

  set local role anon;
  if public.sheet_receive(token,source_id,'[]') is distinct from '{"ok":true}'::jsonb then raise exception 'Ping failed'; end if;
  begin perform public.sheet_receive(token,source_id||'2','[]'); raise exception 'Wrong sheet';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_TOKEN' then raise; end if; end;
  incoming:=jsonb_build_array(jsonb_build_object('row',2,'cells',cells),
    jsonb_build_object('row',3,'cells',jsonb_build_array('Sample','','Test Lane','','','','','','','','','','','','',
      (today-10)::text,'CREDIT','10000','','R1')),
    jsonb_build_object('row',4,'cells',jsonb_build_array('Sample','','Test Lane','','','','','','','','','','','','',
      (today-5)::text,'PAYMENT','2000','','R2')));
  begin perform public.sheet_receive(token,source_id,jsonb_set(incoming,'{2,cells,5}','2')); raise exception 'Non-text field';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_INPUT' then raise; end if; end;
  begin perform public.sheet_receive(token,source_id,incoming||incoming); raise exception 'Unordered rows';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_INPUT' then raise; end if; end;
  set local role authenticated;
  if public.sheet_inbox(st,'status')->>'version'<>snapshot->>'version'
    or not (public.sheet_inbox(st,'status')?'lastSync') or public.sheet_inbox(st,'list')->>'count'<>'0'
    then raise exception 'Ping or rollback failed'; end if;

  set local role anon;
  perform public.sheet_receive(token,source_id,incoming);
  set local role authenticated;
  snapshot:=public.sheet_inbox(st,'list');
  old_token:=token;
  token:=public.sheet_inbox(st,'connect',source)->>'token';
  begin
    perform public.sheet_inbox(st,'connect','{"sheetId":"Another_source_X"}');
    raise exception 'Dropped pending rows';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_PENDING' then raise; end if; end;
  set local role anon;
  begin perform public.sheet_receive(old_token,source_id,incoming); raise exception 'Old sender still valid';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_TOKEN' then raise; end if; end;
  perform public.sheet_receive(token,source_id,incoming);
  begin perform public.sheet_receive(token,source_id,jsonb_set(incoming,'{2,cells,17}','"5"')); raise exception 'Row replaced';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_CONFLICT' then raise; end if; end;

  set local role authenticated;
  if public.sheet_inbox(st,'list')->'rows' is distinct from snapshot->'rows'
    or snapshot->>'count'<>'3' or snapshot#>'{rows,0,cells}'<>cells then raise exception 'Duplicate or modified'; end if;
  if public.sheet_inbox('a1000000-0000-0000-0000-000000000002','list')->>'count'<>'0'
    then raise exception 'Wrong station'; end if;
  selected:=jsonb_build_object('version',public.sheet_inbox(st,'status')->>'version',
    'ids',(select jsonb_agg(v->'id') from jsonb_array_elements(snapshot->'rows') v));
  payload:=jsonb_build_object('stationId',st,'key',gen_random_uuid(),'book',book,
    'confirm','Fixture A North','sheet',selected);
  result:=public.bunk('credit_book_review',payload);
  if not result @> '{"matched":true,"interest":4500,"principal":800000}' then raise exception 'Review mismatch'; end if;
  payload:=payload||jsonb_build_object('review',result->>'review');
  set local role anon;
  perform public.sheet_receive(token,source_id,jsonb_build_array(jsonb_build_object('row',5,'cells',cells)));
  set local role authenticated;
  begin perform public.bunk('credit_book_commit',payload); raise exception 'Stale posted';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_STALE' then raise; end if; end;
  snapshot:=public.sheet_inbox(st,'list');
  selected:=selected||jsonb_build_object('version',snapshot->>'version');
  payload:=payload||jsonb_build_object('sheet',selected);
  begin
    perform public.bunk('credit_book_commit',jsonb_set(payload,'{sheet,ids,2}',to_jsonb(gen_random_uuid())));
    raise exception 'Unknown ID accepted';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_STALE' then raise; end if; end;
  result:=public.bunk('credit_book_commit',payload);
  if result is distinct from public.bunk('credit_book_commit',payload) or not result @> '{"posted":true}'
    then raise exception 'Retry mismatch'; end if;
  snapshot:=public.sheet_inbox(st,'list');
  if snapshot->>'count'<>'1' or snapshot#>>'{rows,0,row}'<>'5' then raise exception 'Wrong subset approved'; end if;
  selected:=jsonb_build_object('version',snapshot->>'version','ids',jsonb_build_array(snapshot#>>'{rows,0,id}'));
  begin perform public.sheet_inbox(st,'dismiss',selected||jsonb_build_object('ids',(selected->'ids')||(selected->'ids')));
    raise exception 'Dismissed duplicate IDs';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_STALE' then raise; end if; end;
  perform public.sheet_inbox(st,'dismiss',selected);
  set local role anon;
  perform public.sheet_receive(token,source_id,incoming||jsonb_build_object('row',5,'cells',cells));
  set local role authenticated;
  if public.sheet_inbox(st,'status')->>'count'<>'0' then raise exception 'Settled rows resurfaced'; end if;
  perform public.sheet_inbox(st,'disconnect');
  set local role anon;
  begin perform public.sheet_receive(token,source_id,'[]'); raise exception 'Revocation failure';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_TOKEN' then raise; end if; end;
  reset role;
end;
$test$;
set constraints all immediate;
select is((select count(*) from app_private.bunk_credit_books),1::bigint,'Only one confirmed batch');
select is((select count(*) from app_private.sheet_responses where batch_id is not null),3::bigint,'Three approved rows');
select is((select count(*) from app_private.sheet_responses where batch_id is null and decided_by is not null),1::bigint,'Dismissal retained');
select is((select count(*) from app_private.sheet_links where token_digest is not null),0::bigint,'No usable tokens after disconnect');
select is((select count(*) from app_private.bunk_paper_lines),4::bigint,'Two interest segments and two principal changes preserved');
-- A full queue must accept exact retries. Oversized or partially over-cap
-- batches must leave both the rows and the approval revision unchanged.
do $limits$
declare
  st uuid:='a1000000-0000-0000-0000-000000000002';
  sender text;
  cells jsonb:=to_jsonb(array_fill('example'::text,array[20]));
  packet jsonb;
  seen jsonb;
  page integer;
begin
  perform set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  set local role authenticated;
  sender:=public.sheet_inbox(st,'connect','{"sheetId":"Test_buffer_123"}')->>'token';
  set local role anon;
  for page in 0..19 loop
    select jsonb_agg(jsonb_build_object('row',2+50*page+i,'cells',cells) order by i)
      into packet from generate_series(0,49) i;
    if page=0 then
      begin
        perform public.sheet_receive(sender,'Test_buffer_123',packet||jsonb_build_object('row',52,'cells',cells));
        raise exception 'Accepted 51 rows';
      exception when raise_exception then if sqlerrm<>'BUNK_SHEET_INPUT' then raise; end if; end;
    end if;
    if page=19 then packet:=packet-49; end if;
    perform public.sheet_receive(sender,'Test_buffer_123',packet);
  end loop;
  set local role authenticated;
  seen:=public.sheet_inbox(st,'status');
  if seen->>'count'<>'999' then raise exception 'Lost responses'; end if;
  set local role anon;
  begin
    perform public.sheet_receive(sender,'Test_buffer_123',jsonb_build_array(
      jsonb_build_object('row',1001,'cells',cells),jsonb_build_object('row',1002,'cells',cells)));
    raise exception 'Queue limit exceeded';
  exception when raise_exception then if sqlerrm<>'BUNK_SHEET_FULL' then raise; end if; end;
  set local role authenticated;
  if public.sheet_inbox(st,'status') is distinct from seen then raise exception 'Partial over-cap write'; end if;
  set local role anon;
  packet:=packet||jsonb_build_object('row',1001,'cells',cells);
  perform public.sheet_receive(sender,'Test_buffer_123',packet);
  perform public.sheet_receive(sender,'Test_buffer_123',packet);
  set local role authenticated;
  if public.sheet_inbox(st,'status')->>'count'<>'1000' then raise exception 'Retry violated limit'; end if;
  reset role;
end;
$limits$;
select * from finish();
rollback;
