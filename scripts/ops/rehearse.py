"""Measure a synthetic station on a disposable loopback PostgreSQL server."""
from __future__ import annotations

import calendar
import json
import os
from pathlib import Path
import secrets
import tempfile
import uuid

import psycopg
from psycopg import sql
from pyrage import x25519

import backup
import bundle
import capacity
import pages


ROOT = Path(__file__).resolve().parents[2]
YEAR = 2027
TABLES = {
    "app_private": ["bunk_bills", "bunk_commands", "bunk_entries", "bunk_journal",
                    "bunk_receipts", "bunk_requests", "bunk_shifts", "notification_outbox"],
    "public": ["audit_events", "customer_repayments", "fuel_credit_sales",
               "idempotency_keys", "ledger_entries", "ledger_transactions", "repayment_allocations"],
}


def new_database():
    """Never use a supplied database name, hosted credentials or an existing station."""
    name = "bunk_rehearsal_" + uuid.uuid4().hex
    with backup.local() as admin:
        admin.autocommit = True
        ok = admin.execute("""
            select inet_server_addr()='127.0.0.1'::inet and
                   (select count(*)=3 from pg_roles where rolname in ('authenticated','anon','service_role'))
        """).fetchone()[0]
        bundle.require(ok, "Expected a disposable local server with the three fixture roles")
        admin.execute(sql.SQL("create database {} template template0").format(sql.Identifier(name)))
    return psycopg.connect(dbname=name, host="127.0.0.1", hostaddr="127.0.0.1", user="postgres",
                           port=int(os.environ["BUNK_DRILL_PORT"]), password=os.environ["BUNK_DRILL_PASSWORD"],
                           sslmode="disable", connect_timeout=5)


def migrate_empty(conn):
    # Local substitutes for platform-owned objects only. Never installed as migrations.
    conn.execute("""
        create schema auth;
        create schema extensions;
        create schema cron;
        create extension pgcrypto with schema extensions;
        create function cron.schedule(text,text,text) returns bigint language sql as 'select 1::bigint';
        grant usage on schema auth, extensions to authenticated,anon,service_role;
        create table auth.users (
            id uuid primary key, instance_id uuid, email text, phone text, phone_confirmed_at timestamptz,
            email_confirmed_at timestamptz, aud text, role text, encrypted_password text,
            raw_app_meta_data jsonb, raw_user_meta_data jsonb, created_at timestamptz,
            updated_at timestamptz, deleted_at timestamptz, banned_until timestamptz
        );
        create function auth.uid() returns uuid language sql stable as $$
            select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
        $$;
        create schema supabase_migrations;
        create table supabase_migrations.schema_migrations(version text primary key);
    """)
    conn.commit()
    for path in sorted((ROOT / "supabase/migrations").glob("*.sql")):
        body = path.read_text(encoding="utf-8").replace(
            "create extension if not exists pg_cron with schema pg_catalog;", "")
        conn.execute(body)
        conn.execute("insert into supabase_migrations.schema_migrations values (%s)", (path.name.split("_")[0],))
        conn.commit()


def initialize(conn, *, partial_repayment=False):
    migrate_empty(conn)
    conn.execute((ROOT / "supabase/seed.sql").read_text(encoding="utf-8"))
    conn.execute("create temp table bunkwise_synthetic_rehearsal(marker boolean)")
    if partial_repayment:
        conn.execute("insert into bunkwise_synthetic_rehearsal values(true)")
    conn.execute(Path(__file__).with_name("pilot_day.sql").read_text(encoding="utf-8"))
    stats = conn.execute("""
        select count(*), count(*) filter (where method='CREDIT'), sum(amount_paise), sum(volume_ml),
               (select count(*) from app_private.bunk_shifts where status='CLOSED'),
               (select stock_ml from app_private.bunk_products),
               (select sum(amount_paise) from app_private.bunk_entries where kind='REPAYMENT')
        from app_private.bunk_bills
    """).fetchone()
    paid = 850000 if partial_repayment else 900000
    bundle.require(stats == (200, 30, 9400000, 940000, 1, 2000000, paid), "Unexpected shift totals")
    conn.commit()


def recovery(conn):
    key = x25519.Identity.generate()
    os.environ.update(BUNK_MANIFEST_KEY_HEX=secrets.token_hex(32), BUNK_AGE_RECIPIENT=str(key.to_public()))
    with tempfile.TemporaryDirectory() as root:
        folder = backup.export_tables(conn, Path(root), "synthetic")
        conn.commit()
        recovered = backup.drill(conn, folder, key)
        delta = backup.export_tables(conn, Path(root), "synthetic", 3)
        conn.commit()
        records = bundle.verify(delta, key)["records"]
        counts = {r["table"]: r["rows"] for r in records}
        bundle.require(counts["bunk_bills"] == 200 and counts["ledger_transactions"] == 31 and
                       counts["ledger_entries"] == 62, "Incomplete incremental export")
        return {"restored_tables": recovered, "delta_tables": len(records),
                "delta_bills": counts["bunk_bills"], "delta_ledger_entries": counts["ledger_entries"]}


