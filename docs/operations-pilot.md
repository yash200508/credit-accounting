# Low-cost pilot operations

These tools are dormant until an operator configures them. No production resource, credential, paid messaging job, upload, or scheduled task is created by installation. The existing Phase 2E development rehearsal and its hosted validation remain separate.

## Start with synthetic checks

Use a dedicated Python 3.12 environment. Run from the repository root.

```text
python -m pip install -r scripts/ops/requirements.txt
python -m unittest discover -s scripts/ops -v
python scripts/ops/capacity.py forecast --year 2027 --daily 200 --credits 30 --bill-bytes 8000
python scripts/ops/capacity.py measure --database 300000000 --storage 0 --egress 0
```

The PostgreSQL integration tests need BUNK_DRILL_PORT and BUNK_DRILL_PASSWORD for a **disposable** PostgreSQL server on 127.0.0.1, prepared with the three roles below. Each database creation uses a unique name. Dispose of the server after testing.

The forecast is a sensitivity calculation. At 200 bills per day a 365-day year produces 73,000 bills. An illustrative 8,000 indexed bytes per bill consumes 584 MB before legacy history or overhead, which exceeds 500 MB. Load representative synthetic shift, accounting, inventory, audit and reminder records into a test instance. Measure database growth divided by bill count and replace the default. Set --baseline to the starting database size including migrated history. Include attachments, backup reads, application traffic and other projects' shared usage. The illustrative 30 daily credit approvals and receipts cost ₹207 in a 30-day month at ₹0.115 per delivered message, excluding taxes and provider fees. Supply additional OTPs, repayments and reminders via --other-messages. Confirm current rates before activation.

The measure command takes actual dashboard byte counts. It exits 2 at 60%, 75% or 85% utilization. Investigate growth at 60%, plan additional capacity at 75% and escalate at 85% before service is interrupted. Preserve financial history. Free hosting is conditional on demonstrated capacity and recovery.

## Repeat the station rehearsal

Use an isolated, disposable PostgreSQL server on the same machine, with no real data or external jobs. Install the PostgreSQL package containing pgcrypto. On a fresh server, create three empty fixture roles once.

```sql
create role anon;
create role authenticated;
create role service_role;
```

Set BUNK_DRILL_PORT and BUNK_DRILL_PASSWORD for that server's postgres user. Run `python scripts/ops/rehearse.py` from the repository root with the dependencies above. The script connects only to 127.0.0.1, creates a unique database from template0, and leaves that database on the disposable server for inspection. Dispose of the server after use. Never run pilot_day.sql on its own.

The script applies the repository migrations and seed with local stand-ins for Auth and the cron scheduler. It runs one synthetic day through the station functions with all five roles, 85 cash sales, 85 UPI sales and 30 approved credit sales. It collects the full credit principal, closes a shift, records a purchase and expense, closes the day and verifies station totals. Notification rows stay in a local queue. The one-day recovery drill verifies an encrypted snapshot against temporary PostgreSQL tables, reconciles the ledger and checks a separate three-hour export.

For capacity, the script populates indexed copies of the growing tables with 365 days of the sample activity. It remaps identifiers, advances dates and checks the resulting 73,000 bills and ledger balance. The database size includes the original sample, indexes and the PostgreSQL catalog. This measures storage for an illustrative workload. It does not measure concurrent performance, platform overhead, dead tuples from ongoing updates, attachments, migrated history, overdue interest or live notification delivery.

The output includes raw CSV bytes per full export and repeated bytes per delta for growing tables that require full coverage. The 30-day figure assumes the year-end volume, one full export per day and 23 overlapping deltas per day with the default settings. It omits traffic from recent writes, other tables, normal usage, TLS and files. Client-side compression happens after the database transfer. Confirm billed egress with the provider before enabling any scheduled exports.

