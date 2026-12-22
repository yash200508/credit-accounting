-- Incoming form responses are untrusted proposals. Only the existing reviewed
-- customer-book command can post an opening balance, never the sender.
create table app_private.sheet_links (
  station_id uuid primary key references public.stations,
  sheet_id text not null check (sheet_id ~ '^[A-Za-z0-9_-]{12,128}$'),
  token_digest bytea unique check (octet_length(token_digest)=32),
  revision uuid not null default gen_random_uuid(),
  configured_by uuid not null references auth.users,
  configured_at timestamptz not null default now(),
  last_sync timestamptz
);
create table app_private.sheet_responses (
  id uuid primary key default gen_random_uuid(),
  station_id uuid not null references app_private.sheet_links,
  sheet_id text not null,
  source_row integer not null check (source_row between 2 and 10000000),
  cells jsonb not null check (jsonb_typeof(cells)='array' and jsonb_array_length(cells)=20),
  received_at timestamptz not null default now(),
  decided_at timestamptz,
  decided_by uuid references auth.users,
  batch_id uuid,
  unique(station_id,sheet_id,source_row),
  foreign key(station_id,batch_id) references app_private.bunk_credit_books(station_id,batch_id),
  check ((decided_at is null)=(decided_by is null) and (batch_id is null or decided_at is not null))
);
create index sheet_responses_pending on app_private.sheet_responses(station_id,source_row)
  where decided_at is null;
create index sheet_responses_batch on app_private.sheet_responses(station_id,batch_id);
create index sheet_responses_actor on app_private.sheet_responses(decided_by);
create index sheet_links_actor on app_private.sheet_links(configured_by);
alter table app_private.sheet_links enable row level security;
alter table app_private.sheet_links force row level security;
alter table app_private.sheet_responses enable row level security;
alter table app_private.sheet_responses force row level security;
revoke all on app_private.sheet_links,app_private.sheet_responses from public,anon,authenticated,service_role;

-- Isolate the sender entry point. Never give anon USAGE on app_private.
create schema sheet_ingest;
revoke all on schema sheet_ingest from public,anon,authenticated,service_role;
grant usage on schema sheet_ingest to anon;

