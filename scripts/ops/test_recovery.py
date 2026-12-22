"""Use only synthetic fixtures in disposable PostgreSQL databases, never a hosted connection."""
from __future__ import annotations

import base64
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
import hashlib
import io
import os
from pathlib import Path
import secrets
import tempfile
import time
import unittest
import uuid
from unittest.mock import patch

import psycopg
from psycopg.types.json import Jsonb
from pyrage import x25519

import backup
import bundle
import recovery
import rehearse

REF = "syntheticexampleabcd"
STATION = "a1000000-0000-0000-0000-000000000001"
PROOF = base64.b64decode(
    "/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYn"
    "KSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgo"
    "KCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAA"
    "AAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/E"
    "ABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKpAB//Z"
)


def make_proof(conn, register_station):
    recovery.storage_schema(conn)
    conn.execute("insert into storage.buckets values ('station-proof','station-proof',false,400000,"
                 "array['image/jpeg'])")
    entry = conn.execute("select id from app_private.bunk_entries where kind='EXPENSE'").fetchone()[0]
    name = f"{STATION}/{entry}.jpg"
    conn.execute("insert into storage.objects values ('station-proof',%s,'v1',%s,null,%s)",
                 (name, Jsonb({"size": len(PROOF), "mimetype": "image/jpeg", "eTag": "v1"}), Jsonb({})))
    conn.execute("insert into storage.buckets values ('station-register','station-register',false,10485760,"
                 "array['image/jpeg','application/pdf','image/png'])")
    scan = f"{register_station}/{hashlib.sha256(PROOF).hexdigest()}.jpg"
    conn.execute("insert into storage.objects values ('station-register',%s,'v1',%s,null,%s)",
                 (scan, Jsonb({"size": len(PROOF), "mimetype": "image/jpeg", "eTag": "v1"}), Jsonb({})))
    conn.commit()
    return name, scan


def make_register(conn):
    """Use the normal owner review and commit actions on a second, empty synthetic station."""
    owner = "10000000-0000-0000-0000-000000000001"
    station = str(uuid.uuid4())
    today = conn.execute("""
        insert into public.stations(id,organization_id,station_code,display_name,time_zone_name,created_by,updated_by)
        values(%s,'a0000000-0000-0000-0000-000000000001','DRILL','Synthetic register','Asia/Kolkata',%s,%s)
        returning (statement_timestamp() at time zone time_zone_name)::date
    """, (station, owner, owner)).fetchone()[0]
    earlier = (today - timedelta(days=35)).isoformat()
    book = dict(bookRef="Drill A", cutover=today.isoformat(), cashPaise=150000, bankPaise=275000, pumps=[],
                suppliers=[dict(name="Sample depot", ref="A 10", paise=4600)],
                archive=[dict(day=earlier, ref="A 20", paise=100, kind="EXPENSE")],
                accounts=[dict(legacyId=42, name="Drill Transport", phone="+15550004421", mode="recorded",
                               principalPaise=90000, limitPaise=150000, interestPaise=50, bookRef="A 1",
                               rateBps=1800, dueDays=30, graceDays=5,
                               history=[dict(kind=k, day=earlier, ref=ref, paise=v) for k, ref, v in (
                                   ("CREDIT", "A 2", 100000), ("PAYMENT", "A 3", 10000),
                                   ("INTEREST", "A 4", 50))])])
    conn.execute("set local role authenticated")
    conn.execute("select set_config('request.jwt.claim.sub',%s,true)", (owner,))
    payload = dict(stationId=station, book=book)
    review = conn.execute("select public.bunk('paper_review',%s)", (Jsonb(payload),)).fetchone()[0]
    payload.update(review=review["review"], key=str(uuid.uuid4()), confirm="Synthetic register")
    conn.execute("select public.bunk('paper_commit',%s)", (Jsonb(payload),))
    conn.execute("reset role")
    account = conn.execute("select account_id from app_private.bunk_opening_accounts where station_id=%s",
                           (station,)).fetchone()[0]
    conn.commit()
    return station, account, book


def review_customer_book(conn):
    """An independent customer transfer after the synthetic station has closed its shift."""
    today, name = conn.execute("""
        select (statement_timestamp() at time zone time_zone_name)::date,display_name
        from public.stations where id=%s
    """, (STATION,)).fetchone()
    previous = (today - timedelta(days=4)).isoformat()
    item = dict(legacyId=600, autoId=True, name="Partial example", phone="", address="Page Lane",
                mode="recorded", scope="partial",
                principalPaise=12000, limitPaise=35000, interestPaise=130, bookRef="Page 600",
                rateBps=1800, dueDays=30, graceDays=5, openingDay=previous,
                openingPrincipalPaise=14000, openingInterestPaise=150,
                history=[dict(kind="PAYMENT", day=previous, paise=2000, ref="Receipt B"),
                         dict(kind="WAIVER", day=previous, paise=20, ref="Note B")])
    data = dict(stationId=STATION, book=dict(cutover=today.isoformat(), bookRef="Credit drill", accounts=[item]))
    conn.execute("set local role authenticated")
    conn.execute("select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true)")
    review = conn.execute("select public.bunk('credit_book_review',%s)", (Jsonb(data),)).fetchone()[0]
    return Jsonb(dict(data, review=review["review"], key=str(uuid.uuid4()), confirm=name))


