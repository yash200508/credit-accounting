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

The optional PostgreSQL integration test needs BUNK_DRILL_PORT and BUNK_DRILL_PASSWORD for a **disposable** PostgreSQL server on 127.0.0.1. It creates a uniquely named fixture database on that server. Dispose of the server after testing.

The forecast is a sensitivity calculation. At 200 bills per day a 365-day year produces 73,000 bills. An illustrative 8,000 indexed bytes per bill consumes 584 MB before legacy history or overhead, which exceeds 500 MB. Load representative synthetic shift, accounting, inventory, audit and reminder records into a test instance. Measure database growth divided by bill count and replace the default. Set --baseline to the starting database size including migrated history. Include attachments, backup reads, application traffic and other projects' shared usage. The illustrative 30 daily credit approvals and receipts cost ₹207 in a 30-day month at ₹0.115 per delivered message, excluding taxes and provider fees. Supply additional OTPs, repayments and reminders via --other-messages. Confirm current rates before activation.

The measure command takes actual dashboard byte counts. It exits 2 at 60%, 75% or 85% utilization. Investigate growth at 60%, plan additional capacity at 75% and escalate at 85% before service is interrupted. Preserve financial history. Free hosting is conditional on demonstrated capacity and recovery.

## Backup runner

Use an existing private backup machine, a mounted off-site destination and a separate recovery machine. Protect mounts, use least privilege, retain immutable versions and validate copies from off site. Never use public CI artifacts or Git for data, secrets or recovery keys.

1. On the separate recovery machine generate an X25519 identity with age-keygen. Back up the private identity offline. Set BUNK_AGE_RECIPIENT on the backup machine to its public age recipient. Give both hosts a separate random 32-byte BUNK_MANIFEST_KEY_HEX via a protected secret store. Anyone with that authentication key could forge a backup. Keep a second protected copy and document rotations.
2. Set BUNK_APPROVED_REF to the reviewed project reference. Configure PGHOST, PGUSER, PGPASSWORD and PGSSLROOTCERT for the approved direct endpoint or Mumbai session pooler, using TLS verify-full and port 5432. No database URI is accepted. BUNK_STORAGE_API_KEY is a server-only Storage credential. Use a private runner with restricted outbound access.
3. Set BUNK_BACKUP_ROOT to the mounted backup folder and place an empty .bunk-offsite marker on the mounted volume. Set BUNK_ALERT_URL to the approved HTTPS webhook accepting a JSON text field. Set BUNK_USAGE_FILE to a protected local JSON dashboard sample with measured_at (ISO 8601 including offset) and egress_bytes (actual billing cycle bytes). Refresh this sample daily. A missing or stale sample raises a failure after the nightly exports.
4. Schedule `python scripts/ops/schedule.py tick` at minute 15 of every hour in Asia/Kolkata, with overlapping launches disabled. At midnight it exports application tables and separately downloads current Storage objects. Other hours export the last three hours of changes, with a full copy of tables lacking timestamps. Deduplicate overlapping deltas by primary key and update time. Deltas cannot recover deletions or arbitrarily late writes. Never replay them automatically. Monitor job exit codes and missing runs independently of the webhook.
5. Recheck bandwidth after the first backup. Daily full database reads plus Storage downloads can exceed egress allowances well before the database fills. Budget capacity for a full month of exports. Never silently discard a failed or incomplete snapshot.

Individual commands are `python scripts/ops/backup.py database ROOT`, `storage ROOT` and `delta ROOT --hours 3`. Each creates an independent folder. The encrypted and HMAC-authenticated manifest is finalized last. Each part is compressed, age-encrypted and checked against its manifest digest. A database bundle records the actual migration list and PostgreSQL CSV from a single repeatable-read transaction across public and app_private tables. It preserves Auth linkage (UUID, email, phone and timestamps). No password hashes, OTPs or sessions are included from auth.users. Storage backup uses [current object metadata](https://supabase.com/docs/guides/storage/schema/design) and [authenticated downloads](https://supabase.com/docs/guides/storage/serving/downloads). Storage versions and project configuration require independent retention.

## Monthly recovery

On the recovery host use a disposable local Supabase instance with the same committed migrations. Configure BUNK_DRILL_PORT, BUNK_DRILL_PASSWORD, BUNK_BACKUP_ROOT, BUNK_APPROVED_REF, BUNK_ALERT_URL, BUNK_MANIFEST_KEY_HEX and BUNK_AGE_IDENTITY_FILE. Keep hosted credentials off this machine. Schedule `python scripts/ops/schedule.py monthly` at 03:45 IST on the first of the month. It checks fresh snapshots, stages the full database into PostgreSQL temporary tables, verifies schema, row counts and transaction-level ledger balances, rolls back, then decrypts and verifies the latest Storage and delta bundles.

```text
python scripts/ops/backup.py verify FOLDER --identity PRIVATE_IDENTITY_PATH
python scripts/ops/backup.py drill DATABASE_FOLDER --identity PRIVATE_IDENTITY_PATH
python scripts/ops/backup.py extract FOLDER --identity PRIVATE_IDENTITY_PATH --output FRESH_PRIVATE_FOLDER
```

Explicit extraction writes sensitive plaintext to numbered files mapped by manifest.json, in record order. Use an encrypted, access-controlled volume. Discard partial output after failure. The drill verifies recoverable data, **not** a complete production rebuild. Before go-live, independently rehearse the migration-based rebuild, FK and role checks, Auth re-enrollment with original IDs, sequence synchronization, Storage bucket permissions and uploads, interest and ledger reconciliation, key rotation, app smoke tests and rollback. Keep scheduled financial posting and messaging disabled during restoration. Get explicit approval for any live changes.

## Legacy history dry run

Use a closed, frozen synthetic copy of credit.db. Never point at an active desktop database. The tool refuses a WAL or active journal and uses SQLite read-only access. Configure the same public recipient and authentication key as above.

```text
python scripts/ops/legacy.py FROZEN_COPY --until-exclusive 2027-01-01 --destination ROOT
python scripts/ops/legacy.py FROZEN_COPY --until-exclusive 2027-01-01 --destination ROOT --target STATEMENTS_JSON
```

The encrypted evidence contains the exact SQLite file, including voided transactions, contacts and history, plus a private per-customer reconciliation report. The expected target JSON is an array of objects with integer legacyId, principalPaise, interestPaise, totalDuePaise, posted, void, debitsPaise and creditsPaise. Use an independently generated destination report. The calculation reproduces the desktop full-history statement's date segment rounding through the last day before the cutover. This is a comparison baseline only. Resolve differences from daily accrual, prior interest collection and grace policies with the owner. Exit 2 flags exceptions. Never post or import based on this report alone.
