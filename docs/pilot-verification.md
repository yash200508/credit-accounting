# Bunkwise pilot verification

21 December 2026 · Synthetic records only · Production and migration on hold

## What changed

- A credit request requires a registration in the supported state or BH format. Examples include `AP 16 AB 2486` and `24 BH 1234 AA`. A walk-in may omit the plate. The web app, Flutter app and database reject `X` and malformed plates. Format validation cannot verify ownership or actual registration. Temporary and special formats need separate rules before use.
- A pending or approved request expires at its deadline. The list, detail, counters and credit reservation update without a manual refresh. A fill that started before expiry can still be billed once for the approved vehicle and within the authorized amount.
- Repayments check principal and interest separately. English and Telugu guidance shows the applicable limit. Entering too much leaves the form editable. The server still checks the latest balance when two people collect at the same time.

## Results

| Check | Evidence and boundary |
| --- | --- |
| Browser | 16 unit tests and 28 Chrome cases across desktop and phone viewports passed. All 28 passed again on the static HTTPS demo. Covered all roles, simulated camera, offline launch, themes, Telugu, expiry, repayments, receipts, stock, reports and closing. A slow first load exposed a race in the test's menu selection. The test now waits for the visible control. |
| Server | [Disposable Supabase run](https://github.com/yash200508/credit-accounting/actions/runs/50852946237) passed all 597 database assertions in nine suites. A fresh local stack applied all 32 migrations. Signed-in HTTP requests used five separate users. Each was denied access to a second station. Anonymous station access and unauthorized private photo reads were rejected. |
| Mobile | All 44 Flutter unit and widget tests passed. They cover all five sample roles, both languages, small screens, approval deadlines, partial and split payments, QR collection, protected history, supplier balances and shift review. Tests inject stale-balance errors to verify that recovery requires a new confirmation. The [client workflow](https://github.com/yash200508/credit-accounting/actions/workflows/bunkwise-clients.yml) also builds a debug APK and compiles the unsigned iOS app. |
| Authentication | The first sign-in rehearsal used email. Switching to phone sign-in exposed a disabled test provider. A local test code and a no-delivery hook let five users sign in by phone. Supabase then correctly rejected a weak reset password that the original eight-character forms would allow. Both clients now request at least 12 characters with uppercase, lowercase, a digit and a symbol when creating or changing a password. The server test passed simulated verification, weak-password rejection, password change, old-password rejection and sign-in with the replacement. Existing password sign-in rules are unchanged. |
| Concurrency | Eleven coordinated PostgreSQL scenarios covered competing credit posts, repayments, driver changes, interest and corrections. Separate concurrent HTTP requests with identical keys returned the same sale or payment receipt. Altered payloads using a completed key were rejected. |
| Interest | Tests exercised accrual, grace dates, repayment timing, reversals, interest-only and split payments. After a cash split the test account owed ₹700 principal and ₹300 interest. The UPI split rejected ₹300.01 interest even though the total would fit. A retry with ₹125 principal and ₹25 interest left ₹575 and ₹275 respectively. Only the ₹125 increased available credit. No settlement provider was called. |
| Notifications | Seven mocked transport tests, local queue tests and a restricted worker test passed. These covered consent, duplicate suppression, opt-out, Telugu templates, budget alerts, signed OTP hooks and ambiguous delivery outcomes. Scheduler registration was checked. No external message was sent and no scheduled run was observed over time. |
| Legacy history | [Desktop build](https://github.com/yash200508/credit-accounting/actions/runs/50849032024) passed 37 tests. A separate synthetic SQLite comparison covered three profiles, Telugu, six transactions, voids, rounding, duplicates, invalid data, mismatched targets and a changing source. The encrypted copy reconciled after restoration. No customer history was read or imported. |
| Recovery | 14 Python tests passed with a disposable local PostgreSQL instance. A 200-bill day with 30 approved credit sales reconciled. A separate encrypted restore checked 44 tables and the three-hour export included all 200 bills and 62 ledger entries. File storage used a mock. This drill restored data into temporary tables and excluded passwords and sessions. |

## Server replay of the sample

The local Auth and REST checks in [verify_local_station.py](../scripts/verify_local_station.py) use synthetic users. The web demo is independent of this database.

1. A 100 L purchase brought stock from 3,400 to 3,500 L. A ₹1,000 payment brought the supplier balance from ₹9,000 to ₹8,000. The server rejected an additional ₹8,000.01 payment.
2. A ₹500 cash bill at ₹106/L took 4.717 L. A ₹500 approval blocked 9 L. A 4 L credit sale reduced stock by 4 L and available credit by ₹424. It left collections unchanged. A second start or bill failed as intended.
3. The fixture started at zero debt, so a second 10 L credit purchase raised principal to ₹1,484. A ₹1,000 repayment left ₹484 due. Both cash and UPI attempts for ₹484.01 were rejected. The corrected ₹484 UPI entry succeeded with the same scanned account and reference. The final balance was zero with ₹1,484 collected.
4. The manager closed the matched shift. A separate 10 L sale with a meter reading 1 L high and cash ₹100 short required the owner. The review retained both discrepancies.

## Capacity and remaining work

The [rehearsal](operations-pilot.md) populated indexed copies of growing tables for 365 days on PostgreSQL 19, with 73,000 bills including 10,950 on credit. The measured database size was 165,036,559 bytes. This estimate excludes real history, files, normal update overhead and hosted platform differences.

At that volume a full CSV export of the growing tables was 140,564,357 bytes. Thirty daily exports alone would read about 4.22 GB. The default repeated exports plus 23 overlapping deltas per day would read at least 72.16 GB in 30 days. The optional changed-group comparison read about 0.68 MB of changed CSV data after an extra day, plus comparison traffic. It requires a retained full snapshot. Verify metered egress and restore a full off-site chain with files before accepting a zero-cost target.

**Still unverified** — Physical Android and iPhone use, device cameras and background push, live OTP and WhatsApp delivery, payment settlement, uninterrupted scheduled backups and alerts, complete off-site recovery into a fresh hosted project, peak load and independent security review. Browser checks used sample data and server checks used HTTP and SQL. Full connected-client field testing remains open.

**On hold** — Production resources, real data import, paid messaging, store publication, live operations and any change to the existing hosted database require separate approval.
