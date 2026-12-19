"""Offline-first recovery tools for a single approved Supabase project."""
from __future__ import annotations

import argparse
import datetime as dt
import http.client
import os
from pathlib import Path
import re
import sys
from urllib.parse import quote

import psycopg
from psycopg import sql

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
    # Restore linkage only. Password hashes, refresh tokens and OTPs are excluded.
    tables["auth", "users"] = dict(id="uuid", email="varchar", phone="text", created_at="timestamptz",
                                    updated_at="timestamptz")
    return tables


def column_list(fields):
    return sql.SQL(",").join(map(sql.Identifier, fields))


def export_tables(conn, destination, ref, hours=0):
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
    for (ns, table), fields in schema(conn).items():
        select = sql.SQL("select {} from {}").format(column_list(fields), sql.Identifier(ns, table))
        times = [sql.Identifier(key) for key in ("created_at", "updated_at")
                 if fields.get(key) in ("timestamp", "timestamptz")]
        if hours and times:
            select += sql.SQL(" where greatest({}) >= {}").format(sql.SQL(",").join(times), sql.Literal(since))
        # No time column means full coverage, never skip a table silently.
        statement = sql.SQL("copy ({}) to stdout with (format csv, encoding 'UTF8')").format(select)
        with conn.cursor() as cur:
            with cur.copy(statement) as stream:
                record = archive.add(stream, schema=ns, table=table, columns=list(fields),
                                     selection="recent" if hours and times else "all")
            require(cur.rowcount >= 0, "Could not establish copied row count")
            record["rows"] = cur.rowcount
    return archive.finish()


def objects(conn):
    return conn.execute("""
        select bucket_id, name, version, (metadata->>'size')::bigint, metadata->>'mimetype',
               metadata->>'eTag', owner_id, user_metadata
        from storage.objects as o where to_jsonb(o)->>'archived_at' is null order by 1,2
    """).fetchall()


def export_storage(conn, destination, ref):
    require(re.fullmatch(r"[a-z0-9]{20}", ref), "Unexpected project")
    conn.execute("set transaction read only")
    conn.execute("set local row_security=off")
    archive = Bundle(destination, "storage")
    archive.manifest.update(project=ref, buckets=[row[0] for row in conn.execute(
        "select json_build_object('id',id, 'name',name,'public',public,'file_size_limit',file_size_limit,"
        "'allowed_mime_types',allowed_mime_types) from storage.buckets order by id")])
    key = os.environ["BUNK_STORAGE_API_KEY"]
    headers = {"apikey": key, "Accept-Encoding": "identity"}
    if not key.startswith("sb_secret_"):
        headers["Authorization"] = "Bearer " + key
    inventory = objects(conn)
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
            record = archive.add(iter(lambda: body.read(128 * 1024), b""), bucket=bucket,
                                 name=name, version=version, mimetype=mimetype, owner_id=owner_id,
                                 user_metadata=metadata)
            require(record["size"] == size, "Object size mismatch")
        finally:
            https.close()
    require(objects(conn) == inventory, "Inventory changed during backup, rerun")
    return archive.finish()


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
        invalid = conn.execute(sql.SQL("""
            select 1 from {tx} t full join {entries} e on e.transaction_id=t.id
            group by t.id, t.amount_paise
            having t.id is null or count(e.id)<2
                or coalesce(sum(e.amount_paise) filter(where e.direction='DEBIT'), 0) <> t.amount_paise
                or coalesce(sum(e.amount_paise) filter(where e.direction='CREDIT'), 0) <> t.amount_paise
            limit 1
        """).format(tx=aliases["public", "ledger_transactions"],
                      entries=aliases["public", "ledger_entries"])).fetchone()
        require(not invalid, "Ledger verification failed")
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
                result = export_tables(conn, args.directory, ref, args.hours if args.action == "delta" else 0)
        print("Backup created:", result.name)
    else:
        require(args.identity and bool(args.output) == (args.action == "extract"), "Check identity and output")
        secret = identity(args.identity)
        if args.action == "drill":
            with local() as conn:
                print("Temporary tables restored and reconciled:", drill(conn, args.directory, secret))
        else:
            manifest = verify(args.directory, secret, args.output)
            print("Verified:", manifest["kind"], manifest["created"], "records:", len(manifest["records"]))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Raw DB, HTTP and file errors can contain contact information or secrets.
        sys.exit("Backup operation failed (" + type(error).__name__ + "). Inspect the protected runner.")
