# Station database API

This local development slice extends the Phase 2 credit ledger. The hosted Phase 2E deployment and smoke scripts are still pinned to its 25 migrations. Run the new migrations only in a disposable development database until the deployment checks and accounting review are updated.

## Activation

The owner starts with a pre-provisioned organization, station, membership and role. Set the station time zone and the organization's effective default interest policy before use. Signing in alone grants no station access.

The owner's first `product` activates station billing. This enforces the station workflow for new credit sales, repayments and customer accounts even if an authenticated client calls older posting RPCs. An activated station supports governed reversal-only corrections. A replacement cannot bypass authorization. Investigate and record stock or cash consequences separately before any live rollout.

## RPC contract

Credit requests require a vehicle number. Walk-in sales can omit the number.
When present, use a common state plate such as `AP 16 AB 2486` or a BH plate such as
`24 BH 1234 AA`. The clients and database check syntax, without consulting a registration service.
Only ASCII letters, digits and internal spaces or hyphens are accepted, up to 32 characters.
Keep the exact approved spacing and punctuation on the resulting credit bill.
The database clock governs expiry for pending and approved requests. Dispensing already
started before the deadline can still be completed.

Call `supabase.rpc('bunk', {action, payload})` as an authenticated user. First call `state` with an empty object. Repeat its `stationId` for subsequent calls. Every write also needs a new UUID `key`. On uncertain network results retry the identical payload with the same key. A successful write returns an identifier when applicable. Refresh state after writes. UUIDs are strings, money is integral INR paise, prices are paise per litre, volume and meter readings are integral millilitres. The interface supports up to 300 recent rows per activity collection. Supply `before` (timestamp) to request older rows. Use the ledger for authoritative totals and reporting.

The public invoker wrapper delegates to a fixed-search-path private function. All methods derive identity, role, active membership and station scope server-side. Only the authenticated API role may invoke the gateway. The gateway returns the station and caller identities, products, accounts, drivers, requests, bills, shifts and entries for the permitted scope. Attendants have no account list and drivers receive no balance.

| Action | Payload in addition to stationId and key |
| --- | --- |
| product | Owner supplies name, nozzle, rate, opening stock and optional capacity. Capacity and stock are in millilitres. Each nozzle has its own allocation. For a shared tank, split its capacity and opening inventory among nozzles. |
| price, policy | Owner supplies productId and rate for a price change, or limit to set manager ceiling. Ceiling starts at zero. |
| customer | Owner or manager supplies name, phone and limit. Interest starts disabled. |
| terms | Owner supplies customerId, limit, rateBps, dueDays and graceDays. Optional targetAvailable must equal the new limit less current principal and reserved credit. Rate and grace apply from the next local day. |
| adjust_principal | Owner supplies customerId, expectedPrincipal, desired principal and a reason of 5–160 characters. The previous balance must still match and outstanding plus reservations must fit within the limit. |
| driver, toggle_driver | Customer or station administrator adds name, phone, customerId and optional transactionLimit and dailyLimit. Toggle uses id and active. |
| driver_limits | Customer for their account, manager or owner supplies driver id and both transactionLimit and dailyLimit. Null means no separate driver cap. Zero blocks spending. |
| preapprove | Customer chooses driverId (null for self), productId, vehicle, amount and minutes (15–1440). Returns id and a one-time code. Repeating the same command returns only the id. |
| cancel_advance | Customer supplies the unused approval id. Releases reserved credit. |
| find_advance | Staff supply exact account phone and one-time code, without a key. Returns matching approvals only. |
| redeem | Staff supply id, vehicle and either a fresh QR token or phone plus code. Success starts dispensing for that staff member and shift. |
| link | Match a confirmed Auth phone to a registered CUSTOMER or DRIVER. Owner can also assign a new MANAGER or ATTENDANT with name, phone and role. Existing memberships are never elevated. |
| access | Read-only check with stationId and no key. Returns the current userId, role and stationId or BUNK_NO_ACCESS. |
| set_access | Owner sends the Auth user id as id and a boolean active. The station must have no open shift or active fill for this person. The command records an audit event and replay receipt. |
| issue_qr, revoke_qr | Customer or driver rotates or revokes their own credential. Only the initial successful issue returns the secret token. Rotate after a lost response. |
| lookup | Staff supply token without a key. Returns a minimal account projection. |
| request | Staff supply token, vehicle, productId and amount. |
| decide | Customer supplies request id and boolean approve. Approval reserves the maximum until five minutes after request creation. |
| start_fill | Original staff member supplies id before dispensing. Credit stays reserved until completion or administrator exception. |
| cancel_fill | Manager or owner supplies id and label explaining cancellation. Confirm no fuel is unaccounted for first. |
| sale | productId, nozzle, volume, amount, method and optional vehicle. CREDIT requires requestId, matching vehicle and DISPENSING. CASH, UPI, BANK and CARD use external payment confirmation. Digital methods require a unique reference. |
| repay | customerId, principal, interest, method and digital reference where applicable. Cash may include driverId. Attendants need a fresh QR lookup for the same account in their open shift. A match expires in five minutes or after one successful payment. Retrying with the same command key returns the original outcome. |
| open_shift, close_shift, verify_shift | Open with nozzle, opening and float. Submit id, closing and cash. Manager verifies by id. Variance requires owner verification. Attendants need an open shift to bill. |
| entry | kind, label and amount for EXPENSE, PURCHASE or SUPPLIER_PAYMENT. PURCHASE also takes productId and volume. Use a consistent supplier name in label. CHECK_IN, CHECK_OUT, DISPUTE and DAY_CLOSE are zero-value events. |