One local PostgreSQL 19 run with 31 migrations restored 44 tables from the encrypted day and verified 44 tables in the three-hour export. The measured year-end database was 165.20 MB including a 17.83 MB baseline. A full export of the projected tables alone read 140.26 MB. Repeated reads of growing tables accounted for 98.42 MB per hourly delta. At that volume the default schedule would read at least 72.12 GB in 30 days. The optional comparison below reduced the affected portion of one delta to 677,994 CSV bytes plus 971 digest rows after one extra day. Thirty full exports alone would still read 4.21 GB, leaving little room in the 5 GB planning allowance. Measure hosted usage before enabling the schedule.

## Lower-traffic delta option

Set `BUNK_COMPARE_PAGES=1` on the backup runner before taking the nightly full backup. Each daily snapshot still contains every application row. An authenticated `pages.idx` sidecar holds keyed group fingerprints and encrypted-file checksums. Retain it on the protected backup volume. It is optional for restoring the full snapshot.

The default delta copies all mutable tables in full. A shift closed today may have opened weeks ago, and even an update timestamp can miss device-token changes. Only the explicitly listed append-only posting tables in `pages.py` use the three-hour creation window. The Auth linkage subset always gets a full copy.

With comparison enabled, the runner compares eight-page groups of mutable and untimestamped tables against the latest completed daily snapshot for the same project, migration set and encryption recipient. It computes fingerprints and copies changed groups in one repeatable-read transaction. New rows, backdated events, moves or edits can cause whole groups to be copied. Each hourly comparison uses the daily snapshot as its base, independent of intervening deltas. Retain that exact base with every dependent delta in the same parent directory. CLI verification, extraction and monthly checks verify the named base. If the base is missing, over 26 hours old, encrypted for another recipient, has an invalid index or fails integrity checks, mutable and untimestamped tables are copied in full. Take a new full snapshot after key rotation.

This option trades bandwidth for database scans and a local read of the prior full archive each hour. Measure runner read costs and database time on a disposable test setup before scheduling. During recovery of compared tables, start with the named daily snapshot and apply only the latest relevant comparison by primary key. For time-windowed tables, reconcile all overlapping deltas in order. Physical row positions are never recovery identifiers. This option does not track deletions.

## Backup runner

Use an existing private backup machine, a mounted off-site destination and a separate recovery machine. Protect mounts, use least privilege, retain immutable versions and validate copies from off site. Never use public CI artifacts or Git for data, secrets or recovery keys.

1. On the separate recovery machine generate an X25519 identity with age-keygen. Back up the private identity offline. Set BUNK_AGE_RECIPIENT on the backup machine to its public age recipient. Give both hosts a separate random 32-byte BUNK_MANIFEST_KEY_HEX via a protected secret store. Anyone with that authentication key could forge a backup. Keep a second protected copy and document rotations.
2. Set BUNK_APPROVED_REF to the reviewed project reference. Configure PGHOST, PGUSER, PGPASSWORD and PGSSLROOTCERT for the approved direct endpoint or Mumbai session pooler, using TLS verify-full and port 5432. No database URI is accepted. BUNK_STORAGE_API_KEY is a server-only Storage credential. Use a private runner with restricted outbound access.
3. Set BUNK_BACKUP_ROOT to the mounted backup folder and place an empty .bunk-offsite marker on the mounted volume. Set BUNK_ALERT_URL to the approved HTTPS webhook accepting a JSON text field. Set BUNK_USAGE_FILE to a protected local JSON dashboard sample with measured_at (ISO 8601 including offset) and egress_bytes (actual billing cycle bytes). Refresh this sample daily. A missing or stale sample raises a failure after the nightly exports.
4. Schedule `python scripts/ops/schedule.py tick` at minute 15 of every hour in Asia/Kolkata, with overlapping launches disabled. At midnight it exports application tables and separately downloads current Storage objects. Other hours export three hours of append-only postings plus full or compared tables as described above. Deltas cannot recover deletions or arbitrarily late postings. Never replay them automatically. Monitor job exit codes and missing runs independently of the webhook.
5. Recheck bandwidth after the first backup. Daily full database reads plus Storage downloads can exceed egress allowances well before the database fills. Budget capacity for a full month of exports. Never silently discard a failed or incomplete snapshot.

