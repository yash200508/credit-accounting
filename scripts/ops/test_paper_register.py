"""Offline paper-register rehearsals. All fixtures contain invented values."""
from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import tempfile
import unittest

import paper_register as paper


SAMPLES = paper.ROOT / "docs" / "paper-register"
CUTOFF = paper.day("2026-01-06")


class PaperTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.customers = Path(workspace.name) / "customers.csv"
        self.entries = self.customers.with_name("entries.csv")
        for target in (self.customers, self.entries):
            target.write_bytes((SAMPLES / target.name).read_bytes())

    def run_plan(self):
        return paper.prepare(self.customers, self.entries, CUTOFF, "Ledger A")

    def replace(self, path, original, replacement):
        before = path.read_text(encoding="utf-8")
        self.assertIn(original, before)
        path.write_text(before.replace(original, replacement, 1), encoding="utf-8")

    def test_real_sample_files_check_both_modes_and_keep_every_entry(self):
        payload = self.run_plan()
        self.assertEqual(payload["cutover"], "2026-01-06")
        a, b, c = payload["accounts"]
        self.assertEqual((a["principalPaise"], a["interestPaise"]), (60000, 1000))
        # Jan 2-3 at 18% and Jan 4-5 at 9% on ₹365, less ₹0.18 of interest paid.
        self.assertEqual((b["principalPaise"], b["interestPaise"]), (36500, 36))
        self.assertEqual(b["history"][1]["paise"], 900)
        self.assertEqual(b["name"], "నమూనా రవాణా")
        self.assertEqual(c["principalPaise"], 0)
        self.assertEqual([len(item["history"]) for item in (a, b, c)], [5, 3, 2])

    def test_defaults_are_offline_and_no_personal_details_are_logged(self):
        command = ["--customers", str(self.customers), "--entries", str(self.entries),
                   "--cutover", CUTOFF.isoformat(), "--book-ref", "Ledger A"]
        output = io.StringIO()
        with redirect_stdout(output):
            paper.main(command)
        self.assertEqual(json.loads(output.getvalue()), dict(mode="dry-run", cutover="2026-01-06",
                         customers=3, entries=10, pendingMobiles=1, principalPaise=96500, interestPaise=1036))
        path = self.customers.with_name("review.json")
        self.assertFalse(path.exists())
        with redirect_stdout(io.StringIO()):
            paper.main(command + ["--output", str(path)])
        self.assertEqual(json.loads(path.read_text(encoding="utf8")), self.run_plan())
        with self.assertRaises(FileExistsError):
            paper.main(command + ["--output", str(path)])
        with self.assertRaises(paper.InvalidRegister):
            paper.main(command + ["--output", str(SAMPLES / "never-write.json")])

    def test_missing_numbers_and_optional_station_sections(self):
        self.replace(self.customers, "+12025550101", "")
        self.assertEqual([a["phone"] for a in self.run_plan()["accounts"]], ["", "+12025550102", ""])
        output = self.customers.with_name("station.json")
        with redirect_stdout(io.StringIO()):
            paper.main(["--customers", str(self.customers), "--entries", str(self.entries),
                        "--cutover", CUTOFF.isoformat(), "--book-ref", "Ledger A", "--cash-rs", "1200.5",
                        "--bank-rs", "0", "--pumps", str(SAMPLES / "pumps.csv"),
                        "--suppliers", str(SAMPLES / "suppliers.csv"), "--archive", str(SAMPLES / "archive.csv"),
                        "--output", str(output)])
        plan = json.loads(output.read_text(encoding="utf8"))
        self.assertEqual((plan["cashPaise"], plan["bankPaise"]), (120050, 0))
        self.assertEqual(len(plan["archive"]), 4)
        self.assertEqual(plan["pumps"][0]["meterMl"], 44500123)
        self.assertEqual(plan["pumps"][0]["stockMl"], 3500500)
        self.assertEqual(plan["suppliers"][0]["paise"], 500000)
        bad = self.customers.with_name("bad.csv")
        for kind, before, after in (("pumps", "3500.5", "15000.5"), ("archive", "SALE", "PAYMENT"),
                                    ("suppliers", "5000", "-300")):
            bad.write_text((SAMPLES / f"{kind}.csv").read_text(encoding="utf8").replace(before, after), encoding="utf8")
            with self.assertRaises(paper.InvalidRegister):
                paper.extras(kind, bad, CUTOFF)

    def test_reject_mismatches_and_untraceable_records(self):
        for path, old, new in (
            (self.customers, "102,", "101,"),
            (self.customers, "+12025550102", "+1 (202) 555-0101"),
            (self.customers, "+12025550102", "123"),
            (self.customers, "Ledger A p3", ""),
            (self.customers, "25000", "599.99"),
            (self.customers, "600.00", "599.99"),
            (self.customers, "0.36", "0.37"),
            (self.entries, "101,", "104,"),
            (self.entries, "800.00", "800.001"),
            (self.entries, "2026-01-02", "2026-01-06"),
            (self.entries, "2026-01-02", "2025-12-31"),
            (self.entries, "400.00", "1001.00"),
            (self.entries, "2.50,,Receipt", "13.00,,Receipt"),
            (self.entries, "RATE,,9", "RATE,,101"),
            (self.entries, "RATE,,9", "INTEREST,9,"),
            (self.entries, "2026-01-02,CREDIT,200.00,,Ledger A p3 line 2",
             "2026-01-01,CREDIT,200.00,,Ledger A p3 line 1"),
        ):
            with self.subTest(old=old, new=new):
                self.replace(path, old, new)
                with self.assertRaises(paper.InvalidRegister):
                    self.run_plan()
                path.write_bytes((SAMPLES / path.name).read_bytes())

    def test_grace_rounding_and_oldest_first(self):
        item = dict(mode="calculate", rateBps=1825, graceDays=1, principalPaise=1000,
                    interestPaise=1, limitPaise=1000, history=[
                        dict(day="2026-01-03", kind="CREDIT", paise=1000),
                        dict(day="2026-01-04", kind="CREDIT", paise=1000),
                        dict(day="2026-01-04", kind="PAYMENT", paise=1000),
                    ])
        # Jan 5 is the only eligible date. Half a paise rounds up.
        paper.replay(item, CUTOFF)
        item["interestPaise"] = 0
        with self.assertRaisesRegex(paper.InvalidRegister, "interest"):
            paper.replay(item, CUTOFF)
        item["history"][0]["paise"] = 999
        item["history"][1]["paise"] = 999
        item["history"][2]["paise"] = 999
        item["principalPaise"] = 999
        paper.replay(item, CUTOFF)

    def test_account_can_appear_on_multiple_separate_pages(self):
        self.replace(self.customers, "+12025550101", "99999 00001")
        self.assertEqual(self.run_plan()["accounts"][0]["phone"], "+919999900001")
        self.replace(self.entries, "Ledger A p3 line 4", "Ledger A p155 line 1")
        self.assertEqual(self.run_plan()["accounts"][0]["history"][3]["ref"], "Ledger A p155 line 1")


if __name__ == "__main__":
    unittest.main()