`customerId` in this RPC always denotes a credit account UUID. Digital receipts record manually verified settlements. They do not initiate money transfers. Bills and journal entries are append-only. A day close blocks new posting at that station through local midnight.

## Advance approvals and balances

Customer approval reserves the maximum charge against both the account and driver limits. An ordinary QR lookup includes `advances` for that exact driver or account holder. Staff confirm the vehicle, use the approved nozzle, and bill actual volume at the approved rate. An active driver without a linked login can use the one-time code issued by the customer. The station must be online. The code is shown once and should be shared privately. If lost, cancel the approval and issue another. Phone number, name and registration alone never authorize a charge. Without a prior approval, the customer must sign in to authorize credit or the station may record a paid sale.

An unused advance survives QR replacement and day closing until its deadline. Staff cannot redeem it while a day is closed. Suspending a driver or an account cancels unused grants. Redemption rechecks limits and eligibility under the station lock. An in-progress fill holds its reservation past the deadline until billed or cancelled by an administrator. Codes never appear in the state or the ledger.

Owner corrections create balanced, dated ledger entries and a reason in `state.adjustments` visible to the customer and station administrators. Positive differences enter the principal calculation on the adjustment date and decreases reduce oldest principal first. These corrections leave fuel, cash, collections, prior postings and accrued interest unchanged. Record money received with `repay`. Due days and interest grace are separate terms. Available credit excludes unpaid principal and open reservations. Interest is owed separately.

## Local tests and release limits

Only an owner receives `state.accessMembers`, with a user ID, display name, role, active flag and optional last four verified phone digits. Staff changes affect only that station. Customer and driver changes require a single unambiguous organization role at the home station. Other owners, shared or ambiguous assignments and revoked identities cannot be changed here. Pausing removes access on the next database request, even with a valid Auth session. Restoration keeps the same role. A separate driver suspension still applies. An owner pause does not change passwords, delete history or sign out other devices from Auth.

The station state also returns the local time zone. Station admins receive the active team, outstanding supplier balances, and 14 local days of sales, volume, bill counts, collections and repayment counts. These daily aggregates use all station rows independently of feed pagination. Bills include the linked request ID and original approval maximum. Entries include a caller ownership flag for attendance.

For the optional photo feature, create the private `station-proof` Storage bucket with a 400,000-byte limit and only `image/jpeg` allowed. The local definition is in `supabase/config.toml`. In a development project with Storage, apply `supabase/storage/station-proof.sql` once after migrations and bucket creation. Check for overlapping Storage policies first. Run `supabase/storage/check-proof.sql` only on local fake fixtures. Clients compress locally. Owners and managers can attach a single JPEG to a purchase or expense. No public access or overwrites are granted. Test the Storage API itself with synthetic files before a pilot and cover the bucket in the file backup drill.

Run `psql -v ON_ERROR_STOP=1 -f supabase/tests/workflows/bunk.sql` against the local seeded database after migrations. The script runs under the authenticated role, checks all five roles, demands deferred accounting checks and rolls back. No hosted data is needed.

Before production, validate true multi-session behavior and capacity, add edge rate limits for lookup and credential issuance, independently review access and ledger behavior, and reconcile closed-day corrections, processor settlements and inventory adjustments. The snapshot is for interactive use and cannot replace complete paginated ledger exports. No external messaging, billing, migrations of customer data or hosted activation occurs as part of the test.
