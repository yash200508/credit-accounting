"""Validate a frozen SQLite copy. Export encrypted evidence, never change the source or destination DB."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
from pathlib import Path
import re
import sqlite3
import sys
from contextlib import closing

from bundle import Bundle, require


def source_hash(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def frozen_copy(source):
    path = Path(source).resolve(strict=True)
    require(path.is_file() and not any(Path(str(path) + suffix).exists()
                                     for suffix in ("-wal", "-journal")), "Use a quiescent backup")
    return path


def normalized(phone):
    digits = re.sub(r"[ ()-]", "", str(phone))
    if re.fullmatch(r"[0-9]{10}", digits):
        return "+91" + digits
    if re.fullmatch(r"91[0-9]{10}", digits):
        return "+" + digits
    return digits if re.fullmatch(r"\+[1-9][0-9]{7,14}", digits) else None


def statement(txns, until, annual, issues):
    """Reproduce the desktop date segments, including its floating point rounding."""
    balance = accrued = posted = void = debits = credits = 0
    cursor = None

    def segment(end):
        if cursor is None:
            return 0
        raw = balance * annual * ((end - cursor).days / 365.0)
        return math.floor(raw) + int(raw - math.floor(raw) >= 0.5)

    for txn, date, kind, amount, status in txns:
        if kind not in {"DEBIT", "CREDIT"} or status not in {"POSTED", "VOID"}:
            issues.append(["invalid_kind_or_status", txn])
            continue
        if type(amount) is not int or amount <= 0:
            issues.append(["invalid_paise", txn])
            continue
        try:
            day = dt.date.fromisoformat(date)
            if day.isoformat() != date:
                raise ValueError()
        except (TypeError, ValueError):
            issues.append(["invalid_date", txn])
            continue
        if status == "VOID":
            void += 1
            continue
        if day >= until:
            issues.append(["outside_cutover", txn])
            continue
        accrued += segment(day)
        cursor = day
        posted += 1
        if kind == "DEBIT":
            balance += amount
            debits += amount
        else:
            balance -= amount
            credits += amount
            if balance < 0:
                issues.append(["overpayment", txn])
                balance = 0
    accrued += segment(until)
    return dict(principalPaise=balance, interestPaise=accrued, totalDuePaise=balance + accrued,
                posted=posted, void=void, debitsPaise=debits, creditsPaise=credits)


def reconcile(reports, target, issues):
    require(isinstance(target, list), "Expected statement array")
    expected = {item["legacyId"]: item for item in reports}
    seen = set()
    for item in target:
        require(isinstance(item, dict) and "legacyId" in item, "Missing target legacyId")
        key = item["legacyId"]
        if type(key) is not int or key not in expected or key in seen:
            issues.append(["unknown_or_duplicate_target", key])
            continue
        seen.add(key)
        for field, value in expected[key].items():
            if type(item.get(field)) is not int or item[field] != value:
                issues.append(["mismatch_" + field, key])
    for key in sorted(expected.keys() - seen):
        issues.append(["missing_target", key])


def analyse(source, until, target=None):
    path = frozen_copy(source)
    digest = source_hash(path)
    report = dict(sha256=digest, untilExclusive=until.isoformat(), compared=target is not None,
                  rows={}, statements=[], issues=[])
    issues = report["issues"]
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        db.execute("pragma query_only=on")
        db.execute("pragma trusted_schema=off")
        db.execute("begin")
        require(db.execute("pragma integrity_check").fetchall() == [("ok",)], "SQLite integrity check failed")
        if db.execute("pragma foreign_key_check").fetchone():
            issues.append(["invalid_relationships"])
        for table in ("customers", "transactions", "customer_phone_history", "app_settings", "audit_log",
                      "reminders", "backups"):
            if db.execute("select 1 from sqlite_schema where type='table' and name=?", (table,)).fetchone():
                report["rows"][table] = db.execute(f"select count(*) from {table}").fetchone()[0]
        require({"customers", "transactions", "app_settings"} <= report["rows"].keys(), "Missing legacy tables")
        # Refuse ambiguous mappings even when a malformed export omitted the desktop primary keys.
        for table, field in (("customers", "customer_id"), ("transactions", "txn_id")):
            invalid = db.execute(f"select 1 from {table} where typeof({field}) <> 'integer' or {field} <= 0 limit 1")
            require(invalid.fetchone() is None, "Invalid legacy identifier")
            duplicate = db.execute(f"select 1 from {table} group by {field} having count(*) > 1 limit 1")
            require(duplicate.fetchone() is None, "Duplicate legacy identifier")
        settings = db.execute("select setting_value from app_settings where setting_key='interest_annual_rate' limit 2")
        setting = settings.fetchone()
        require(setting and setting[0] is not None and settings.fetchone() is None, "Expected one annual rate")
        annual = float(setting[0])
        require(math.isfinite(annual) and annual >= 0, "Invalid annual rate")
        report["annualRate"] = setting[0]
        for (txn,) in db.execute("select t.txn_id from transactions t left join customers c "
                                 "on c.customer_id=t.customer_id where c.customer_id is null"):
            issues.append(["orphan_transaction", txn])
        seen = {}
        for key, name, phone in db.execute("select customer_id,name,phone from customers order by customer_id"):
            mapped = normalized(phone)
            if not isinstance(name, str) or not name.strip() or not mapped:
                issues.append(["invalid_profile", key])
            elif mapped in seen:
                issues.append(["duplicate_phone", seen[mapped], key])
            else:
                seen[mapped] = key
            txns = db.execute("select txn_id,txn_date,txn_type,amount_paise,status from transactions "
                              "where customer_id=? order by txn_date,txn_id", (key,))
            report["statements"].append(dict(legacyId=key, **statement(txns, until, annual, issues)))
    if target is not None:
        reconcile(report["statements"], target, issues)
    require(source_hash(frozen_copy(path)) == digest, "Source changed during analysis")
    return report


def export(source, destination, report):
    path = frozen_copy(source)
    archive = Bundle(destination, "legacy")
    with path.open("rb") as db:
        checksum = hashlib.sha256()

        def chunks():
            while part := db.read(1024 * 1024):
                checksum.update(part)
                yield part

        archive.add(chunks(), kind="sqlite")
        require(checksum.hexdigest() == report["sha256"], "Source changed during export")
    frozen_copy(path)
    archive.add([json.dumps(report).encode()], kind="reconciliation")
    return archive.finish()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--until-exclusive", type=dt.date.fromisoformat, required=True)
    parser.add_argument("--destination", type=Path, required=True)
    parser.add_argument("--target", type=Path, help="JSON statement totals keyed by legacyId")
    args = parser.parse_args()
    target = json.loads(args.target.read_text(encoding="utf8")) if args.target else None
    require(not args.target or isinstance(target, list), "Expected statement array")
    report = analyse(args.source, args.until_exclusive, target)
    folder = export(args.source, args.destination, report)
    print(json.dumps(dict(bundle=folder.name, source_sha256=report["sha256"], counts=report["rows"],
                          issues=len(report["issues"]), compared=report["compared"])))
    return 2 if report["issues"] else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        sys.exit("Legacy analysis failed (" + type(error).__name__ + "). Inspect source and protected settings.")
