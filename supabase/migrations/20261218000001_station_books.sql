-- Pilot activation is per station. Existing Phase 2 data and stations remain usable until
-- the owner configures the first product. No API role has direct station-book access.
alter type public.repayment_payment_method add value 'UPI';
alter type public.repayment_payment_method add value 'CARD';
alter type public.repayment_payment_method add value 'BANK';
alter type public.ledger_account_code add value 'DIGITAL_CLEARING';

create table app_private.bunk_products (
  station_id uuid not null references public.stations,
  fuel_product_id uuid not null references public.fuel_products,
  nozzle text not null check (length(nozzle) between 1 and 40),
  rate_paise bigint not null check (rate_paise between 1 and 1000000),
  stock_ml bigint not null check (stock_ml between 0 and 10000000000),
  capacity_ml bigint check (capacity_ml between 1 and 10000000000 and stock_ml<=capacity_ml),
  primary key (station_id, fuel_product_id),
  unique (station_id, nozzle)
);

create table app_private.bunk_shifts (
  id uuid primary key default gen_random_uuid(),
  station_id uuid not null references public.stations,
  created_by uuid not null references auth.users,
  created_at timestamptz not null default statement_timestamp(),
  status text not null default 'OPEN' check (status in ('OPEN','SUBMITTED','CLOSED')),
  nozzle text not null,
  opening_ml bigint not null check (opening_ml >= 0),
  float_paise bigint not null check (float_paise >= 0),
  closing_ml bigint check (closing_ml >= opening_ml),
  cash_paise bigint check (cash_paise >= 0),
  expected_cash_paise bigint,
  expected_meter_ml bigint,
  submitted_at timestamptz,
  verified_at timestamptz,
  verified_by uuid references auth.users,
  foreign key (station_id, nozzle) references app_private.bunk_products (station_id, nozzle)
);
create unique index bunk_shift_one_open on app_private.bunk_shifts (station_id,created_by) where status='OPEN';
create unique index bunk_shift_nozzle on app_private.bunk_shifts (station_id,nozzle) where status='OPEN';

create table app_private.bunk_requests (
  id uuid primary key default gen_random_uuid(),
  station_id uuid not null references public.stations,
  created_by uuid not null references auth.users,
  created_at timestamptz not null default statement_timestamp(),
  expires_at timestamptz not null default (statement_timestamp() + interval '5 minutes'),
  status text not null default 'PENDING' check (status in ('PENDING','APPROVED','DISPENSING','REJECTED','COMPLETED','CANCELLED')),
  credit_account_id uuid not null references public.credit_accounts,
  driver_id uuid references public.customer_drivers,
  credential_id uuid not null references public.qr_credentials,
  shift_id uuid references app_private.bunk_shifts,
  vehicle text not null check (length(vehicle) between 1 and 32),
  fuel_product_id uuid not null,
  rate_paise bigint not null check (rate_paise > 0),
  amount_paise bigint not null check (amount_paise between 1 and 100000000000),
  foreign key (station_id, fuel_product_id) references app_private.bunk_products
);
create index bunk_account_reservations on app_private.bunk_requests (credit_account_id,status,expires_at)
  where status in ('APPROVED','DISPENSING');
create index bunk_requests_recent on app_private.bunk_requests (station_id,created_at desc);

create table app_private.bunk_bills (
  id uuid primary key default gen_random_uuid(),
  station_id uuid not null references public.stations,
  created_by uuid not null references auth.users,
  created_at timestamptz not null default statement_timestamp(),
  shift_id uuid references app_private.bunk_shifts,
  credit_account_id uuid references public.credit_accounts,
  driver_id uuid references public.customer_drivers,
  request_id uuid unique references app_private.bunk_requests,
  transaction_id uuid unique references public.ledger_transactions,
  vehicle text check(length(vehicle)<=32),
  fuel_product_id uuid not null,
  nozzle text not null,
  rate_paise bigint not null check(rate_paise > 0),
  volume_ml bigint not null check(volume_ml between 1 and 10000000000),
  amount_paise bigint not null check(amount_paise between 1 and 100000000000),
  method text not null check (method in ('CREDIT','CASH','UPI','BANK','CARD')),
  reference text,
  check ((method='CREDIT')=(request_id is not null)
     and (method='CREDIT')=(credit_account_id is not null)
     and (method='CREDIT')=(transaction_id is not null)),
  foreign key (station_id, fuel_product_id) references app_private.bunk_products
);
create index bunk_bills_recent on app_private.bunk_bills (station_id,created_at desc);
create index bunk_bills_shift on app_private.bunk_bills (shift_id) where shift_id is not null;
create index bunk_driver_usage on app_private.bunk_bills(driver_id,created_at) where driver_id is not null;

