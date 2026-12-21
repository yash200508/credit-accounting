"""Authenticated, conservative page comparison against a completed full export."""
from __future__ import annotations

import datetime as dt
import hashlib
import hmac
import json
from pathlib import Path

from psycopg import sql

import bundle


# A creation time is a safe window only for explicitly append-only posting tables.
# Treat unknown tables conservatively. An updated_at column alone cannot prove
# every status transition sets it. Auth linkage is always copied in full.
APPEND_ONLY = {
    ("app_private", "bunk_bills"), ("app_private", "bunk_entries"), ("app_private", "bunk_journal"),
    ("public", "ledger_transactions"), ("public", "ledger_entries"), ("public", "fuel_credit_sales"),
    ("public", "customer_repayments"), ("public", "repayment_allocations"),
}


def windowed(ns, table, fields):
    return (ns, table) in APPEND_ONLY and fields.get("created_at") in ("timestamp", "timestamptz")


# Never use ctid as a row key. Movement just causes extra rows to be copied.
GROUP = sql.SQL("split_part(ltrim(src.ctid::text,'('),',',1)::bigint / 8")
DOMAIN = b"Bunkwise page index v1\0"


def fingerprints(conn, ns, table, key):
    # All rows of these nonpartitioned tables, in physical order within each
    # eight-page group. The COPY below uses the very same repeatable-read snapshot.
    query = sql.SQL("""
        select {group}, sha256(string_agg(sha256(convert_to(row_to_json(src)::text,'UTF8')),
                                           ''::bytea order by src.ctid))
        from {table} src group by 1
    """).format(group=GROUP, table=sql.Identifier(ns, table))
    # Persist only keyed fingerprints. The index has no customer data or raw hashes.
    return {str(group): hmac.digest(key, DOMAIN + digest, "sha256").hex()
            for group, digest in conn.execute(query)}


def changed(current, base):
    indices = [int(i) for i, digest in current.items() if base.get(i) != digest]
    return sql.SQL(" where {} = any ({}::bigint[])").format(GROUP, sql.Literal(indices))


def save(folder, manifest, groups, key, recipient):
    parts = [value for record in manifest["records"] for value in record["parts"]]
    cache = dict(folder=folder.name, project=manifest["project"], migrations=manifest["migrations"],
                 as_of=manifest["as_of"], groups=groups, parts=parts, recipient=str(recipient),
                 manifest=(folder / "manifest.hmac").read_bytes().hex())
    data = json.dumps(cache, sort_keys=True).encode()
    bundle.write_new(folder / "pages.idx", hmac.digest(key, DOMAIN + data, "sha256") + data)


def load(folder: Path, manifest, now, key, recipient):
    """An untrusted, stale, missing or damaged base always means copy all rows."""
    try:
        raw = (folder / "pages.idx").read_bytes()
        if not hmac.compare_digest(raw[:32], hmac.digest(key, DOMAIN + raw[32:], "sha256")):
            return None
        base = json.loads(raw[32:])
        age = now - dt.datetime.fromisoformat(base["as_of"])
        if (base.get("recipient") != str(recipient) or base["project"] != manifest["project"] or
                base["migrations"] != manifest["migrations"] or
                base["folder"] != folder.name or not dt.timedelta() <= age <= dt.timedelta(hours=26)):
            return None
        tag = (folder / "manifest.hmac").read_bytes()
        if tag.hex() != base["manifest"] or not hmac.compare_digest(
                tag, hmac.digest(key, (folder / "manifest.age").read_bytes(), "sha256")):
            return None
        for i, digest in enumerate(base["parts"]):
            with (folder / f"{i:08d}.age").open("rb") as part:
                if hashlib.file_digest(part, "sha256").hexdigest() != digest:
                    return None
        return base
    except (OSError, ValueError, KeyError, TypeError):
        return None


def verify_dependency(root, delta, secret):
    """A newer nightly export is no substitute for the exact differential base."""
    name = delta.get("page_base")
    if not name:
        bundle.require(not any(row.get("selection") == "changed_groups" for row in delta["records"]),
                       "Missing page base")
        return
    bundle.require(Path(name).name == name and name.startswith("database-"), "Invalid page base")
    folder = root / name
    bundle.require(folder.resolve().parent == root.resolve(), "Invalid page base directory")
    bundle.require(delta.get("page_base_mac") == (folder / "manifest.hmac").read_bytes().hex(),
                   "Page base changed")
    base = bundle.verify(folder, secret)
    bundle.require(base["kind"] == "database" and base["project"] == delta["project"]
                   and base["migrations"] == delta["migrations"]
                   and dt.datetime.fromisoformat(base["as_of"]) <= dt.datetime.fromisoformat(delta["as_of"]),
                   "Unexpected page base")