create function sheet_ingest.receive(p_token text,p_sheet text,p_rows jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  station uuid;
  item jsonb;
  n integer;
  previous_row integer:=1;
  changed boolean:=false;
  original jsonb;
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' then raise exception 'BUNK_SHEET_TOKEN'; end if;
  -- One row lock orders every sender, owner decision, rotation and revocation.
  select l.station_id into station from app_private.sheet_links l
    join public.stations s on s.id=l.station_id and s.is_active
    join public.organizations o on o.id=s.organization_id and o.is_active
    where l.token_digest=sha256(convert_to(p_token,'UTF8')) and l.sheet_id=p_sheet
    for update of l;
  if not found then raise exception 'BUNK_SHEET_TOKEN'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or octet_length(p_rows::text)>2200000
    then raise exception 'BUNK_SHEET_INPUT'; end if;
  if jsonb_array_length(p_rows)>50 then raise exception 'BUNK_SHEET_INPUT'; end if;
  for item in select value from jsonb_array_elements(p_rows) loop
    if jsonb_typeof(item) is distinct from 'object'
       or jsonb_typeof(item->'row') is distinct from 'number'
       or item->>'row' !~ '^[0-9]{1,8}$'
       or jsonb_typeof(item->'cells') is distinct from 'array'
      then raise exception 'BUNK_SHEET_INPUT'; end if;
    n:=(item->>'row')::integer;
    if n<=previous_row or n>10000000 or (item-array['row','cells'])<>'{}'::jsonb
       or jsonb_array_length(item->'cells')<>20
       or exists(select from jsonb_array_elements(item->'cells') c
          where jsonb_typeof(c)<>'string' or length(c#>>'{}')>512)
      then raise exception 'BUNK_SHEET_INPUT'; end if;
    previous_row:=n;
    select r.cells into original from app_private.sheet_responses r
      where r.station_id=station and r.sheet_id=p_sheet and r.source_row=n;
    if found then
      if original is distinct from item->'cells' then raise exception 'BUNK_SHEET_CONFLICT'; end if;
    else
      insert into app_private.sheet_responses(station_id,sheet_id,source_row,cells)
        values(station,p_sheet,n,item->'cells');
      changed:=true;
    end if;
  end loop;
  if changed and (select count(*) from app_private.sheet_responses r
        where r.station_id=station and r.decided_at is null)>1000
    then raise exception 'BUNK_SHEET_FULL'; end if;
  -- Empty setup pings and identical retries do not stale an owner's draft.
  update app_private.sheet_links set last_sync=clock_timestamp(),
    revision=case when changed then gen_random_uuid() else revision end
    where station_id=station;
  return '{"ok":true}'::jsonb;
end;
$$;
create function public.sheet_receive(p_token text,p_sheet text,p_rows jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select sheet_ingest.receive(p_token,p_sheet,p_rows);
$$;
revoke all on function sheet_ingest.receive(text,text,jsonb),public.sheet_receive(text,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function sheet_ingest.receive(text,text,jsonb),public.sheet_receive(text,text,jsonb) to anon;

-- Called only from the two owner-checked paths below. A null batch means the
-- owner dismissed the responses. Keep their source keys for future retries.
create function app_private.sheet_decide(st uuid,selection jsonb,batch uuid)
returns void language plpgsql set search_path='' as $$
declare
  ver uuid;
  affected integer;
begin
  select revision into ver from app_private.sheet_links where station_id=st for update;
  if not found or selection->>'version' is distinct from ver::text
    then raise exception 'BUNK_SHEET_STALE'; end if;
  if jsonb_typeof(selection->'ids') is distinct from 'array'
    then raise exception 'BUNK_SHEET_INPUT'; end if;
  if jsonb_array_length(selection->'ids') not between 1 and 1000
    then raise exception 'BUNK_SHEET_INPUT'; end if;
  update app_private.sheet_responses r
    set decided_at=clock_timestamp(),decided_by=auth.uid(),batch_id=batch
    where r.station_id=st and r.decided_at is null
      and r.id::text in (select jsonb_array_elements_text(selection->'ids'));
  get diagnostics affected=row_count;
  if affected<>jsonb_array_length(selection->'ids') then raise exception 'BUNK_SHEET_STALE'; end if;
  update app_private.sheet_links set revision=gen_random_uuid() where station_id=st;
end;
$$;
revoke all on function app_private.sheet_decide(uuid,jsonb,uuid) from public,anon,authenticated,service_role;

create function app_private.sheet_inbox(p_station uuid,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=auth.uid();
  source_id text:=p_data->>'sheetId';
  secret text;
  link app_private.sheet_links;
  result jsonb;
begin
  if actor is null or not exists(select from public.stations s where s.id=p_station
        and s.is_active and app_private.is_organization_owner(s.organization_id))
    then raise exception 'BUNK_FORBIDDEN'; end if;
  if p_action in ('connect','disconnect','dismiss') then
    perform pg_advisory_xact_lock(hashtextextended(p_station::text,124));
    perform 1 from public.stations s
      join public.organizations o on o.id=s.organization_id and o.is_active
      join public.organization_memberships m on m.organization_id=o.id and m.user_id=actor and m.status='ACTIVE'
      join public.role_assignments r on r.organization_id=o.id and r.user_id=m.user_id
        and r.role='OWNER' and r.station_id is null
      where s.id=p_station and s.is_active for share of s,o,m,r;
    if not found then raise exception 'BUNK_FORBIDDEN'; end if;
    if p_action='connect' then
      if jsonb_typeof(p_data->'sheetId') is distinct from 'string'
        or source_id !~ '^[A-Za-z0-9_-]{12,128}$' then raise exception 'BUNK_SHEET_INPUT'; end if;
      select * into link from app_private.sheet_links where station_id=p_station for update;
      if found and source_id<>link.sheet_id and exists(
          select from app_private.sheet_responses where station_id=p_station and decided_at is null)
        then raise exception 'BUNK_SHEET_PENDING'; end if;
      secret:=encode(extensions.gen_random_bytes(32),'hex');
      insert into app_private.sheet_links(station_id,sheet_id,configured_by,token_digest)
        values(p_station,source_id,actor,sha256(convert_to(secret,'UTF8')))
        on conflict(station_id) do update set sheet_id=excluded.sheet_id,configured_by=actor,
          configured_at=clock_timestamp(),revision=gen_random_uuid(),last_sync=null,token_digest=excluded.token_digest;
      return jsonb_build_object('token',secret);
    elsif p_action='disconnect' then
      update app_private.sheet_links set token_digest=null,configured_by=actor,
        configured_at=clock_timestamp(),revision=gen_random_uuid() where station_id=p_station;
    else
      perform app_private.sheet_decide(p_station,p_data,null);
    end if;
    return '{"ok":true}'::jsonb;
  end if;

  if p_action is null or p_action not in ('list','status') then raise exception 'BUNK_SHEET_INPUT'; end if;
  select * into link from app_private.sheet_links where station_id=p_station for share;
  result:=jsonb_strip_nulls(jsonb_build_object(
    'connected',link.token_digest is not null,'sheetId',link.sheet_id,
    'version',coalesce(link.revision::text,'0'),
    'lastSync',to_char(link.last_sync at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'count',(select count(*) from app_private.sheet_responses where station_id=link.station_id and decided_at is null)));
  if p_action='list' then
    result:=result||jsonb_build_object('rows',(select coalesce(jsonb_agg(
      jsonb_build_object('id',r.id,'row',r.source_row,'cells',r.cells) order by r.source_row),'[]')
      from app_private.sheet_responses r where r.station_id=link.station_id and r.decided_at is null));
  end if;
  return result;
end;
$$;
create function public.sheet_inbox(p_station uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select app_private.sheet_inbox(p_station,p_action,p_data);
$$;
revoke all on function app_private.sheet_inbox(uuid,text,jsonb),public.sheet_inbox(uuid,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function app_private.sheet_inbox(uuid,text,jsonb),public.sheet_inbox(uuid,text,jsonb) to authenticated;

-- Retain the existing checks, station lock and whole-payload retry digest.
-- A stale or partial selection raises here and rolls back the whole posting.
alter function app_private.bunk_credit_book(text,jsonb) rename to bunk_credit_book_before_sheet;
revoke all on function app_private.bunk_credit_book_before_sheet(text,jsonb) from public,anon,authenticated,service_role;
create function app_private.bunk_credit_book(op text,body jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  receipt jsonb;
  st uuid;
  batch uuid;
begin
  receipt:=app_private.bunk_credit_book_before_sheet(op,body);
  if op='credit_book_commit' and body?'sheet' then
    st:=(body->>'stationId')::uuid;
    batch:=(receipt->>'batch')::uuid;
    if batch is null then raise exception 'BUNK_SHEET_INPUT'; end if;
    -- Exact retries already have an approved batch and no pending source rows.
    if not exists(select from app_private.sheet_responses where station_id=st and batch_id=batch) then
      perform app_private.sheet_decide(st,body->'sheet',batch);
    end if;
  end if;
  return receipt;
end;
$$;
revoke all on function app_private.bunk_credit_book(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function app_private.bunk_credit_book(text,jsonb) to authenticated;
