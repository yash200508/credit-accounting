-- Customer authorization precedes the scan, so a QR and staff shift may be absent.
-- After redemption created_by becomes the dispenser. Keep the original approver.
alter table app_private.bunk_requests
  alter column credential_id drop not null,
  add column advance_by uuid references auth.users(id),
  add column voucher_digest bytea,
  add constraint bunk_request_origin check (
    (advance_by is null and credential_id is not null and voucher_digest is null)
    or (advance_by is not null and status <> 'PENDING' and
      ((status='APPROVED' and created_by=advance_by and shift_id is null
        and voucher_digest is not null and octet_length(voucher_digest)=32)
       or status in ('CANCELLED','DISPENSING','COMPLETED')))
  );
create unique index bunk_voucher_active on app_private.bunk_requests(station_id,voucher_digest)
  where voucher_digest is not null and status='APPROVED';

-- A pre-approved request must never trigger another approval message.
drop trigger notify_request on app_private.bunk_requests;
create trigger notify_request after insert or update of status on app_private.bunk_requests
  for each row when (new.advance_by is null) execute function app_private.notification_event();

-- Corrections to principal never change station revenue, collections or cash.
alter type public.ledger_transaction_type add value 'PRINCIPAL_INCREASE';
alter type public.ledger_transaction_type add value 'PRINCIPAL_DECREASE';
alter type public.ledger_account_code add value 'PRINCIPAL_ADJUSTMENT';

create table app_private.bunk_adjustments (
  transaction_id uuid primary key references public.ledger_transactions(id),
  station_id uuid not null references public.stations(id),
  account_id uuid not null references public.credit_accounts(id),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default statement_timestamp(),
  reason text not null check (length(btrim(reason)) between 5 and 160),
  principal_before bigint not null check(principal_before>=0),
  principal_after bigint not null check(principal_after>=0 and principal_after<>principal_before)
);
alter table app_private.bunk_adjustments enable row level security;
alter table app_private.bunk_adjustments force row level security;
revoke all on app_private.bunk_adjustments from public, anon, authenticated, service_role;
create trigger immutable before update or delete on app_private.bunk_adjustments
  for each row execute function app_private.reject_financial_mutation();
create index bunk_adjustment_account on app_private.bunk_adjustments(station_id,account_id,created_at desc);
