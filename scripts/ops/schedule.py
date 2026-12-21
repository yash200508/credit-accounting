"""Run from an external scheduler. No credentials are needed on GitHub."""
from __future__ import annotations

import datetime as dt
import http.client
import json
import os
from pathlib import Path
import sys
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo

import backup
import bundle
import capacity
import pages


def notify(event):
    # Configured by the station operator. No account identifiers, payloads, DB errors or secrets.
    print(event, file=sys.stderr)
    url = urlsplit(os.environ["BUNK_ALERT_URL"])
    bundle.require(url.scheme == "https" and url.hostname and not url.username and not url.fragment,
                   "Invalid alert destination")
    target = url.path or "/"
    if url.query:
        target += "?" + url.query
    client = http.client.HTTPSConnection(url.hostname, url.port, timeout=10)
    try:
        client.request("POST", target, body=json.dumps({"text": event}),
                       headers={"Content-Type": "application/json"})
        bundle.require(200 <= client.getresponse().status < 300, "Alert failed")
    finally:
        client.close()


def tick(root, now):
    # Run at 15 minutes past every hour. Late writes are covered by overlapping windows.
    ref = os.environ["BUNK_APPROVED_REF"]
    with backup.hosted() as conn:
        path = backup.export_tables(conn, root, ref, hours=0 if now.hour == 0 else 3,
                                    compare_pages=os.getenv("BUNK_COMPARE_PAGES") == "1")
    print("Created", path.name)
    if now.hour != 0:
        return
    with backup.hosted() as conn:
        print("Created", backup.export_storage(conn, root, ref).name)
        database, storage = conn.execute(
            "select pg_database_size(current_database()), coalesce(sum((metadata->>'size')::bigint),0) "
            "from storage.objects"
        ).fetchone()
    # Project SQL cannot see all billable traffic. Consume an operator-provided dashboard reading.
    reading = json.loads(Path(os.environ["BUNK_USAGE_FILE"]).read_text(encoding="utf8"))
    observed = dt.datetime.fromisoformat(reading["measured_at"])
    bundle.require(dt.timedelta() <= now - observed <= dt.timedelta(hours=36), "Stale usage sample")
    values = capacity.usage(database, int(storage), int(reading["egress_bytes"]))
    for metric, item in values.items():
        if item["alert"]:
            notify(f"Bunk pilot {metric} usage reached the {item['alert']}% threshold.")


def latest(root, kind, now):
    choices = sorted(p for p in root.glob(kind + "-*") if p.is_dir() and (p / "manifest.hmac").is_file())
    bundle.require(choices, "No completed backup")
    folder = choices[-1]
    secret = bundle.identity(os.environ["BUNK_AGE_IDENTITY_FILE"])
    manifest = bundle.open_bundle(folder, bundle.auth_key(), secret)
    bundle.require(manifest["kind"] == kind and manifest["project"] == os.environ["BUNK_APPROVED_REF"],
                   "Unexpected restore source")
    age = now - dt.datetime.fromisoformat(manifest["created"])
    bundle.require(dt.timedelta() <= age < dt.timedelta(hours=30), "Stale backup")
    return folder, secret


def monthly(root, now):
    folder, secret = latest(root, "database", now)
    with backup.local() as conn:
        print("Restored tables", backup.drill(conn, folder, secret))
    for kind in ("storage", "delta"):
        folder, secret = latest(root, kind, now)
        manifest = bundle.verify(folder, secret)
        if kind == "delta":
            pages.verify_dependency(root, manifest, secret)
        print("Verified", kind)


def main():
    if sys.argv[1:] not in (["tick"], ["monthly"]):
        sys.exit("Use tick on the backup machine or monthly on the separate recovery machine.")
    job = sys.argv[1]
    try:
        root = bundle.safe_folder(os.environ["BUNK_BACKUP_ROOT"])
        bundle.require(root.is_dir() and (root / ".bunk-offsite").is_file(), "Off-site drive unavailable")
        bundle.require(os.environ["BUNK_ALERT_URL"].startswith("https://"), "Missing alert configuration")
        now = dt.datetime.now(ZoneInfo("Asia/Kolkata"))
        (tick if job == "tick" else monthly)(root, now)
    except Exception:
        try:
            notify("Bunk backup " + job + " failed. Check the protected runner.")
        except Exception:
            print("Alert delivery failed. Check scheduler health.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