@unittest.skipUnless(os.getenv("BUNK_DRILL_PORT"), "requires a disposable local PostgreSQL server")
class RecoverStation(unittest.TestCase):
    def probe(self, conn, workspace):
        self.assertEqual((workspace / "00000000.bin").read_bytes(), PROOF)
        self.assertEqual((workspace / "00000001.bin").read_bytes(), PROOF)
        self.assertEqual(conn.execute("""
            select count(*), count(*) filter(where method='CREDIT'), sum(amount_paise), sum(volume_ml),
                (select count(*) from app_private.bunk_shifts where status='CLOSED'),
                (select stock_ml from app_private.bunk_products),
                (select sum(amount_paise) from app_private.bunk_entries where kind='REPAYMENT'),
                (select count(*) from public.ledger_transactions where station_id=%s),
                (select count(*) from public.ledger_entries e join public.ledger_transactions t
                    on e.transaction_id=t.id where t.station_id=%s),
                (select count(*) from auth.users where encrypted_password is not null)
            from app_private.bunk_bills
        """, (STATION, STATION)).fetchone(), (200, 30, 9400000, 940000, 1, 2000000, 850000, 33, 66, 0))
        self.assertEqual(conn.execute("""
            select outstanding_principal_paise, outstanding_interest_paise, available_credit_paise
            from app_private.calculate_credit_account_obligations(%s)
        """, (self.imported,)).fetchone(), (12000, 130, 23000))
        self.assertEqual(conn.execute("""
            select c.address, o.legacy_id from public.credit_accounts a
            join public.customers c on c.id=a.customer_id
            join app_private.bunk_opening_accounts o on o.account_id=a.id
            where a.id=%s
        """, (self.imported,)).fetchone(), ("Page Lane", 1))
        station, account_id, book = self.register
        self.assertEqual(conn.execute("""
            select outstanding_principal_paise, outstanding_interest_paise, available_credit_paise
            from app_private.calculate_credit_account_obligations(%s)
        """, (account_id,)).fetchone(), (90000, 50, 60000))
        conn.execute("set local role authenticated")
        for suffix, role in [(1, "OWNER"), (3, "MANAGER"), (4, "ATTENDANT"), (5, "CUSTOMER"), (6, "DRIVER")]:
            uid = f"10000000-0000-0000-0000-00000000000{suffix}"
            conn.execute("select set_config('request.jwt.claim.sub',%s,true)", (uid,))
            state = conn.execute("select public.bunk('state',%s)", (Jsonb({"stationId": STATION}),)).fetchone()[0]
            self.assertEqual(state["role"], role)
            self.assertEqual(state["userId"], uid)
            self.assertEqual("accessMembers" in state, role == "OWNER")
            if role in {"OWNER", "MANAGER", "CUSTOMER"}:
                account = next(row for row in state["customers"] if row["id"] == "a3000000-0000-0000-0000-000000000001")
                self.assertEqual(account["principal"], 50000)
                self.assertEqual(account["available"], account["limit"] - 50000)
                if role == "CUSTOMER":
                    self.assertEqual(len(state["customers"]), 1)
            else:
                self.assertEqual(state["customers"], [])
            self.assertEqual(conn.execute("select bucket_id from storage.objects order by bucket_id").fetchall(),
                             {"OWNER": [("station-proof",), ("station-register",)],
                              "MANAGER": [("station-proof",)]}.get(role, []))
            register = "select public.bunk('paper_archive',%s)"
            params = (Jsonb({"stationId": station}),)
            history = "select public.bunk_paper_archive(%s,%s)"
            if role == "OWNER":
                self.assertEqual(conn.execute(register, params).fetchone()[0]["book"], book)
                credit = conn.execute(history, (STATION, self.imported)).fetchone()[0]
                self.assertEqual((credit["count"], credit["closingP"], credit["closingI"]), (4, 12000, 130))
                self.assertEqual(credit["rows"][-1]["kind"], "WAIVER")
                statement = conn.execute(history, (station, account_id)).fetchone()[0]
                self.assertEqual((statement["count"], statement["closingP"], statement["closingI"]), (3, 90000, 50))
            else:
                with self.assertRaisesRegex(psycopg.errors.RaiseException, "BUNK_FORBIDDEN"), conn.transaction():
                    conn.execute(register, params)
                with self.assertRaisesRegex(psycopg.errors.RaiseException, "BUNK_NO_ACCESS"), conn.transaction():
                    conn.execute(history, (station, account_id))
        conn.execute("reset role")

    def test_concurrent_customer_book_retry(self):
        with rehearse.new_database() as conn:
            rehearse.initialize(conn)
            payload = review_customer_book(conn)
            statement = "select public.bunk('credit_book_commit',%s)"
            first = conn.execute(statement, (payload,)).fetchone()[0]
            conn.execute("reset role")
            # The first write is still uncommitted when the second connection
            # submits it. Verify the wait, then require the same batch receipt.
            with psycopg.connect(dbname=conn.info.dbname, host="127.0.0.1", hostaddr="127.0.0.1", user="postgres",
                                 port=int(os.environ["BUNK_DRILL_PORT"]), password=os.environ["BUNK_DRILL_PASSWORD"],
                                 sslmode="disable", connect_timeout=5) as retry, ThreadPoolExecutor(1) as pool:
                retry.execute("set local statement_timeout='12s'")
                retry.execute("set local role authenticated")
                retry.execute("select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true)")
                pid = retry.info.backend_pid
                pending = pool.submit(retry.execute, statement, (payload,))
                deadline = time.monotonic() + 5
                waiting = False
                try:
                    while time.monotonic() < deadline and not pending.done():
                        if conn.execute("select pg_backend_pid()=any(pg_blocking_pids(%s))", (pid,)).fetchone()[0]:
                            waiting = True
                            break
                        time.sleep(0.02)
                finally:
                    conn.commit()
                self.assertEqual(pending.result(timeout=12).fetchone()[0], first)
                self.assertTrue(waiting)
            self.assertEqual(conn.execute("""
                select (select count(*) from app_private.bunk_credit_books),
                    (select count(*) from app_private.bunk_opening_accounts),
                    (select count(*) from app_private.bunk_paper_lines),
                    (select count(*) from public.ledger_transactions),
                    (select count(*) from app_private.bunk_bills)
            """).fetchone(), (1, 1, 4, 33, 200))

    def test_encrypted_station_and_file_recovery(self):
        secret = x25519.Identity.generate()
        with tempfile.TemporaryDirectory() as work, patch.dict(os.environ, {
            "BUNK_MANIFEST_KEY_HEX": secrets.token_hex(32),
            "BUNK_AGE_RECIPIENT": str(secret.to_public()), "BUNK_STORAGE_API_KEY": "local-fixture"
        }):
            root = Path(work)
            with rehearse.new_database() as src:
                rehearse.initialize(src, partial_repayment=True)
                self.register = make_register(src)
                credit = review_customer_book(src)
                src.execute("select public.bunk('credit_book_commit',%s)", (credit,))
                src.execute("reset role")
                self.imported = src.execute("select account_id from app_private.bunk_opening_accounts "
                                            "where credit_batch_id is not null").fetchone()[0]
                src.commit()
                name, scan = make_proof(src, self.register[0])
                db = backup.export_tables(src, root, REF)
                src.commit()
                def response():
                    body = io.BytesIO(PROOF)
                    body.status = 200
                    body.getheader = lambda name: "v1"
                    return body

                with patch.object(backup.http.client, "HTTPSConnection") as fixed:
                    fixed.return_value.getresponse.side_effect = response
                    storage = backup.export_storage(src, root, REF)
                    self.assertEqual([call.args[1] for call in fixed.return_value.request.call_args_list],
                                     ["/storage/v1/object/authenticated/station-proof/" + name,
                                      "/storage/v1/object/authenticated/station-register/" + scan])
                src.commit()
                src.execute("update storage.objects set version='v2'")
                src.commit()
                later = backup.export_tables(src, root, REF)
            with self.assertRaisesRegex(ValueError, "Wrong project"):
                recovery.matched(db, storage, secret, REF[::-1])
            with self.assertRaisesRegex(ValueError, "snapshots do not match"):
                recovery.matched(later, storage, secret, REF)
            report = recovery.recover(db, storage, secret, REF, probe=self.probe)
            self.assertGreater(report["foreign_keys"], 0)
            self.assertGreater(report["sequences"], 0)
            self.assertEqual(report["objects"], 2)
            print("Verified five roles, 200 bills, 30 credit sales, partial repayment, paper register and two private images.", report)
            (storage / "00000001.age").write_bytes(b"not the encrypted register scan")
            with self.assertRaisesRegex(ValueError, "Damaged backup"):
                recovery.recover(db, storage, secret, REF)


class ScanChecks(unittest.TestCase):
    def test_original_scan_names(self):
        digest = hashlib.sha256(PROOF).hexdigest()
        for mime, suffix in (("image/jpeg", "jpg"), ("application/pdf", "pdf"), ("image/png", "png")):
            path = f"{STATION}/{digest}.{suffix}"
            backup.validate_scan(path, len(PROOF), mime, digest)
            for bad_path, size, kind in ((path, 10485761, mime), ("../" + path, 100, mime),
                                         (path, 100, "text/plain"), (path.replace(digest, "f" * 64), 100, mime)):
                with self.assertRaisesRegex(ValueError, "Register scan"):
                    backup.validate_scan(bad_path, size, kind, digest)
