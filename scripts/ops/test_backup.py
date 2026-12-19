from __future__ import annotations

import datetime as dt
from pathlib import Path
import io
import os
import secrets
import sqlite3
import tempfile
import unittest
from unittest.mock import MagicMock, patch
import uuid

import psycopg
from psycopg import sql
from pyrage import x25519

import backup
import bundle
import capacity
import legacy
import schedule


class PilotTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.key = x25519.Identity.generate()
        env = patch.dict(os.environ, {"BUNK_MANIFEST_KEY_HEX": secrets.token_hex(32),
                                     "BUNK_AGE_RECIPIENT": str(self.key.to_public())})
        env.start()
        self.addCleanup(env.stop)

    def test_multi_block_round_trip_and_tampering(self):
        data = os.urandom(bundle.BLOCK + 50)
        archive = bundle.Bundle(self.root, "storage")
        archive.add((b"private contents", data), name="../../untrusted")
        archive.add([], name="empty")
        folder = archive.finish()
        recovered = self.root / "recovered"
        bundle.verify(folder, self.key, recovered)
        self.assertEqual((recovered / "00000000.bin").read_bytes(), b"private contents" + data)
        self.assertEqual((recovered / "00000001.bin").read_bytes(), b"")
        self.assertFalse((self.root / "untrusted").exists())
        (folder / "00000001.age").write_bytes(b"corrupted")
        with self.assertRaisesRegex(ValueError, "Damaged backup"):
            bundle.verify(folder, self.key)

    def test_unsigned_or_partial_bundle_rejected(self):
        archive = bundle.Bundle(self.root, "database")
        archive.add([b"sample"])
        with self.assertRaises(FileNotFoundError):
            bundle.verify(archive.path, self.key)
        folder = archive.finish()
        with patch.dict(os.environ, BUNK_MANIFEST_KEY_HEX=secrets.token_hex(32)):
            with self.assertRaisesRegex(ValueError, "authentication failed"):
                bundle.verify(folder, self.key)

    def test_export_refuses_host_mismatch(self):
        with patch.dict(os.environ, BUNK_APPROVED_REF="b" * 20, PGUSER="postgres",
                        PGHOST="db." + "a" * 20 + ".supabase.co"):
            with self.assertRaisesRegex(ValueError, "Unexpected database host"):
                backup.hosted()

    def test_capacity_boundaries(self):
        self.assertEqual(capacity.usage(300_000_000, 750_000_000, 4_250_000_000)["egress"]["alert"], 85)
        self.assertEqual(capacity.usage(299_999_999, 0, 0)["database"]["alert"], 0)
        out = capacity.forecast(year=2027, daily=200, credits=30, other_messages=0, baseline=0, storage=0,
                                bill_bytes=8000, attachment_bytes=0, client_egress=20000, backup_egress=0)
        self.assertEqual(sum(item["bills"] for item in out), 73000)
        self.assertEqual(out[3]["estimated_message_paise"], 20700)
        self.assertEqual(out[-1]["usage"]["database"]["bytes"], 584_000_000)

    def test_legacy_frozen_history(self):
        path = self.root / "fixture.db"
        db = sqlite3.connect(path)
        db.executescript("""
            create table customers(customer_id integer,name text,phone text);
            create table transactions(txn_id int,customer_id int,txn_date text,txn_type text,
                                      amount_paise int,status text);
            create table app_settings(setting_key text,setting_value text);
            insert into app_settings values ('interest_annual_rate','0.18');
            insert into customers values(1,'sample','0000000000');
            insert into transactions values(1,1,'2026-01-01','DEBIT',36500,'POSTED'),
                (2,1,'2026-01-02','CREDIT',500,'VOID'), (3,1,'2026-01-03','CREDIT',18250,'POSTED');
        """)
        db.close()
        until = dt.date(2026, 1, 4)
        report = legacy.analyse(path, until)
        expected = dict(legacyId=1, principalPaise=18250, interestPaise=45, totalDuePaise=18295,
                        posted=2, void=1, debitsPaise=36500, creditsPaise=18250)
        self.assertEqual(report["statements"], [expected])
        self.assertEqual(legacy.analyse(path, until, [expected])["issues"], [])
        self.assertEqual(legacy.analyse(path, until, [])["issues"], [["missing_target", 1]])
        folder = legacy.export(path, self.root, report)
        unpacked = self.root / "clear"
        bundle.verify(folder, self.key, unpacked)
        self.assertEqual((unpacked / "00000000.bin").read_bytes(), path.read_bytes())
        self.assertEqual(report["sha256"], legacy.source_hash(path))

    def test_storage_download_round_trip(self):
        conn = MagicMock()
        obj = ("private", "nested name/sample", "rev", 4, "text/plain", None, None, {})
        response = io.BytesIO(b"data")
        response.status = 200
        with patch.dict(os.environ, BUNK_STORAGE_API_KEY="dummy"), \
                patch.object(backup, "objects", return_value=[obj]), \
                patch.object(backup.http.client, "HTTPSConnection") as endpoint:
            endpoint.return_value.getresponse.return_value = response
            folder = backup.export_storage(conn, self.root, "x" * 20)
        self.assertEqual(endpoint.return_value.request.call_args.args[1],
                         "/storage/v1/object/authenticated/private/nested%20name/sample")
        recovered = self.root / "files"
        bundle.verify(folder, self.key, recovered)
        self.assertEqual((recovered / "00000000.bin").read_bytes(), b"data")

    def test_missing_drive_alerts_without_secrets(self):
        with patch.dict(os.environ, BUNK_BACKUP_ROOT=str(self.root)), \
                patch.object(schedule.sys, "argv", ["schedule.py", "tick"]), \
                patch.object(schedule, "notify") as alert, self.assertRaises(SystemExit):
            schedule.main()
        alert.assert_called_once_with("Bunk backup tick failed. Check the protected runner.")

    @unittest.skipUnless(os.getenv("BUNK_DRILL_PORT"), "optional localhost PostgreSQL integration test")
    def test_postgres_snapshot_and_rehearsal(self):
        # A unique DB on the operator's disposable loopback server, no drops or hosted connections.
        name = "bunk_ops_test_" + uuid.uuid4().hex
        with backup.local() as admin:
            admin.autocommit = True
            admin.execute(sql.SQL("create database {}").format(sql.Identifier(name)))
        with psycopg.connect(dbname=name, host="127.0.0.1", hostaddr="127.0.0.1", user="postgres",
                             port=int(os.environ["BUNK_DRILL_PORT"]), password=os.environ["BUNK_DRILL_PASSWORD"],
                             sslmode="disable") as conn:
            conn.execute("""
                create schema auth;
                create schema supabase_migrations;
                create table supabase_migrations.schema_migrations(version text);
                insert into supabase_migrations.schema_migrations values ('12345678912345');
                create table auth.users(id uuid, email text, phone text, created_at timestamptz,
                                        updated_at timestamptz, encrypted_password text);
                insert into auth.users values (gen_random_uuid(), 'x@example.test',null,now(),now(),'excluded');
                create table public.ledger_transactions(id int, amount_paise bigint, created_at timestamptz);
                create table public.ledger_entries(id int, transaction_id int, direction text,
                                                  amount_paise bigint, created_at timestamptz);
                insert into public.ledger_transactions values (1, 55000, now()), (2, 300, '2020-01-01');
                insert into public.ledger_entries values
                    (1,1,'DEBIT',55000,now()),(2,1,'CREDIT',55000,now()),
                    (3,2,'DEBIT',300,'2020-01-01'),(4,2,'CREDIT',300,'2020-01-01');
            """)
            conn.commit()
            folder = backup.export_tables(conn, self.root, "local")
            conn.commit()
            self.assertEqual(backup.drill(conn, folder, self.key), 3)
            files = bundle.verify(folder, self.key)["records"]
            self.assertNotIn("encrypted_password", files[-1]["columns"])
            delta = backup.export_tables(conn, self.root, "local", 3)
            conn.commit()
            files = bundle.verify(delta, self.key)["records"]
            self.assertEqual([entry["rows"] for entry in files], [2, 1, 1])
            conn.execute("update public.ledger_entries set amount_paise=111 where id=2")
            conn.commit()
            folder = backup.export_tables(conn, self.root, "local")
            conn.commit()
            with self.assertRaisesRegex(ValueError, "Ledger verification failed"):
                backup.drill(conn, folder, self.key)
