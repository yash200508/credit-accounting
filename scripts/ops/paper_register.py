"""Convert paper ledger CSVs locally. No database, login, uploads or paid messages."""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import os
from pathlib import Path
import re
import sys
from collections import deque

CUSTOMERS = ("account_no", "name", "mobile", "book_ref", "limit_rs", "due_days", "grace_days",
             "annual_percent", "mode", "closing_principal_rs", "closing_interest_rs")
ENTRIES = ("account_no", "date", "kind", "amount_rs", "annual_percent", "reference")
ROOT = Path(__file__).resolve().parents[2]


class InvalidRegister(ValueError):
    """Messages contain field names and row positions, never personal details."""


def check(ok, message):
    if not ok:
        raise InvalidRegister(message)


def rows(path, fields):
    with Path(path).open("r", encoding="utf-8-sig", newline="") as file:
        reader = csv.reader(file, strict=True)
        check(next(reader, None) == list(fields), "Incorrect columns. Use the supplied CSV header.")
        for record in reader:
            if not record:
                continue
            check(len(record) == len(fields), f"Invalid column count at CSV line {reader.line_num}")
            yield reader.line_num, dict(zip(fields, (value.strip() for value in record)))


def number(value, field, high, scale=False):
    if scale:
        check(re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,2})?", value), f"Invalid {field}")
        whole, _, fraction = value.partition(".")
        n = int(whole) * 100 + int(fraction.ljust(2, "0"))
    else:
        check(re.fullmatch(r"[0-9]{1,9}", value), f"Invalid {field}")
        n = int(value)
    check(n <= high, f"Out of range {field}")
    return n


def money(value):
    return number(value, "rupee amount", 100_000_000_000, True)


def rate(value):
    return number(value, "annual percentage", 10_000, True)


def text(value, label, limit=120):
    check(0 < len(value) <= limit and not re.search(r"[\x00-\x1f\x7f]", value), f"Invalid {label}")
    return value


def day(value):
    try:
        date = dt.date.fromisoformat(value)
    except ValueError:
        raise InvalidRegister("Invalid calendar date") from None
    check(date.year >= 1900 and date.isoformat() == value, "Expected YYYY-MM-DD from 1900 onward")
    return date


def mobile(value):
    if not value:
        return ""  # Paper customer without an identity. Never invent a mobile number.
    digits = re.sub(r"[ ()-]", "", value)
    if re.fullmatch(r"[0-9]{10}", digits):
        digits = "+91" + digits
    elif re.fullmatch(r"91[0-9]{10}", digits):
        digits = "+" + digits
    check(re.fullmatch(r"\+[1-9][0-9]{7,14}", digits), "Invalid mobile number")
    return digits


def account(row):
    key = number(row["account_no"], "account number", 999_999_999)
    check(key, "Account number must be positive")
    check(row["mode"] in ("recorded", "calculate"), "Use recorded or calculate")
    return dict(legacyId=key, name=text(row["name"], "name", 100), phone=mobile(row["mobile"]),
                bookRef=text(row["book_ref"], "paper reference"), limitPaise=money(row["limit_rs"]),
                dueDays=number(row["due_days"], "due days", 3650),
                graceDays=number(row["grace_days"], "grace days", 3650),
                rateBps=rate(row["annual_percent"]), mode=row["mode"],
                principalPaise=money(row["closing_principal_rs"]),
                interestPaise=money(row["closing_interest_rs"]), history=[])


def movement(row, item, cutoff):
    when = day(row["date"])
    check(when < cutoff, "Entry is on or after the first new business day")
    history = item["history"]
    check(len(history) < 10000, "Too many entries for this account")
    check(not history or row["date"] >= history[-1]["day"], "Entries must be in chronological order")
    kind = row["kind"]
    if kind == "RATE":
        check(not row["amount_rs"], "Leave amount_rs empty on a rate change")
        amount = rate(row["annual_percent"])
    else:
        check(kind in ("CREDIT", "PAYMENT", "INTEREST", "INTEREST_PAYMENT"), "Unknown entry kind")
        check(kind != "INTEREST" or item["mode"] == "recorded", "Cannot mix recorded and calculated interest")
        check(not row["annual_percent"], "Only RATE may set annual_percent")
        amount = money(row["amount_rs"])
        check(amount, "Enter a positive amount")
    return dict(day=row["date"], kind=kind, paise=amount, ref=text(row["reference"], "reference"))