Individual commands are `python scripts/ops/backup.py database ROOT`, `storage ROOT` and `delta ROOT --hours 3`. Each creates an independent folder. The encrypted and HMAC-authenticated manifest is finalized last. Each part is compressed, age-encrypted and checked against its manifest digest. A database bundle records the actual migration list and PostgreSQL CSV from a single repeatable-read transaction across public and app_private tables. It preserves Auth linkage (UUID, email, phone, verification, suspension and deletion dates). No password hashes, OTPs or sessions are included from auth.users. Storage backup uses [current object metadata](https://supabase.com/docs/guides/storage/schema/design) and [authenticated downloads](https://supabase.com/docs/guides/storage/serving/downloads). Storage versions and project configuration require independent retention.

Take both nightly snapshots while the station is quiet. The database manifest records sequence counters, a digest covering each account's principal, interest, credit limit and available credit before reservations, and a digest of the Storage inventory. The file manifest must match that inventory exactly. If uploads overlap the snapshots, rerun both jobs and investigate any missing file instead of combining different sets. Keep each project's backup root, credentials, alert configuration and encryption keys separate. Retain the matching migration files and release commit with the recovery procedure.

## Original paper scans

For authorized stations using original scans, create a **private** bucket named `station-register` through the Storage API. Set the maximum object size to 10,485,760 bytes and allow exactly `image/jpeg`, `image/png` and `application/pdf`. Apply [station-register.sql](../supabase/storage/station-register.sql) after the register migrations. If recording the optional policy as a managed migration, use version `20261222175540` so the isolated rebuild recognizes it. Check that other Storage policies are restricted to their own buckets. Leave the separate `station-proof` purchase and expense bucket unchanged.

The active organization owner can upload and read the originals only once the station has a committed handover. The path is `<station UUID>/<lowercase SHA-256 of file bytes>.jpg`, `.png` or `.pdf`. The policy checks the path, station and role. The backup job independently checks the digest, reported type and size. It rejects mismatches and the restore verifies each object's link to a handover. The filenames contain no customer names or numbers. Staff and customers have no scan access. App users cannot replace or delete originals. Keep the paper source until the owner has compared the expected pages with the archived ones and verified an off-site copy. An inventory of uploaded files cannot establish that every paper page was photographed.

## Monthly recovery

On a separate recovery host use a disposable PostgreSQL cluster bound to 127.0.0.1 with a local postgres administrator, pgcrypto and btree_gist available and three NOLOGIN roles named anon, authenticated and service_role. Use a fresh encrypted volume including the OS temporary directory. Keep hosted credentials off this machine. Check out the matching application migrations. Configure BUNK_DRILL_PORT, BUNK_DRILL_PASSWORD, BUNK_BACKUP_ROOT, BUNK_APPROVED_REF, BUNK_ALERT_URL, BUNK_MANIFEST_KEY_HEX and BUNK_AGE_IDENTITY_FILE. Schedule `python scripts/ops/schedule.py monthly` at 03:45 IST on the first of the month and check its exit status independently. Test the alert destination with operator approval.

The monthly job uses the newest completed full database, Storage and delta folders less than 30 hours old. It checks their project reference and matches the database and file inventories. Old full backups without recovery controls can still be extracted, but require a new full export for this check. The job builds a new database from the SQL migrations without seeding or running a scheduler. It copies all application tables and the Auth identity subset, checks row counts, revalidates every foreign key, reconciles every ledger posting and each account balance digest, and verifies the next sequence values. It compares the stored register digest and each account's paper lines with its opening balances. It reconstructs private files under generated names, reads them back, checks their station and register, purchase or expense links, and loads the committed policies into a local Storage catalog stand-in. Unknown buckets fail closed. The job rolls back the data, verifies the latest delta and checks any required page base. Dispose of the entire scratch cluster after the run. An empty migrated database remains and rollback alone cannot clear data from disk or WAL.

To exercise this with synthetic data alone, set just the disposable server's BUNK_DRILL_PORT and BUNK_DRILL_PASSWORD. Run `python -m unittest discover -s scripts/ops -p test_recovery.py -v`. Check that the test ran without skips. This test creates distinct source and recovery databases. It checks the five role views through the station RPC and private proof policy, 200 bills, 30 credit purchases, a partial repayment, closing stock and file bytes. A second station enters three paper ledger lines through the owner's review and posting actions. The test checks the recovered register, principal, interest, available credit and access restrictions. It also tests wrong project, changed object version and damaged ciphertext. Supabase CI separately tests a private upload, encrypted recovery to another private path, and read permissions through the local HTTP API.

```text
python scripts/ops/backup.py verify FOLDER --identity PRIVATE_IDENTITY_PATH
python scripts/ops/backup.py drill DATABASE_FOLDER --identity PRIVATE_IDENTITY_PATH
python scripts/ops/backup.py extract FOLDER --identity PRIVATE_IDENTITY_PATH --output FRESH_PRIVATE_FOLDER
```

Explicit extraction writes sensitive plaintext to numbered files mapped by manifest.json, in record order. Use an encrypted, access-controlled volume. Discard partial output after failure. The individual `drill` command is a quick temporary-table check. Use the monthly job for the isolated full application rehearsal.

Before go-live, rehearse a second recovery from actual off-site backups under separate authorization. Check Auth re-enrollment with original IDs and fresh phone verification, suspension records, project configuration and secrets, Storage uploads and role permissions, latest delta reconciliation and rollback. Compare each closing balance, stock, payments, shift readings and cutover totals with independent records. Record the recovery duration and the last recoverable posting time. Keep logins, scheduled financial posting, notification dispatch and old push tokens disabled until the owner reviews outstanding work and approves reopening. The application drill does not restore hosted Auth credentials, provider infrastructure or deployment configuration. It does not automatically replay deltas or send customer messages.

## Legacy history dry run

To rehearse without opening any user database, run `python -m unittest discover -s scripts/ops -p test_legacy.py -v`. This creates temporary SQLite fixtures and disposable encryption keys. It matches three customer IDs to independently calculated balances, tests same-day ordering and voids, restores the encrypted copy and repeats the comparison. It also checks duplicate IDs, normalized phone collisions, missing or mismatched target rows, changed files, damaged archives and invalid dates or amounts. No customer accounts are created or linked.

Use a closed, frozen synthetic copy of credit.db. Never point at an active desktop database. The tool refuses a WAL or active journal and uses SQLite read-only access. Configure the same public recipient and authentication key as above.

```text
python scripts/ops/legacy.py FROZEN_COPY --until-exclusive 2027-01-01 --destination ROOT
python scripts/ops/legacy.py FROZEN_COPY --until-exclusive 2027-01-01 --destination ROOT --target STATEMENTS_JSON
```

The encrypted evidence contains the exact SQLite file, including voided transactions, contacts and history, plus a private per-customer reconciliation report. The expected target JSON is an array of objects with integer legacyId, principalPaise, interestPaise, totalDuePaise, posted, void, debitsPaise and creditsPaise. Use an independently generated destination report. The calculation reproduces the desktop full-history statement's date segment rounding through the last day before the cutover. This is a comparison baseline only. Resolve differences from daily accrual, prior interest collection and grace policies with the owner. Exit 1 indicates a failed analysis, including ambiguous source IDs or multiple rates. Exit 2 flags reconciliation exceptions. Exit 0 confirms a comparison only when the summary also contains `"compared": true`. Never post or import based on this report alone.
