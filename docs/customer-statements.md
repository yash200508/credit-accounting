# Monthly statements and ledgers

Open **My account → Statement** as a customer. An owner or manager can select an account in **Accounts** and open **Statement**. The station calendar determines the current month. The arrows move between months. In the web app, the month field also jumps directly to a selected month.

- **Monthly statement** shows the opening amount due, net changes to principal and interest, and the closing amount due. A month without any transactions carries its opening balance forward.
- **Full ledger** covers all posted account activity since the handover, including the opening entries.
- **Paper register** appears for the owner and the linked customer when archived rows exist. It shows the original entries and interest intervals behind the handover. Keep this file separate when adding up what a customer owes. The opening postings already include the old balance.

Choose the CSV download on the website, or **Save or share CSV** in the mobile app. The file uses UTF-8 and the selected language. It contains both the totals and all rows for the selected period, even if the screen displays only the first few. The download is a snapshot. Reopen the statement to include later postings. Store the file privately and check the recipient before sharing.

## How to reconcile a file

1. Start from the opening principal and interest. Add each component's debits and subtract its credits. A repayment split between principal and interest appears on one row.
2. Check the separate closing amounts and their sum. A credit approval reserves spending power. The customer's ledger changes when a bill posts, so unused approvals never increase the amount due.
3. For a paper handover, compare the two closing amounts in the paper register to the corresponding opening postings in the full ledger. Later bills or repayments affect the posted ledger only. If an account came across with only an opening balance, the system cannot reconstruct missing paper entries.
4. For the current month, compare both closing amounts with the same account's current principal and interest after refreshing. A later interest posting or correction can change a previously viewed month. Re-export after the relevant posting jobs finish.

## Data access and consistency

The authenticated `bunk_statement(p_station, p_account, p_month, p_offset)` RPC accepts a station ID, credit account ID, `current`, `YYYY-MM` or `all`, and a zero-based row offset. It groups signed principal and interest receivables by posted transaction, uses the immutable business date, and orders ties by occurrence time, creation time and transaction ID. The original entry and its reversal both remain visible. Access requires the account's home station and either an organization owner, a station manager or the linked active customer.

The separate `bunk_paper_archive(p_station, p_account, p_offset)` RPC reads the paper entries in their original sequence. Access requires an owner or the linked active customer. Neither endpoint allows drivers or attendants to request account histories. Both recheck access on every page. Only the authenticated clients can call the endpoints.

Both clients request pages of up to 500 rows. Posted transactions and archived entries are append-only. The clients reject changes in the total posting count between pages, repeated IDs, missing rows, incorrect account scope or mismatched principal and interest totals. A failed request produces no file. The offline sample has no server postings and illustrates the balances using its local transactions.

Rollback-only SQL checks live in [customer statements](../supabase/tests/workflows/customer_statements.sql) and [paper register](../supabase/tests/workflows/paper_register.sql). Client tests exercise pagination, split allocations, decimal precision, CSV generation and failed exports.