def replay(item, cutoff):
    """Apply principal payments FIFO. Round cumulative paise only once per interval."""
    previous = None
    lots = deque()
    principal = interest = numerator = rounded = 0
    basis = item["rateBps"]
    for line in [*item["history"], None]:
        end = day(line["day"]) if line else cutoff
        if item["mode"] == "calculate" and previous and end > previous and basis:
            for issue, balance in lots:
                days = (end - issue).days - max((previous - issue).days, item["graceDays"])
                numerator += balance * basis * max(0, days)
            total = (numerator + 1_825_000) // 3_650_000
            interest += total - rounded
            rounded = total
        if not line:
            break
        previous = end
        amount, kind = line["paise"], line["kind"]
        if kind == "RATE":
            basis = amount
        elif kind == "CREDIT":
            principal += amount
            lots.append([end, amount])
        elif kind == "PAYMENT":
            check(amount <= principal, "Principal payment exceeds current principal")
            principal -= amount
            while amount:
                used = min(amount, lots[0][1])
                lots[0][1] -= used
                amount -= used
                if not lots[0][1]:
                    lots.popleft()
        elif kind == "INTEREST":
            interest += amount
        elif kind == "INTEREST_PAYMENT":
            check(amount <= interest, "Interest payment exceeds accrued interest")
            interest -= amount
    check(principal == item["principalPaise"], "Closing principal disagrees with the entries")
    check(interest == item["interestPaise"], "Closing interest disagrees with the entries")
    check(principal <= item["limitPaise"], "Opening principal exceeds the approved credit limit")


def prepare(customers, entries, cutoff, book_ref):
    accounts = {}
    line_numbers = {}
    phones = set()
    seen = set()
    for pos, row in rows(customers, CUSTOMERS):
        try:
            item = account(row)
            key = item["legacyId"]
            check(key not in accounts, "Duplicate account number")
            check(not item["phone"] or item["phone"] not in phones, "Duplicate normalized mobile number")
            phones.add(item["phone"])
            accounts[key] = item
            line_numbers[key] = pos
        except InvalidRegister as error:
            raise InvalidRegister(f"Customers line {pos}. {error}") from None
    check(accounts, "No customers supplied")
    for pos, row in rows(entries, ENTRIES):
        try:
            key = number(row["account_no"], "account number", 999_999_999)
            check(key in accounts, "Unknown customer account number")
            entry = movement(row, accounts[key], cutoff)
            identity = (key, entry["day"], entry["kind"], entry["ref"])
            check(identity not in seen, "Duplicate entry reference. Include the book page and line number.")
            seen.add(identity)
            accounts[key]["history"].append(entry)
        except InvalidRegister as error:
            raise InvalidRegister(f"Entries line {pos}. {error}") from None
    for key, item in accounts.items():
        try:
            replay(item, cutoff)
        except InvalidRegister as error:
            raise InvalidRegister(f"Customers line {line_numbers[key]}. {error}") from None
    return dict(cutover=cutoff.isoformat(), bookRef=text(book_ref.strip(), "book reference"),
                accounts=list(accounts.values()))


def litres(value, maximum):
    check(re.fullmatch(r"[0-9]{1,10}(?:\.[0-9]{1,3})?", value), "Invalid litres")
    whole, _, decimal = value.partition(".")
    ml = int(whole) * 1000 + int(decimal.ljust(3, "0"))
    check(ml <= maximum, "Volume out of range")
    return ml


