"""Plan twelve calendar months or assess measured Supabase consumption (bytes)."""
import argparse
import calendar
import json
import sys


LIMITS = {"database": 500_000_000, "storage": 1_000_000_000, "egress": 5_000_000_000}
LEVELS = (60, 75, 85)


def usage(database, storage, egress):
    values = dict(database=database, storage=storage, egress=egress)
    if any(v < 0 for v in values.values()):
        raise ValueError("byte counts must be nonnegative")
    return {
        metric: {
            "bytes": n,
            "percent": round(100 * n / LIMITS[metric], 2),
            "alert": max((level for level in LEVELS if n * 100 >= LIMITS[metric] * level), default=0),
        }
        for metric, n in values.items()
    }


def forecast(*, year, daily, credits, other_messages, baseline, storage, bill_bytes,
             attachment_bytes, client_egress, backup_egress):
    if not 1 <= year <= 9999 or credits > daily or min(
        daily, credits, other_messages, baseline, storage, bill_bytes,
        attachment_bytes, client_egress, backup_egress
    ) < 0:
        raise ValueError("check year, bill counts and byte assumptions")
    months = []
    for month in range(1, 13):
        days = calendar.monthrange(year, month)[1]
        bills = days * daily
        baseline += bills * bill_bytes
        storage += days * attachment_bytes
        messages = days * credits * 2 + other_messages
        # ₹0.115 per domestic utility/auth delivery, rounded once per month.
        months.append(dict(
            month=month, bills=bills, messages=messages, estimated_message_paise=(messages * 115 + 5) // 10,
            usage=usage(baseline, storage, bills * client_egress + days * backup_egress),
        ))
    return months


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="operation", required=True)
    measure = commands.add_parser("measure", help="pass dashboard byte counts, exits 2 on any alert")
    for metric in LIMITS:
        measure.add_argument("--" + metric, type=int, required=True)
    simulate = commands.add_parser("forecast", help="planning estimates only. Replace defaults with observed usage.")
    for key, initial in (
        ("year", 2027), ("daily", 200), ("credits", 30), ("other-messages", 0),
        ("baseline", 0), ("storage", 0), ("bill-bytes", 8000), ("attachment-bytes", 0),
        ("client-egress", 20_000), ("backup-egress", 0),
    ):
        simulate.add_argument("--" + key, default=initial, type=int)
    settings = vars(parser.parse_args())
    operation = settings.pop("operation")
    try:
        if operation == "measure":
            output = usage(**settings)
            print(json.dumps(output, indent=2))
            return 2 if any(item["alert"] for item in output.values()) else 0
        print(json.dumps({"estimate_only": True, "assumptions": settings, "months": forecast(**settings)}, indent=2))
    except ValueError as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
