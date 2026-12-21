"""Offline migration rehearsals. Every source is built here and discarded."""
import contextlib
import datetime as dt
import io
import json
import os
from pathlib import Path
import secrets
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

from pyrage import x25519

import bundle
import legacy


CUTOFF = dt.date(2027, 1, 5)
# Independently calculated, deliberately out of source order. Customer 21
# owes Rs 365 for two days and Rs 182.50 for two days at 18% per year.
EXPECTED = [
    dict(legacyId=85, principalPaise=0, interestPaise=0, totalDuePaise=0,
         posted=0, void=0, debitsPaise=0, creditsPaise=0),
    dict(legacyId=34, principalPaise=0, interestPaise=18, totalDuePaise=18,
         posted=3, void=0, debitsPaise=73000, creditsPaise=73000),
    dict(legacyId=21, principalPaise=18250, interestPaise=54, totalDuePaise=18304,
         posted=2, void=1, debitsPaise=36500, creditsPaise=18250),
]


class LegacyRehearsal(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.db = self.root / "synthetic.db"
        self.key = x25519.Identity.generate()
        env = patch.dict(os.environ, BUNK_MANIFEST_KEY_HEX=secrets.token_hex(32),
                         BUNK_AGE_RECIPIENT=str(self.key.to_public()))
        env.start()
        self.addCleanup(env.stop)
        # Omit primary keys and checks to exercise broken source copies as well.
        self.sql("""
            create table customers(customer_id integer, name text, phone text);
            create table customer_phone_history(id integer, customer_id integer, old_phone text, new_phone text);
            create table transactions(txn_id integer, customer_id integer, txn_date text,
                                      txn_type text, amount_paise integer, status text);
            create table app_settings(setting_key text, setting_value text);
            insert into app_settings values ('interest_annual_rate','0.18');
            insert into customers values
                (21, 'Sample Transport', '0000000001'), (34, 'నమూనా', '+91 00000-00002'),
                (85, 'Unused', '910000000003');
            insert into customer_phone_history values (1,21,'0000000009','0000000001');
            insert into transactions values
                (6,34,'2027-01-03','CREDIT',36500,'POSTED'),
                (4,34,'2027-01-02','DEBIT',73000,'POSTED'),
                (1,21,'2027-01-01','DEBIT',36500,'POSTED'),
                (2,21,'2027-01-02','CREDIT',9000,'VOID'),
                (5,34,'2027-01-02','CREDIT',36500,'POSTED'),
                (3,21,'2027-01-03','CREDIT',18250,'POSTED');
        """)

    def sql(self, script):
        with contextlib.closing(sqlite3.connect(self.db)) as conn:
            conn.executescript(script)
            conn.commit()

    def cli(self, target):
        comparison = self.root / "target.json"
        comparison.write_text(json.dumps(target), encoding="utf8")
        command = ["legacy.py", str(self.db), "--until-exclusive", CUTOFF.isoformat(),
                   "--target", str(comparison), "--destination", str(self.root)]
        output = io.StringIO()
        with patch.object(legacy.sys, "argv", command), contextlib.redirect_stdout(output):
            status = legacy.main()
        return status, json.loads(output.getvalue())

    def test_reconcile_restore_and_repeat(self):
        original = self.db.read_bytes()
        status, summary = self.cli(EXPECTED)
        self.assertEqual((status, summary["issues"], summary["compared"]), (0, 0, True))
        self.assertEqual(summary["counts"]["transactions"], 6)
        self.assertEqual(summary["counts"]["customer_phone_history"], 1)
        folder = self.root / summary["bundle"]
        extraction = self.root / "recovered"
        metadata = bundle.verify(folder, self.key, extraction)
        self.assertEqual(metadata["kind"], "legacy")
        recovered = extraction / "00000000.bin"
        report = json.loads((extraction / "00000001.bin").read_bytes())
        self.assertEqual(recovered.read_bytes(), original)
        self.assertEqual(legacy.analyse(recovered, CUTOFF, EXPECTED), report)
        self.assertEqual(self.db.read_bytes(), original)
        self.assertEqual(report["sha256"], summary["source_sha256"])
        first = folder / "00000000.age"
        first.write_bytes(first.read_bytes()[:-1])
        with self.assertRaisesRegex(ValueError, "Damaged backup"):
            bundle.verify(folder, self.key)

    def test_mismatches_block_reconciliation(self):
        expected = [dict(EXPECTED[0], posted=False), dict(EXPECTED[1], interestPaise=19),
                    EXPECTED[1], dict(EXPECTED[2], legacyId=99)]
        code, summary = self.cli(expected)
        self.assertEqual((code, summary["issues"]), (2, 5))
        issues = legacy.analyse(self.db, CUTOFF, expected)["issues"]
        self.assertCountEqual(issues, [["mismatch_posted", 85], ["mismatch_interestPaise", 34],
                                      ["unknown_or_duplicate_target", 34], ["unknown_or_duplicate_target", 99],
                                      ["missing_target", 21]])
        with self.assertRaisesRegex(ValueError, "legacyId"):
            self.cli([{}])

    def test_invalid_source_rows_are_flagged(self):
        self.sql("""
            insert into customers values (40, 'Duplicate', '+91 (00000) 00001'), (41,'','invalid');
            insert into transactions values
                (7, 999, '2027-01-01', 'CREDIT', 40, 'POSTED'),
                (8, 21, '2027-01-01', 'DEBIT', 0, 'POSTED'),
                (9, 21, '2027-01-05', 'DEBIT', 40, 'POSTED'),
                (10, 21, '2027-02-30', 'CREDIT', 40, 'POSTED'),
                (11, 21, '2027-01-01', 'DEBIT', 40, 'UNKNOWN'),
                (12, 21, '2027-01-04', 'CREDIT', 100000, 'POSTED');
        """)
        issues = legacy.analyse(self.db, CUTOFF)["issues"]
        self.assertCountEqual(issues, [["duplicate_phone", 21, 40], ["invalid_profile", 41],
                                      ["orphan_transaction", 7], ["invalid_paise", 8],
                                      ["outside_cutover", 9], ["invalid_date", 10],
                                      ["invalid_kind_or_status", 11], ["overpayment", 12]])

    def test_reject_ambiguous_ids_and_rates(self):
        for statement, problem in (
            ("update customers set customer_id=21 where customer_id=34", "Duplicate legacy"),
            ("update transactions set txn_id=1 where txn_id=2", "Duplicate legacy"),
            ("update customers set customer_id=null where customer_id=34", "Invalid legacy"),
            ("insert into app_settings values ('interest_annual_rate','0.25')", "one annual rate"),
            ("update app_settings set setting_value='NaN'", "Invalid annual"),
        ):
            with self.subTest(statement=statement):
                original = self.db.read_bytes()
                self.sql(statement)
                with self.assertRaisesRegex(ValueError, problem):
                    legacy.analyse(self.db, CUTOFF)
                self.db.write_bytes(original)

    def test_reject_active_changed_and_corrupted_sources(self):
        report = legacy.analyse(self.db, CUTOFF)
        for suffix in ("-wal", "-journal"):
            sidecar = Path(str(self.db) + suffix)
            sidecar.touch()
            with self.assertRaisesRegex(ValueError, "quiescent"):
                legacy.analyse(self.db, CUTOFF)
            with self.assertRaisesRegex(ValueError, "quiescent"):
                legacy.export(self.db, self.root, report)
            sidecar.unlink()
        self.sql("update customers set name='Modified' where customer_id=21")
        with self.assertRaisesRegex(ValueError, "Source changed"):
            legacy.export(self.db, self.root, report)
        self.assertEqual(list(self.root.glob("*/manifest.hmac")), [])
        self.db.write_bytes(b"broken SQLite fixture")
        with self.assertRaises(sqlite3.DatabaseError):
            legacy.analyse(self.db, CUTOFF)