def extras(kind, path, cutoff):
    result = []
    used = set()
    headers = {
        "pumps": ("nozzle", "fuel", "stock_l", "meter_l", "price_per_l_rs", "capacity_l", "stock_value_rs"),
        "suppliers": ("supplier", "outstanding_rs", "reference"),
        "archive": ("date", "kind", "amount_rs", "reference"),
    }
    for pos, row in rows(path, headers[kind]):
        try:
            if kind == "pumps":
                key = text(row["nozzle"].upper(), "nozzle", 40)
                capacity = litres(row["capacity_l"], 10_000_000_000)
                price = money(row["price_per_l_rs"])
                check(capacity and 0 < price <= 1_000_000, "Invalid capacity or price")
                item = dict(nozzle=key, name=text(row["fuel"], "fuel", 100),
                            stockMl=litres(row["stock_l"], capacity), meterMl=litres(row["meter_l"], 9_999_999_999_999),
                            ratePaise=price, capacityMl=capacity, costPaise=money(row["stock_value_rs"]))
            elif kind == "suppliers":
                key = text(row["supplier"], "supplier", 100).casefold()
                item = dict(name=row["supplier"], paise=money(row["outstanding_rs"]),
                            ref=text(row["reference"], "reference"))
                check(item["paise"], "Include only supplier amounts payable")
            else:
                check(day(row["date"]) < cutoff, "Historical entry outside date range")
                check(row["kind"] in ("SALE", "DELIVERY", "SUPPLIER_PAYMENT", "EXPENSE", "OTHER"),
                      "Unknown archive kind")
                key = (row["date"], row["kind"], row["reference"])
                item = dict(day=row["date"], kind=row["kind"], paise=money(row["amount_rs"]),
                            ref=text(row["reference"], "reference", 200))
            check(key not in used, "Duplicate entry, nozzle or supplier")
            used.add(key)
            result.append(item)
        except InvalidRegister as error:
            raise InvalidRegister(f"{kind.title()} line {pos}. {error}") from None
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--customers", type=Path, required=True)
    parser.add_argument("--entries", type=Path, required=True)
    parser.add_argument("--cutover", required=True, help="First new business date, YYYY-MM-DD")
    parser.add_argument("--book-ref", required=True, help="Register or volume identifier")
    parser.add_argument("--cash-rs", help="Counted cash in rupees")
    parser.add_argument("--bank-rs", help="Verified bank balance in rupees")
    for field in ("suppliers", "pumps", "archive"):
        parser.add_argument("--" + field, type=Path, help="Optional " + field + " CSV")
    parser.add_argument("--output", type=Path, help="New local private JSON file outside this repository")
    args = parser.parse_args(argv)
    payload = prepare(args.customers, args.entries, day(args.cutover), args.book_ref)
    for field in ("suppliers", "pumps", "archive"):
        path = getattr(args, field)
        if path:
            payload[field] = extras(field, path, day(args.cutover))
    for value, key in ((args.cash_rs, "cashPaise"), (args.bank_rs, "bankPaise")):
        if value is not None:
            payload[key] = money(value)
    if args.output:
        path = args.output.resolve()
        check(not path.is_relative_to(ROOT), "Keep private records outside the source repository")
        with os.fdopen(os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w", encoding="utf8") as out:
            json.dump(payload, out, ensure_ascii=False, indent=2)
            out.write("\n")
    accounts = payload["accounts"]
    print(json.dumps(dict(mode="file" if args.output else "dry-run", cutover=payload["cutover"],
                          pendingMobiles=sum(not a["phone"] for a in accounts),
                          customers=len(accounts), entries=sum(len(a["history"]) for a in accounts),
                          principalPaise=sum(a["principalPaise"] for a in accounts),
                          interestPaise=sum(a["interestPaise"] for a in accounts))))


if __name__ == "__main__":
    try:
        main()
    except InvalidRegister as error:
        sys.exit(str(error))
    except (OSError, UnicodeError, csv.Error) as error:
        sys.exit("Check private files, CSV encoding and unused output name. " + type(error).__name__)
