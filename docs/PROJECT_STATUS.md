# Bunkwise project status

**23 December 2026 · India · Testing only**

Use the [testing site](https://suryalakshmifuelspoint.dpdns.org/) with invented customers and transactions. The owner can now review Google Form submissions and approve a customer’s opening credit balance. **Business use, real customer imports, paid services and app store publication remain on hold.**

[Illustrated guide for all five roles](user-guide/README.md) · [Customer credit book options](customer-credit-import.md) · [Google Forms setup and recovery](google-forms-inbox.md)

## Latest result on the testing site

The private test form and its response sheet are connected. New rows reach the owner’s inbox under **Accounts → Import old customer accounts**. They become a balance only after the owner reviews and approves them. The owner approved the synthetic **Sample Tungabhadra Sync** account.

| Check | Calculation | Result |
| --- | --- | ---: |
| Principal outstanding | ₹4,000 paper credit less ₹500 already repaid | ₹3,500 |
| Interest outstanding | Interest written in the book | ₹40 |
| Total due | ₹3,500 principal plus ₹40 interest | **₹3,540** |
| Available credit | ₹10,000 limit less ₹3,500 principal, with no active reservations | **₹6,500** |

**All three downloaded CSVs matched the expected entries row by row.** The Paper register shows the historical ₹500 principal payment on 19 December. The Full ledger and December Monthly statement show two opening entries on 23 December, ₹3,500 principal and ₹40 interest. They both close at ₹3,540. Entering the ₹500 again as a new collection would reduce the balance twice.

The test station showed **one new customer and zero pending responses**. The historical payment did not add to current collections. The existing three bills, station journal total and nozzle stocks stayed unchanged. No new payment was posted to this hosted account. The customer has no linked sign-in, so this check used the owner view.

### Repayment and daily interest check

A separate disposable database used the same amounts with a simulated 19 December opening and a 21 December historical payment. These dates deliberately put the 23 December transfer inside the five-day grace period. **These next figures belong only to the simulation.**

| Step | Principal | Interest | Total due | Available |
| --- | ---: | ---: | ---: | ---: |
| Imported opening | ₹3,500 | ₹40 | ₹3,540 | ₹6,500 |
| New payment of ₹510, split ₹500 and ₹10 | ₹3,000 | ₹30 | ₹3,030 | ₹7,000 |
| 23 December, still within grace | ₹3,000 | ₹30 | ₹3,030 | ₹7,000 |
| 24 December, first eligible day | ₹3,000 | ₹31.48 | ₹3,031.48 | ₹7,000 |

The daily charge was ₹3,000 × 18% ÷ 365, rounded to ₹1.48. Repeating the day did not duplicate the charge. The customer view, monthly statement and full ledger agreed, and the archived register was unchanged. Payment days and interest grace are separate settings. The simulation advanced the accounting date locally. It did not verify the hosted scheduler.

This is a one-way transfer. Edits to previously sent sheet cells do not update the ledger. Dismiss an incorrect pending row and send a corrected response. Keep the original sheet and paper records for comparison. Avoid sending the same account through both the inbox and a file upload.

## Milestones

| Date | What changed |
| --- | --- |
| Through August 2026 | The original Java desktop application used a local accounting database. The [Supabase accounting backend](phase-2e-validation-results.md) added an append-only ledger, access by station, separate principal and interest, daily accrual, correction approvals and development recovery checks. |
| 18 December | The [installable web app](../apps/web/README.md) and [Flutter apps](../apps/mobile/README.md) added owner, manager, attendant, customer and driver views, English and Telugu, and light and dark themes. Station screens cover billing, receipts, stock, suppliers, expenses, attendance, shifts and reports. |
| 21 December | Added role-based sign-in, staff access controls, driver management, credit limits, customer approvals in advance and single-use fuel codes. Fixed invalid vehicle acceptance, stale approval countdowns and unclear repayment errors. |
| 22 December | Added configurable overdue controls, [monthly statements and ledger downloads](customer-statements.md), separate test and station builds, and credit book transfers independent of fuel stock or a desktop database. |
| 22–23 December | Added the private Sheets connection, owner inbox, duplicate checks and approval. The test submission reached the inbox and the owner approved the sample above. |

### What the owner can bring across

Choose **complete history**, **opening balance only**, or **opening balance plus later entries** for each customer. Match the name and mobile, or the exact name and full address when the mobile is missing. No account number is required.

Use manual entry, a photo or PDF for visual reference, Excel or CSV, or the connected Google Form. Handwriting recognition is excluded. Managers can prepare drafts in the web app. Only the owner can approve imports.

Keep written interest or, when dated records support it, reconstruct [daily simple interest](interest-rules.md) from eligible unpaid principal after grace. Review both principal and interest separately. The **Paper register** explains the opening figures. The **Full ledger** and **Monthly statement** count those balances once.

## What the checks establish

| Evidence | What passed | Scope |
| --- | --- | --- |
| [Revision 9e83efd](https://github.com/yash200508/credit-accounting/commit/9e83efde06d9a89491ed7a888039ab2a088efee2) | [Client verification](https://github.com/yash200508/credit-accounting/actions/runs/51187713780), [Supabase CI](https://github.com/yash200508/credit-accounting/actions/runs/51187713634) and [Maven CI](https://github.com/yash200508/credit-accounting/actions/runs/51187713513) passed after a rerun. | Automated checks on that revision. The manual development deployment workflow is separate. |
| [Earlier pilot tests](pilot-verification.md) | Five-role isolation, competing writes, duplicate retries, expiry, split repayments, interest calculations and corrections. | Disposable databases and synthetic users. Phone verification and notification delivery used test substitutes. |
| [Credit book tests](../apps/web/tests/credit-book.test.ts) and [database workflows](../supabase/tests/workflows/customer_credit_books.sql) | 60 web tests with 687 assertions and 29 planned checks across four local database workflows passed, plus the separate repayment simulation above. | Disposable PostgreSQL with local substitutes for sign-in and scheduling. The new hosted sample was checked through the owner interface and three downloaded files. |
| [Station walkthrough](user-guide/README.md) | A 100 L delivery increased stock from 3,400 to 3,500 L. A ₹1,000 payment reduced supplier dues from ₹9,000 to ₹8,000. A matching 10 L shift closed. Only the owner could accept a ₹200 shortage. | Local demo in a browser. Phone-sized views and native builds leave physical devices unverified. |
| [Backup and capacity rehearsal](operations-pilot.md) | A synthetic 200-bill day reconciled. An encrypted database restore and a short activity export were checked locally. A year of 73,000 sample bills used about 165 MB in the rehearsal. | Files were simulated. The estimate excludes real history and hosted overhead. Repeated full exports could exceed the free transfer allowance. |

## Next work in priority order

The following checks remain unverified. No failure is implied by an outstanding check.

1. **Check the hosted accounting cycle.** Use a separate test customer with a linked test login. Compare both users’ statements after a fresh split repayment and a scheduled interest posting, then verify the next month’s opening figures. Confirm that retries leave one payment and one charge. Keep the approved example intact as a reference.
2. **Run the [phone checklist](mobile-pilot.md).** Cover all five roles on physical Android and iPhone devices, both languages, larger text, camera scanning, sign-out, network interruption and recovery. A signed iPhone build and private mobile test runner still need verification.
3. **Prove recovery and cost.** Restore the database, identities and private files into a fresh isolated environment. Reconcile the ledger and attachments, test missed backups and alerts, and measure actual traffic and peak load. The ₹0 fixed hosting target is conditional.
4. **Verify [notifications](notifications.md) with permission.** Check phone verification, recovery, consent, reminder timing, opt-out, background push, delivery receipts and spending alerts with approved test recipients. Recording a repayment does not transfer money.
5. **Keep [station release](two-sites.md) separate.** Complete independent security review and reconciliation, document recovery results and get explicit owner approval before provisioning a business environment, moving a domain or importing real records. Keep test users, files and accounts separate from business data.
