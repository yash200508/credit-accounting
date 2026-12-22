# Bunkwise notification pilot

All sending switches default to off. The migration adds local data structures and triggers. It does not call a provider, set credentials, schedule a task, or enable a phone hook. The customer approves a purchase inside the authenticated app, even when a notification arrives.

## Client contract

Use the signed-in Supabase client to call `bunk_notifications` with parameters `action` and `payload`. Each payload includes `stationId`. The database determines the recipient using `auth.uid()`.

| Action | Other fields | Behavior |
| --- | --- | --- |
| `state` | None | Read the caller's own settings. |
| `preferences` | Optional `language` (`en` or `te`), `whatsapp` boolean, `pushToken` string, `clearPush` boolean | Update only supplied fields. Request permission before registering a device. Re-register rotated tokens and clear push on shared-device sign-out. |
| `budget` | `alertPaise`, optional `rateMilliInr`, optional `reorderMl` | Owner only. Set monthly WhatsApp spending alert, illustrative cost in thousandths of a rupee and stock threshold per nozzle in millilitres. |

Every call returns `{language,push,whatsapp,usage}`. Only owners see station-wide `usage` for the local calendar month with `push`, `whatsapp`, `failed`, `estimatedPaise`, `alertPaise` and `alert`. Alert defaults to ₹500 and zero disables it. It does not cap spending. The ₹0.115 starting estimate comes from the project planning assumption. Replace it with the operator's applicable tariff before the pilot. Estimates use provider-accepted messages and round the monthly aggregate up to whole paise. They exclude taxes, OTP, delivery status and provider surcharges. `failed` also counts ambiguous outcomes.

Each user can register one push device per station. Push requests contain a generic localized notice without account details, transaction amounts, registration numbers or QR credentials. Only customers can opt into WhatsApp account notices. Consent binds to the currently confirmed Auth phone and must be renewed on a phone change. Role, account, consent, expiration and relevant reversals are checked at dispatch. Revocation cannot recall a message already claimed for transport.

| Event | Recipient | Channels |
| --- | --- | --- |
| Pending credit request | Customer | WhatsApp and push |
| Customer decision | Originating employee | Push |
| Final credit receipt and repayment | Customer | WhatsApp and push |
| Overdue unpaid principal | Customer | WhatsApp and push, at most once per ISO week |
| Check-in, check-out and low stock | Owner and manager | Push, stock once per nozzle per day |
| Day close, spend threshold | Owner | Push, budget once per month |
| Walk-in sales | None | No paid message |

Notifications link the customer conceptually to in-app records. They do not carry the receipt or approve a fill. The station ledger remains authoritative. A driver does not receive the account holder's messages. The stock threshold defaults to 1,000 L. The separate hook sends only user-requested verification or recovery OTPs when configured.

## Local verification

Use the local synthetic seed and migrations. Run `supabase/tests/workflows/notifications.sql` with a local administrator using psql's `ON_ERROR_STOP` option. The transaction rolls back changes. It exercises consent, station and role checks, sale replay, opt-out, changed phones, the cost alert and OTP idempotency. The companion `bunk.sql` covers the five-role business flow.

Run the following inside `supabase/functions` with Deno 2. The first cache step downloads pinned dependencies. The tests use mock transports and require no network or provider credentials.

```sh
deno cache --config deno.json --frozen bunk-dispatch/index.ts bunk-send-sms/index.ts tests/delivery_test.ts
deno check --config deno.json --cached-only bunk-dispatch/index.ts bunk-send-sms/index.ts
deno lint
deno task test
```

To verify the actual PostgreSQL adapter, set `BUNK_TEST_PG_PORT` and `BUNK_TEST_PG_PASSWORD` in an isolated process for a disposable local `postgres` database, then run the command below from the same directory. It connects only to loopback. It creates a temporary test role within a transaction and verifies the restricted worker can round-trip JSONB without direct outbox access. All changes roll back.

```sh
deno run --cached-only --allow-net=127.0.0.1 --allow-read=../migrations --allow-env tests/worker.integration.ts
```

## Automatic reminders on a station PC

The optional [Windows scheduler](../scripts/ops/notify.py) works with the existing dispatch Edge Function. Run the offline plan first. No task, message or credential is created during the plan. Use a dedicated Windows account on a trusted computer that stays awake, signed in and online throughout operations. A locked screen is fine. While that computer is off, asleep or signed out, dispatch stops. Use a separate scheduler for each approved environment and never point a test task at the station database.

1. Finish the provider and worker setup below. Use a dedicated dispatch secret for this project. Only run one scheduler per project. It processes **all enabled notification types**, including paid WhatsApp templates. Cost alerts do not stop spending.
2. In **Accounts → Credit terms**, the owner enables overdue reminders for the relevant customer. The customer needs a verified phone, a linked login and WhatsApp consent. The server rechecks both account settings and recipient consent. Reminders cover overdue principal and are limited to one per ISO week. Credit blocking is a separate setting.
3. Use a regular Windows terminal with Python 3.11 or later, including `pythonw.exe`. Run these commands from the repository root. Replace the sample reference with the reviewed 20-character project reference. The installer accepts a Supabase project reference only.

```powershell
$ref = 'aaaaaaaaaaaaaaaaaaaa'
python scripts/ops/notify.py plan --project $ref
python -m unittest discover -s scripts/ops -p test_notify.py -v
```

4. Only after the operator approves scheduled deliveries and their cost, install the task. Enter the same `NOTIFICATION_DISPATCH_SECRET` as the reviewed Edge Function when the hidden prompt appears. Keep it out of command lines, source files and chat. It must be 32–512 printable ASCII characters without spaces. The installer uses [Windows user-scoped encryption](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata) and installs a copy of the runner under `%LOCALAPPDATA%\Bunkwise\Notifications\<project>`. Anyone with access to that Windows account can use its credentials.

