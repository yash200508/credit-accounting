"""Offline verification of the scheduler. No task is registered or executed."""
import datetime as dt
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import notify


class ReminderTests(unittest.TestCase):
    ref = "b" * 20
    token = "unit-test-only-" + "x" * 38

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.root = self.base / "profile with spaces" / self.ref
        for name in ("task", "http.client.HTTPSConnection"):
            mock = patch("notify." + name)
            setattr(self, "task" if name == "task" else "http", mock.start())
            self.addCleanup(mock.stop)

    def test_plan_and_approval_are_local(self):
        with patch("sys.stdout", new_callable=io.StringIO), patch("sys.stderr", new_callable=io.StringIO):
            self.assertEqual(notify.main(["--project", self.ref]), 0)
            for action in ("install", "uninstall"):
                self.assertEqual(notify.main([action, "--project", self.ref]), 2)
                self.assertEqual(notify.main([action, "--project", self.ref,
                                              "--approve-project", "x" * 20]), 2)
        self.task.assert_not_called()
        self.http.assert_not_called()

    def test_installer_never_writes_plaintext_or_replaces_existing_job(self):
        python = self.base / "python.exe"
        python.with_name("pythonw.exe").touch()
        with patch.object(sys, "executable", str(python)), patch.object(notify, "protect", return_value=b"sealed"):
            notify.install(self.root, self.ref, self.token)
            action = self.task.call_args.args
            self.assertIn("/IT", action)
            self.assertIn("LIMITED", action)
            self.assertIn("MINUTE", action)
            self.assertNotIn("/F", action)
            self.assertNotIn(self.token, repr(action))
            self.assertIn('"' + str(self.root / notify.RUNNER) + '"', action[action.index("/TR") + 1])
            self.assertEqual((self.root / notify.SECRET_FILE).read_bytes(), b"sealed")
            with self.assertRaises(FileExistsError):
                notify.install(self.root, self.ref, self.token)
            self.assertEqual(self.task.call_count, 1)
            notify.uninstall(self.root, self.ref)
            self.assertFalse(self.root.exists())
            self.task.assert_called_with("/Delete", "/TN", notify.task_name(self.ref), "/F")
            self.task.side_effect = OSError("Task already exists")
            with self.assertRaises(OSError):
                notify.install(self.root, self.ref, self.token)
            self.assertFalse((self.root / notify.SECRET_FILE).exists())
        self.http.assert_not_called()

    def test_dispatch_rejects_redirects_failures_and_malformed_http_200(self):
        conn = self.http.return_value
        response = conn.getresponse.return_value
        response.status = 302
        self.assertEqual(notify.post(self.ref, self.token, daily=False), "http-302")
        self.http.assert_called_once_with(f"{self.ref}.supabase.co", timeout=45)
        self.assertEqual(conn.request.call_args.args, ("POST", "/functions/v1/bunk-dispatch"))
        self.assertEqual(conn.request.call_args.kwargs["headers"]["Authorization"], "Bearer " + self.token)
        conn.close.assert_called_once()
        response.status = 200
        body = {"configurationError": False, "active": ["whatsapp"], "sent": 1, "failed": 0, "unknown": 0}
        for change, expected in [({}, "ok"), ({"failed": 1}, "failed"), ({"unknown": 1}, "unknown"),
                                 ({"sent": True}, "response"), ({"configurationError": True}, "configuration"),
                                 ({"active": ["push"]}, "whatsapp-disabled")]:
            response.read.return_value = json.dumps({**body, **change}).encode()
            self.assertEqual(notify.post(self.ref, self.token, daily=False), expected)
        response.read.return_value = b'{"ok":true}'
        self.assertEqual(notify.post(self.ref, self.token, daily=True), "ok")
        self.assertEqual(conn.request.call_args.args[1], "/functions/v1/bunk-dispatch?task=daily")
        response.read.return_value = b"not-json"
        self.assertNotEqual(notify.post(self.ref, self.token, daily=True), "ok")
        conn.request.side_effect = TimeoutError
        self.assertEqual(notify.post(self.ref, self.token, daily=False), "transport")

    def test_credential_and_destination_guards(self):
        with self.assertRaises(ValueError):
            notify.post("a" * 20 + ".example", self.token, daily=False)
        for value in ("weak", self.token + "\r\nX-Test: x"):
            self.assertEqual(notify.post(self.ref, value, daily=True), "credential")
        self.root.mkdir(parents=True)
        (self.root / notify.SECRET_FILE).write_bytes(b"encrypted")
        with patch.object(notify, "protect", return_value=json.dumps({"ref": "x" * 20, "token": self.token})):
            with self.assertRaises(ValueError):
                notify.tick(self.root, self.ref, dt.datetime.now(notify.INDIA))
        self.http.assert_not_called()

    def test_daily_after_0800_india_catchup_and_sticky_issue(self):
        self.root.mkdir(parents=True)
        (self.root / notify.SECRET_FILE).write_bytes(b"encrypted")
        morning = dt.datetime(2027, 1, 3, 2, 30, tzinfo=dt.timezone.utc)
        with patch.object(notify, "protect", return_value=json.dumps({"ref": self.ref, "token": self.token})), \
                patch.object(notify, "post", side_effect=[
                    "ok", "transport", "ok", "ok", "unknown", "ok", "ok", "ok"]) as post:
            for elapsed, expected in [(-1, True), (0, False), (1, False), (2, True), (1600, True)]:
                self.assertEqual(notify.tick(self.root, self.ref, morning + dt.timedelta(minutes=elapsed)), expected)
            self.assertEqual([call.kwargs["daily"] for call in post.call_args_list],
                             [False, True, False, True, False, False, True, False])
        state = notify.previous(self.root)
        self.assertEqual(state["lastSweep"], "2027-01-04")
        self.assertEqual(state["lastIssue"]["dispatch"], "unknown")
        self.assertNotIn(self.token, json.dumps(state))
        self.http.assert_not_called()

    @unittest.skipUnless(sys.platform == "win32", "User-scoped protection is Windows-only")
    def test_protection_roundtrip(self):
        sample = self.token.encode()
        encrypted = notify.protect(sample)
        self.assertNotIn(sample, encrypted)
        self.assertEqual(notify.protect(encrypted, decrypt=True), sample)

    def test_health_requires_recent_dispatch_and_due_sweep(self):
        morning = dt.datetime(2027, 2, 1, 8, 1, tzinfo=notify.INDIA)
        status = {"checked": morning.isoformat(), "dispatch": "ok", "lastSweep": "2027-02-01"}
        self.assertTrue(notify.healthy(status, morning))
        self.assertFalse(notify.healthy(status, morning + dt.timedelta(minutes=3)))
        self.assertFalse(notify.healthy(status, morning - dt.timedelta(seconds=1)))
        self.assertFalse(notify.healthy({**status, "lastSweep": "2027-01-31"}, morning))
        self.assertFalse(notify.healthy({**status, "dispatch": "unknown"}, morning))
        self.assertFalse(notify.healthy({}, morning))


if __name__ == "__main__":
    unittest.main()