def scaled_column(key, dtype):
    """Shift event timestamps and remap sample transaction keys while keeping dimensions fixed."""
    field = sql.Identifier("src", key)
    if dtype == "uuid" and key not in {
        "organization_id", "station_id", "credit_account_id", "customer_id", "driver_id", "account_id",
        "actor", "actor_user_id", "recipient", "created_by", "verified_by", "credential_id", "fuel_product_id",
    }:
        return sql.SQL("md5({}::text || d.n::text)::uuid").format(field)
    if key == "id" and dtype == "int8":
        return sql.SQL("{} + 1000000::bigint * d.n").format(field)
    if dtype == "date":
        return sql.SQL("{} + d.n").format(field)
    if dtype in ("timestamp", "timestamptz"):
        return sql.SQL("{} + d.n * interval '1 day'").format(field)
    if key == "reference":
        return sql.SQL("{} || '-' || d.n").format(field)
    return field


def projection_insert(ns, name, schemas):
    source, target = sql.Identifier(ns, name), sql.Identifier("projection", name)
    fields = sql.SQL(",").join(scaled_column(k, t) for k, t in schemas[ns, name].items())
    condition = sql.SQL("where src.action <> 'fixture.created'") if name == "audit_events" else sql.SQL("")
    return sql.SQL("""
        insert into {} select {} from generate_series(%s::int, %s::int) d(n)
        cross join {} src {}
    """).format(target, fields, source, condition)


def measure_pages(conn, day):
    """Compare year-end exports before and after one more day, then discard that day."""
    key = secrets.token_bytes(32)
    schemas = backup.schema(conn)
    transfer, rows = 0, 0
    for ns, name in sorted((ns, name) for ns, names in TABLES.items() for name in names
                           if not pages.windowed(ns, name, schemas[ns, name])):
        previous = pages.fingerprints(conn, "projection", name, key)
        conn.execute(projection_insert(ns, name, schemas), (day, day))
        current = pages.fingerprints(conn, "projection", name, key)
        stmt = sql.SQL("copy (select src.* from {} src {} ) to stdout with (format csv, encoding 'UTF8')").format(
            sql.Identifier("projection", name), pages.changed(current, previous))
        with conn.cursor() as cur, cur.copy(stmt) as stream:
            transfer += sum(len(chunk) for chunk in stream)
        rows += len(current)
    conn.rollback()
    return {"csv_bytes": transfer, "digest_rows": rows}


def scale(conn):
    # The original station and its constraints stay intact. Only projected tables
    # receive set-based inserts. PostgreSQL maintains their real indexes as they grow.
    schemas = backup.schema(conn)
    conn.execute("create schema projection")
    inserts = []
    for ns, names in TABLES.items():
        for name in names:
            source, target = sql.Identifier(ns, name), sql.Identifier("projection", name)
            conn.execute(sql.SQL("create unlogged table {} (like {} including indexes)").format(target, source))
            inserts.append(projection_insert(ns, name, schemas))
    conn.commit()
    baseline = conn.execute("select pg_database_size(current_database())").fetchone()[0]
    first, months = 0, []
    for month in range(1, 13):
        end = first + calendar.monthrange(YEAR, month)[1]
        for insert in inserts:
            conn.execute(insert, (first, end - 1))
        conn.commit()
        size = conn.execute("select pg_database_size(current_database())").fetchone()[0]
        months.append({"month": month, "bills": 200 * end, "database": capacity.usage(size, 0, 0)["database"]})
        first = end
    volumes = conn.execute("""
        select count(*), count(*) filter (where method='CREDIT'), sum(amount_paise), sum(volume_ml)
        from projection.bunk_bills
    """).fetchone()
    bundle.require(volumes == (200 * first, 30 * first, 9400000 * first, 940000 * first), "Bill count mismatch")
    invalid = conn.execute("""
        select 1 from projection.ledger_transactions t full join projection.ledger_entries e
            on t.id=e.transaction_id
        group by t.id, t.amount_paise
        having t.id is null or count(e.id)<2 or
            coalesce(sum(e.amount_paise) filter(where direction='DEBIT'),0) <> t.amount_paise or
            coalesce(sum(e.amount_paise) filter(where direction='CREDIT'),0) <> t.amount_paise
        limit 1
    """).fetchone()
    bundle.require(not invalid, "Projected ledger does not balance")
    # Reads on the wire precede client-side compression. This lower bound omits the
    # base tables, recent timestamped changes, TLS overhead and attachment downloads.
    full, repeated = 0, 0
    for ns, names in TABLES.items():
        for name in names:
            stmt = sql.SQL("copy {} to stdout with (format csv, encoding 'UTF8')").format(
                sql.Identifier("projection", name))
            with conn.cursor() as cur, cur.copy(stmt) as stream:
                size = sum(len(chunk) for chunk in stream)
            full += size
            if not pages.windowed(ns, name, schemas[ns, name]):
                repeated += size
    return {"baseline_bytes": baseline, "months": months, "credit_bills": volumes[1],
            "year_end_csv_bytes": full, "repeated_bytes_per_delta": repeated,
            "changed_groups_after_extra_day": measure_pages(conn, first),
            "year_end_30_day_backup_read_floor": 30 * (full + 23 * repeated)}


if __name__ == "__main__":
    with new_database() as db:
        initialize(db)
        result = dict(engine=db.info.server_version, migrations=len(backup.migrations(db)),
                      database=db.info.dbname, year=YEAR)
        db.commit()
        result["synthetic_day"] = recovery(db)
        result["projection"] = scale(db)
        print(json.dumps(result, indent=2))
