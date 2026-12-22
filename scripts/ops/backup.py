"""Offline-first recovery tools for a single approved Supabase project."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import quote

import psycopg
from psycopg import sql

import pages
from bundle import Bundle, auth_key, identity, open_bundle, read_blocks, require, verify


def hosted():
    ref = os.environ["BUNK_APPROVED_REF"]
    require(re.fullmatch(r"[a-z0-9]{20}", ref), "Invalid approved project")
    host = os.environ["PGHOST"]
    user = os.environ["PGUSER"]
    direct = host == f"db.{ref}.supabase.co"
    pooler = re.fullmatch(r"aws-[0-9]+-ap-south-1\.pooler\.supabase\.com", host)
    require((direct and user == "postgres") or (pooler and user == f"postgres.{ref}"),
            "Unexpected database host or user")
    require(not any(os.getenv(k) for k in ("PGHOSTADDR", "PGSERVICE", "PGOPTIONS")), "Unexpected libpq override")
    return psycopg.connect(
        dbname="postgres", host=host, port=5432, user=user, password=os.environ["PGPASSWORD"],
        sslmode="verify-full", sslrootcert=os.environ["PGSSLROOTCERT"], connect_timeout=15,
        options="-c default_transaction_read_only=on -c statement_timeout=180000",
    )


def local():
    return psycopg.connect(
        host="127.0.0.1", hostaddr="127.0.0.1", port=int(os.environ["BUNK_DRILL_PORT"]),
        dbname="postgres", user="postgres", sslmode="disable",
        password=os.environ["BUNK_DRILL_PASSWORD"], connect_timeout=5,
    )


def migrations(conn):
    versions = [row[0] for row in conn.execute(
        "select version from supabase_migrations.schema_migrations order by version")]
    require(versions, "Missing database migrations")
    return versions


def schema(conn):
    tables = {}
    # Root tables only. A SELECT from a partitioned parent includes all partitions.
    for ns, table, name, dtype in conn.execute("""
        select n.nspname, c.relname, a.attname, t.typname
        from pg_class c join pg_namespace n on n.oid=c.relnamespace
        join pg_attribute a on a.attrelid=c.oid
        join pg_type t on t.oid=a.atttypid
        where n.nspname in ('public','app_private') and c.relkind in ('r','p')
          and a.attnum>0 and not a.attisdropped and a.attgenerated=''
          and not c.relispartition
        order by n.nspname, c.relname, a.attnum
    """):
        tables.setdefault((ns, table), {})[name] = dtype
    for table in ("ledger_transactions", "ledger_entries"):
        require(("public", table) in tables, "Missing ledger")
    # Restore linkage and lifecycle evidence only. Never retain password hashes,
    # refresh tokens or OTPs. A disabled user must not look active after restore.
    tables["auth", "users"] = dict(id="uuid", email="varchar", phone="text", created_at="timestamptz",
                                    updated_at="timestamptz")
    for name, in conn.execute("""
        select attname from pg_attribute where attrelid='auth.users'::regclass and not attisdropped
        and attname in ('deleted_at','banned_until','phone_confirmed_at','email_confirmed_at')
        order by attname
    """):
        tables["auth", "users"][name] = "timestamptz"
    return tables


def column_list(fields):
    return sql.SQL(",").join(map(sql.Identifier, fields))


def sequences(conn):
    """Save high-water marks too, including numbers already consumed by deleted rows."""
    result = []
    for ns, name, owner, field in conn.execute("""
        select n.nspname, s.relname, t.relname, a.attname
        from pg_class s join pg_namespace n on n.oid=s.relnamespace
        left join pg_depend d on d.classid='pg_class'::regclass and d.objid=s.oid
            and d.refclassid='pg_class'::regclass and d.deptype in ('a','i')
        left join pg_class t on t.oid=d.refobjid
        left join pg_attribute a on a.attrelid=t.oid and a.attnum=d.refobjsubid
        where s.relkind='S' and n.nspname in ('public','app_private')
        order by 1,2
    """):
        value, called = conn.execute(sql.SQL("select last_value,is_called from {}").format(
            sql.Identifier(ns, name))).fetchone()
        result.append(dict(schema=ns, name=name, table=owner, column=field, value=value, called=called))
    return result


def balances(conn):
    """Hash the per-account financial controls in the same snapshot as the CSV."""
    if not conn.execute("select to_regprocedure('app_private.calculate_credit_account_obligations(uuid)')"
                        " is not null").fetchone()[0]:
        return None
    rows = conn.execute("""
        select a.id::text, b.outstanding_principal_paise, b.outstanding_interest_paise,
               b.available_credit_paise, b.credit_limit_paise
        from public.credit_accounts a cross join lateral
             app_private.calculate_credit_account_obligations(a.id) b order by a.id
    """).fetchall()
    require(len(rows) == conn.execute("select count(*) from public.credit_accounts").fetchone()[0],
            "Account missing financial controls")
    return dict(accounts=len(rows), digest=digest(rows))


def digest(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, default=str).encode()).hexdigest()


def export_tables(conn, destination, ref, hours=0, *, compare_pages=False):
    require(0 <= hours <= 48, "Bad recovery window")
    conn.execute("set transaction isolation level repeatable read, read only")
    conn.execute("set local search_path=pg_catalog")
    conn.execute("set local timezone='UTC'")
    # Abort with an error if policies would have silently omitted protected records.
    conn.execute("set local row_security=off")
    start = conn.execute("select transaction_timestamp()").fetchone()[0]
    since = start - dt.timedelta(hours=hours)
    archive = Bundle(destination, "delta" if hours else "database")
    archive.manifest.update(project=ref, as_of=start.isoformat(), migrations=migrations(conn),
                            since=since.isoformat() if hours else None)
    if not hours:
        archive.manifest.update(sequences=sequences(conn), balances=balances(conn))
        if conn.execute("select to_regclass('storage.objects') is not null").fetchone()[0]:
            archive.manifest["storage_inventory"] = digest([buckets(conn), objects(conn)])
    base, groups = None, {}
    if compare_pages and hours:
        latest = max(destination.glob("database-*"), default=None)
        if latest:
            base = pages.load(latest, archive.manifest, start, archive.key, archive.recipient)
        archive.manifest["page_base"] = base["folder"] if base else None
        archive.manifest["page_base_mac"] = base["manifest"] if base else None
    for (ns, table), fields in schema(conn).items():
        select = sql.SQL("select {} from {} src").format(column_list(fields), sql.Identifier(ns, table))
        selection = "all"
        if pages.windowed(ns, table, fields):
            if hours:
                select += sql.SQL(" where created_at >= {} or created_at is null").format(sql.Literal(since))
                selection = "recent"
        elif compare_pages and ns != "auth" and (base or not hours):
            label = ns + "." + table
            groups[label] = pages.fingerprints(conn, ns, table, archive.key)
            if base:
                select += pages.changed(groups[label], base["groups"].get(label, {}))
                selection = "changed_groups"
        # A mutable row can change long after creation. Without a verified base
        # always include it, regardless of which timestamp columns are present.
        statement = sql.SQL("copy ({}) to stdout with (format csv, encoding 'UTF8')").format(select)
        with conn.cursor() as cur:
            with cur.copy(statement) as stream:
                record = archive.add(stream, schema=ns, table=table, columns=list(fields),
                                     selection=selection)
            require(cur.rowcount >= 0, "Could not establish copied row count")
            record["rows"] = cur.rowcount
    folder = archive.finish()
    if compare_pages and not hours:
        pages.save(folder, archive.manifest, groups, archive.key, archive.recipient)
    return folder


def objects(conn):
    return conn.execute("""
        select bucket_id, name, version, (metadata->>'size')::bigint, metadata->>'mimetype',
               metadata->>'eTag', owner_id, user_metadata
        from storage.objects as o where to_jsonb(o)->>'archived_at' is null order by 1,2
    """).fetchall()


def buckets(conn):
    return [row[0] for row in conn.execute(
        "select json_build_object('id',id, 'name',name,'public',public,'file_size_limit',file_size_limit,"
        "'allowed_mime_types',allowed_mime_types) from storage.buckets order by id")]


def validate_scan(name, size, mimetype, fingerprint):
    suffix = {"image/jpeg": "jpg", "application/pdf": "pdf", "image/png": "png"}.get(mimetype)
    station, _, filename = name.partition("/")
    require(suffix and 0 < size <= 10485760 and
            re.fullmatch(r"[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}", station) and
            filename == f"{fingerprint}.{suffix}", "Register scan path, size, type or checksum mismatch")


def object_body(body, fingerprint):
    while chunk := body.read(128 * 1024):
        fingerprint.update(chunk)
        yield chunk


def export_storage(conn, destination, ref):
    require(re.fullmatch(r"[a-z0-9]{20}", ref), "Unexpected project")
    conn.execute("set transaction read only")
    conn.execute("set local row_security=off")
    archive = Bundle(destination, "storage")
    archive.manifest.update(project=ref, buckets=buckets(conn))
    key = os.environ["BUNK_STORAGE_API_KEY"]
    headers = {"apikey": key, "Accept-Encoding": "identity"}
    if not key.startswith("sb_secret_"):
        headers["Authorization"] = "Bearer " + key
    inventory = objects(conn)
    archive.manifest["storage_inventory"] = digest([archive.manifest["buckets"], inventory])
    for bucket, name, version, size, mimetype, etag, owner_id, metadata in inventory:
        require(bucket not in ("", ".", "..") and "/" not in bucket and
                all(part not in ("", ".", "..") for part in name.split("/")), "Invalid storage path")
        request_path = "/storage/v1/object/authenticated/" + quote(bucket + "/" + name)
        # A fixed origin and no redirect handling keep the service credential on that origin.
        https = http.client.HTTPSConnection(f"{ref}.supabase.co", timeout=45)
        try:
            https.request("GET", request_path, headers=headers)
            body = https.getresponse()
            require(body.status == 200, "Object download failed")
            if etag and body.getheader("ETag"):
                require(etag.strip('"') == body.getheader("ETag").strip('"'), "Object changed")
            fingerprint = hashlib.sha256()
            record = archive.add(object_body(body, fingerprint), bucket=bucket,
                                 name=name, version=version, mimetype=mimetype, owner_id=owner_id, etag=etag,
                                 user_metadata=metadata)
            require(record["size"] == size, "Object size mismatch")
            if bucket == "station-register":
                validate_scan(name, size, mimetype, fingerprint.hexdigest())
        finally:
            https.close()
    require(objects(conn) == inventory and buckets(conn) == archive.manifest["buckets"],
            "Inventory changed during backup, rerun")
    return archive.finish()


def validate_ledger(conn, tx, entries):
    invalid = conn.execute(sql.SQL("""
        select 1 from {tx} t full join {entries} e on e.transaction_id=t.id
        group by t.id, t.amount_paise
        having t.id is null or count(e.id)<2
            or coalesce(sum(e.amount_paise) filter(where e.direction='DEBIT'), 0) <> t.amount_paise
            or coalesce(sum(e.amount_paise) filter(where e.direction='CREDIT'), 0) <> t.amount_paise
        limit 1
    """).format(tx=tx, entries=entries)).fetchone()
    require(not invalid, "Ledger verification failed")


def drill(conn, folder, secret):
    """Rehearse CSV restore in PostgreSQL TEMP tables. Never write to live app tables."""
    manifest = open_bundle(folder, auth_key(), secret)
    require(manifest["kind"] == "database", "Full database bundle required")
    try:
        conn.execute("set local search_path=pg_catalog")
        require(migrations(conn) == manifest["migrations"], "Use the original migrations")
        tables = schema(conn)
        aliases = {}
        for i, record in enumerate(manifest["records"]):
            key = (record["schema"], record["table"])
            require(key in tables and key not in aliases and list(tables[key]) == record["columns"],
                    "Missing or unexpected columns")
            alias = aliases[key] = sql.Identifier(f"drill_{i}")
            conn.execute(sql.SQL("create temp table {} as select {} from {} with no data").format(
                alias, column_list(record["columns"]), sql.Identifier(*key)))
            with conn.cursor() as cur:
                with cur.copy(sql.SQL("copy {} from stdin with (format csv, encoding 'UTF8')").format(alias)) as copy:
                    for block in read_blocks(folder, record, secret):
                        copy.write(block)
                require(cur.rowcount == record["rows"], "Row count mismatch")
        require(aliases.keys() == tables.keys(), "Incomplete table inventory")
        validate_ledger(conn, aliases["public", "ledger_transactions"], aliases["public", "ledger_entries"])
        return len(aliases)
    finally:
        conn.rollback()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["database", "delta", "storage", "verify", "extract", "drill"])
    parser.add_argument("directory", type=Path, help="backup root for new backups or individual bundle to read")
    parser.add_argument("--hours", type=int, default=3, choices=range(1, 49))
    parser.add_argument("--identity", type=Path, help="offline age-keygen identity for verification and recovery")
    parser.add_argument("--output", type=Path, help="fresh, private destination for explicit extraction only")
    args = parser.parse_args()
    if args.action in ("database", "delta", "storage"):
        require(not args.identity and not args.output, "Do not provide private keys to the backup job")
        with hosted() as conn:
            ref = os.environ["BUNK_APPROVED_REF"]
            if args.action == "storage":
                result = export_storage(conn, args.directory, ref)
            else:
                result = export_tables(conn, args.directory, ref, args.hours if args.action == "delta" else 0,
                                       compare_pages=os.getenv("BUNK_COMPARE_PAGES") == "1")
        print("Backup created:", result.name)
    else:
        require(args.identity and bool(args.output) == (args.action == "extract"), "Check identity and output")
        secret = identity(args.identity)
        if args.action == "drill":
            with local() as conn:
                print("Temporary tables restored and reconciled:", drill(conn, args.directory, secret))
        else:
            manifest = open_bundle(args.directory, auth_key(), secret)
            if manifest["kind"] == "delta":
                pages.verify_dependency(args.directory.parent, manifest, secret)
            verify(args.directory, secret, args.output)
            print("Verified:", manifest["kind"], manifest["created"], "records:", len(manifest["records"]))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Raw DB, HTTP and file errors can contain contact information or secrets.
        sys.exit("Backup operation failed (" + type(error).__name__ + "). Inspect the protected runner.")