```powershell
python scripts/ops/notify.py install --project $ref --approve-project $ref
```

5. Check the [Task Scheduler](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/schtasks-create) entry `Bunkwise-notifications-<project>` and run the status check after two minutes. The job dispatches each minute and requests the daily sweep at the first tick from **08:00 India time**. It retries a missed sweep later that day. The server deduplicates reminders. A later sweep also handles queue retention.

```powershell
python scripts/ops/notify.py status --project $ref
```

An exit code of zero requires a recently successful tick with WhatsApp active, and a completed sweep once due. Monitor nonzero task exits, a missing heartbeat after three minutes, and the stored `lastIssue`. A successful dispatch can mean zero jobs were waiting. It does not prove delivery to a handset. Compare provider receipts and the test customer's account before releasing a station. The scheduler records only timestamps and status categories. For `unknown` or a connection timeout, reconcile against the provider before considering any resend. The scheduler never replays a claimed message directly.

Uninstall to stop this task, rotate the dispatch secret, or update the local copy. It removes the local credential, task and health file. Already claimed messages may finish. Disable the provider switches separately if stopping all deliveries. Reinstall only with the intended secret and reviewed runner version.

```powershell
python scripts/ops/notify.py uninstall --project $ref --approve-project $ref
```

## Activation after review

1. Use an isolated development project. Create a dedicated database login with no bypass privileges, no inherited application roles and a unique random password. Give it only `USAGE` on schema `app_private` and `EXECUTE` on `app_private.notification_worker(text,jsonb)`. No public service-role RPC or table grants are needed. Verify this login via a TLS connection to the pooler. Keep the URL in the Edge secret `BUNK_NOTIFICATION_DATABASE_URL`. The adapter requires certificate verification. Do not use the default database administrator.
2. Deploy `bunk-dispatch` and `bunk-send-sms` individually with gateway JWT verification disabled for these endpoints only. They authenticate their own callers. Use the [per-function Deno configuration](https://supabase.com/docs/guides/functions/dependencies) checked in alongside each endpoint. Ensure all three dependency maps remain in sync.
3. For dispatch, set `NOTIFICATION_DISPATCH_SECRET` to a dedicated, high-entropy secret of at least 32 characters. Use an authenticated scheduler to POST to `/functions/v1/bunk-dispatch` with this value as a bearer token every minute during operation. POST to the same path with `?task=daily` each morning in the station time zone for reminders and 90-day queue retention. Keep secrets out of SQL, logs and browser bundles. If using [Supabase Cron and pg_net](https://supabase.com/docs/guides/functions/schedule-functions), review queue access before scheduling. Monitor schedule failures and any nonzero failed or unknown results, including HTTP 200 responses. Each invocation handles up to 16 jobs, with approval requests first.
4. For [Firebase Cloud Messaging HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api), provision a dedicated sender identity and put its JSON credential in `FCM_SERVICE_ACCOUNT_JSON`. Configure the matching client project and web VAPID key or native notification entitlements. Set `FCM_ENABLED=true` only after checking a test device. The worker requests a scoped short-lived access token only when push work is ready.
5. For [Meta templates](https://developers.facebook.com/documentation/business-messaging/whatsapp/templates/overview), set `META_GRAPH_VERSION` (including the leading v), `META_PHONE_ID` and `META_ACCESS_TOKEN`. Approve static utility templates `bunkwise_approval`, `bunkwise_receipt`, `bunkwise_repayment` and `bunkwise_reminder` for both `en` and `te`. Each template should ask the customer to open Bunkwise to view the corresponding record. Use no template parameters. Confirm opt-in, limits, tariff and provider testing before setting `WHATSAPP_ENABLED=true`.
6. For the separate [Send SMS hook](https://supabase.com/docs/guides/auth/auth-hooks/send-sms-hook), set `SEND_SMS_HOOK_SECRET` to the signing secret from Supabase, `META_AUTH_TEMPLATE` to the approved [copy-code authentication template](https://developers.facebook.com/documentation/business-messaging/whatsapp/templates/authentication-templates/authentication-templates/) and `META_AUTH_LANGUAGE` to the approved locale (default `en`). Set `WHATSAPP_AUTH_ENABLED=true` only for an explicit WhatsApp verification flow with appropriate user disclosure and Auth rate limits. The hook replaces the SMS route for the project. Test enrollment and recovery first, including provider failures. Do not enable for other phone flows without verifying the destination. This channel uses one configured template locale even before enrollment.
7. Test with permitted sandbox recipients before enabling real alerts. A live pilot still requires approval and independent security review. Turning off delivery switches leaves queued notices pending until expiry. Disable the Auth hook before switching off its sender to avoid blocking verification.

## Reconciliation

Message identifiers and channel choices are committed alongside the originating action. The sender claims one job at a time, with no network access inside station transactions. A unique event key suppresses repeated queue entries. Expired approvals and stale permissions are skipped. No automatic retry occurs after an uncertain provider result. Check provider logs and account activity before handling failures manually. For OTP, a signed event ID is hashed and deduplicated. The OTP and destination are never stored in the hook log. The existing Auth account still holds its verified number.

The OTP hook can run before a user's first station membership. Its costs cannot safely be assigned to a station. A trusted project operator can review the following monthly counts and reconcile them with provider billing separately.

```sql
select status,count(*) as requests
from app_private.notification_otp
where created_at >= date_trunc('month',now(),'Asia/Kolkata')
group by status;
```

This pilot has no provider delivery-status callback or automatic recovery of ambiguous sends. Check actual delivery, lock-screen behavior, sign-out, opt-out, peak dispatch latency, backup handling of registration tokens and the resulting storage footprint before launch.