create table app_private.bunk_entries (
  id uuid primary key default gen_random_uuid(),
  station_id uuid not null references public.stations,
  created_by uuid not null references auth.users,
  created_at timestamptz not null default statement_timestamp(),
  business_date date not null,
  shift_id uuid references app_private.bunk_shifts,
  credit_account_id uuid references public.credit_accounts,
  transaction_id uuid unique references public.ledger_transactions,
  kind text not null check (kind in ('REPAYMENT','PURCHASE','SUPPLIER_PAYMENT','EXPENSE','CHECK_IN','CHECK_OUT','DAY_CLOSE','DISPUTE')),
  label text not null check (length(label) between 1 and 200),
  amount_paise bigint not null check(amount_paise between 0 and 100000000000),
  method text check (method in ('CASH','UPI','BANK','CARD')),
  reference text,
  fuel_product_id uuid,
  volume_ml bigint,
  foreign key (station_id, fuel_product_id) references app_private.bunk_products
);
create index bunk_entries_recent on app_private.bunk_entries (station_id,created_at desc);
create index bunk_entries_actor on app_private.bunk_entries (station_id,created_by,created_at desc);
create index bunk_entries_shift on app_private.bunk_entries (shift_id) where shift_id is not null;
create unique index bunk_day_close on app_private.bunk_entries(station_id,business_date) where kind='DAY_CLOSE';

-- A single merchant reference cannot settle both a bill and a repayment.
create table app_private.bunk_receipts (
  station_id uuid not null references public.stations,
  method text not null check (method in ('UPI','CARD','BANK')),
  reference text not null check (reference ~ '^[A-Za-z0-9][A-Za-z0-9._:/-]{0,99}$'),
  primary key (station_id, method, reference)
);

-- Station book entries each store equal debit and credit legs. Credit sales, collections,
-- interest and their reversals continue to use the customer ledger exclusively.
create table app_private.bunk_journal (
  station_id uuid not null references public.stations,
  source_id uuid primary key,
  debit text not null,
  credit text not null,
  amount_paise bigint not null check (amount_paise>0),
  created_at timestamptz not null default statement_timestamp(),
  check (debit<>credit)
);

create table app_private.bunk_commands (
  station_id uuid not null references public.stations,
  key uuid not null,
  actor uuid not null references auth.users,
  action text not null,
  digest bytea not null,
  -- No payloads, bearer tokens, names, phone numbers or credentials are stored.
  result_id uuid,
  complete boolean not null default false,
  primary key(station_id,key)
);
create index bunk_unfinished on app_private.bunk_commands(station_id,actor) where not complete;

-- One short-lived account match per attendant. Never retain the QR bearer value.
create table app_private.bunk_collection_matches (
  station_id uuid not null references public.stations,
  actor uuid not null references auth.users,
  shift_id uuid not null references app_private.bunk_shifts,
  credential_id uuid not null references public.qr_credentials,
  account_id uuid not null references public.credit_accounts,
  expires_at timestamptz not null,
  primary key (station_id,actor)
);

do $$
declare t text;
begin
  foreach t in array array['bunk_products','bunk_shifts','bunk_requests','bunk_bills',
    'bunk_entries','bunk_receipts','bunk_journal','bunk_commands','bunk_collection_matches'] loop
    execute format('alter table app_private.%I enable row level security',t);
    execute format('alter table app_private.%I force row level security',t);
    execute format('revoke all on app_private.%I from public,anon,authenticated,service_role',t);
  end loop;
  foreach t in array array['bunk_bills','bunk_entries','bunk_receipts','bunk_journal'] loop
    execute format('create trigger immutable before update or delete on app_private.%I
        for each row execute function app_private.reject_financial_mutation()',t);
  end loop;
end;
$$;

-- A new station cannot use an older posting RPC to bypass approval, inventory or the
-- manager ceiling. Only a command in the current transaction can be incomplete.
create function app_private.bunk_check_command() returns trigger
language plpgsql security definer set search_path='' as $$
declare
  st uuid;
  expected text;
begin
  if tg_table_name='credit_accounts' then
    st:=new.home_station_id;
    expected:='customer';
  else
    st:=new.station_id;
    expected:=case new.transaction_type when 'FUEL_CREDIT' then 'sale'
      when 'CUSTOMER_REPAYMENT' then 'repay' end;
  end if;
  if expected is not null
      and exists(select 1 from app_private.bunk_products p where p.station_id=st)
      and not exists(select 1 from app_private.bunk_commands c where c.station_id=st
        and c.actor=auth.uid() and c.action=expected and not c.complete) then
    raise exception 'BUNK_USE_STATION_WORKFLOW';
  end if;
  return new;
end;
$$;
revoke all on function app_private.bunk_check_command() from public,anon,authenticated,service_role;
create trigger enforce_bunk_account before insert on public.credit_accounts
  for each row execute function app_private.bunk_check_command();
create trigger enforce_bunk_credit before insert on public.ledger_transactions
  for each row execute function app_private.bunk_check_command();
