"""Opt-in Windows reminder and outbox scheduler. The default plan performs no I/O."""
from __future__ import annotations

import argparse
import ctypes
import datetime as dt
import getpass
import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

INDIA = dt.timezone(dt.timedelta(hours=5, minutes=30))
SECRET_FILE = "dispatch.dpapi"
STATE_FILE = "health.json"
RUNNER = "notify.py"


def project(value: str) -> str:
    if not re.fullmatch(r"[a-z0-9]{20}", value):
        raise ValueError("Use a project reference, not a URL")
    return value


def protect(data: bytes, *, decrypt=False) -> bytes:
    """DPAPI scope is the current Windows user on this computer."""
    class Blob(ctypes.Structure):
        _fields_ = [("size", ctypes.c_uint32), ("data", ctypes.c_void_p)]

    storage = ctypes.create_string_buffer(data)
    source = Blob(len(data), ctypes.addressof(storage))
    result = Blob()
    api = ctypes.windll.crypt32
    fn = api.CryptUnprotectData if decrypt else api.CryptProtectData
    # No machine-wide flag. Never prompt from the background task.
    if not fn(ctypes.byref(source), None, None, None, None, 1, ctypes.byref(result)):
        raise RuntimeError("Credential unavailable")
    try:
        return ctypes.string_at(result.data, result.size)
    finally:
        ctypes.memset(result.data, 0, result.size)
        ctypes.windll.kernel32.LocalFree(ctypes.c_void_p(result.data))


def valid_token(token: str) -> bool:
    return bool(re.fullmatch(r"[!-~]{32,512}", token))


def post(ref: str, token: str, *, daily: bool) -> str:
    """No redirects, retries, arbitrary hosts, account data or response bodies in logs."""
    if not valid_token(token):
        return "credential"
    request = http.client.HTTPSConnection(f"{project(ref)}.supabase.co", timeout=45)
    try:
        path = "/functions/v1/bunk-dispatch" + ("?task=daily" if daily else "")
        request.request("POST", path, body=b"{}",
                        headers={"Content-Type": "application/json", "Authorization": "Bearer " + token})
        response = request.getresponse()
        if response.status != 200:
            return "http-" + str(response.status)
        raw = response.read(4097)
        if len(raw) > 4096:
            return "response"
        result = json.loads(raw)
        if not isinstance(result, dict):
            return "response"
        if daily:
            return "ok" if result.get("ok") is True else "daily"
        if result.get("configurationError") is not False:
            return "configuration"
        if not isinstance(result.get("active"), list) or "whatsapp" not in result["active"]:
            return "whatsapp-disabled"
        if any(type(result.get(k)) is not int or not 0 <= result[k] <= 16
               for k in ("sent", "failed", "unknown")):
            return "response"
        if result["unknown"]:
            return "unknown"
        if result["failed"]:
            return "failed"
        return "ok"
    except (OSError, http.client.HTTPException, ValueError):
        return "transport"
    finally:
        request.close()


def previous(root: Path) -> dict:
    path = root / STATE_FILE
    return json.loads(path.read_text(encoding="utf8")) if path.exists() else {}


def record(root: Path, summary: dict) -> None:
    with tempfile.NamedTemporaryFile(mode="w", dir=root, delete=False, encoding="utf8") as handle:
        json.dump(summary, handle)
    os.replace(handle.name, root / STATE_FILE)


def tick(root: Path, ref: str, now: dt.datetime) -> bool:
    credential = json.loads(protect((root / SECRET_FILE).read_bytes(), decrypt=True))
    if credential["ref"] != project(ref) or not valid_token(credential["token"]):
        raise ValueError("Wrong project or credential")
    state = previous(root)
    local = now.astimezone(INDIA)
    today = local.date().isoformat()
    state["checked"] = local.isoformat(timespec="seconds")
    # After sleep or a restart, catch up once after 08:00. The server also
    # deduplicates the weekly reminder if the daily response is lost.
    if local.hour >= 8 and state.get("lastSweep") != today:
        state["sweep"] = post(ref, credential["token"], daily=True)
        if state["sweep"] == "ok":
            state["lastSweep"] = today
    state["dispatch"] = post(ref, credential["token"], daily=False)
    healthy = state.get("sweep", "ok") == "ok" and state["dispatch"] == "ok"
    if not healthy:
        state["lastIssue"] = {
            k: state.get(k) for k in ("checked", "sweep", "dispatch")
        }
    record(root, state)
    return healthy


def task_name(ref: str) -> str:
    return "Bunkwise-notifications-" + project(ref)


def healthy(summary: dict, now: dt.datetime) -> bool:
    if not summary:
        return False
    local = now.astimezone(INDIA)
    age = local - dt.datetime.fromisoformat(summary["checked"])
    return (dt.timedelta() <= age < dt.timedelta(minutes=3)
            and summary["dispatch"] == "ok" and summary.get("sweep", "ok") == "ok"
            and (local.hour < 8 or summary.get("lastSweep") == local.date().isoformat()))


def task(*args: str) -> None:
    # No shell, credentials or editable script source in the task definition.
    program = Path(os.environ["SystemRoot"]) / "System32" / "schtasks.exe"
    subprocess.run([str(program), *args], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, check=True, timeout=30)


def install(root: Path, ref: str, token: str) -> None:
    if not valid_token(token):
        raise ValueError("Invalid dispatch credential")
    python = Path(sys.executable).with_name("pythonw.exe")
    if not python.is_file():
        raise ValueError("Use a Windows Python installation with pythonw.exe")
    runner = root / RUNNER
    action = subprocess.list2cmdline([str(python), "-I", str(runner), "tick", "--project", project(ref)])
    if len(action) > 260 or "%" in action:
        raise ValueError("Unsupported task path")
    # Fail closed on old files or existing tasks. Never overwrite a task.
    root.mkdir(parents=True, exist_ok=False)
    try:
        runner.write_bytes(Path(__file__).read_bytes())
        encrypted = protect(json.dumps({"ref": ref, "token": token}).encode())
        (root / SECRET_FILE).write_bytes(encrypted)
        task("/Create", "/TN", task_name(ref), "/TR", action, "/SC", "MINUTE",
             "/MO", "1", "/IT", "/RL", "LIMITED")
    except Exception:
        (root / SECRET_FILE).unlink(missing_ok=True)
        runner.unlink(missing_ok=True)
        if not any(root.iterdir()):
            root.rmdir()
        raise


def uninstall(root: Path, ref: str) -> None:
    if not (root / RUNNER).is_file():
        raise ValueError("No installed runner")
    # Fail closed even if Windows fails to remove the task. Already claimed
    # messages may finish, but subsequent ticks will not have a token.
    (root / SECRET_FILE).unlink(missing_ok=True)
    task("/Delete", "/TN", task_name(ref), "/F")
    (root / STATE_FILE).unlink(missing_ok=True)
    (root / RUNNER).unlink()
    if not any(root.iterdir()):
        root.rmdir()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", nargs="?", default="plan",
                        choices=("plan", "install", "status", "tick", "uninstall"))
    parser.add_argument("--project", type=project, required=True)
    parser.add_argument("--approve-project")
    args = parser.parse_args(argv)
    ref = args.project
    if args.action == "plan":
        print(f"{task_name(ref)}: daily 08:00 IST sweep, minute dispatch of all enabled channels.")
        print("Plan only. No task installed and no provider contacted.")
        return 0
    if args.action in ("install", "uninstall") and args.approve_project != ref:
        print("Repeat the approved project reference with --approve-project.", file=sys.stderr)
        return 2
    if sys.platform != "win32":
        print("Use Windows Task Scheduler on the trusted station computer.", file=sys.stderr)
        return 2
    root = Path(os.environ["LOCALAPPDATA"]) / "Bunkwise" / "Notifications" / ref
    if args.action == "tick":
        if Path(__file__).resolve() != (root / RUNNER).resolve():
            return 2
        return 0 if tick(root, ref, dt.datetime.now(INDIA)) else 1
    if args.action == "status":
        task("/Query", "/TN", task_name(ref))
        summary = previous(root)
        print(json.dumps(summary, indent=2))
        return 0 if (root / SECRET_FILE).is_file() and healthy(summary, dt.datetime.now(INDIA)) else 1
    if args.action == "install":
        if not sys.stdin.isatty():
            return 2
        install(root, ref, getpass.getpass("Notification dispatch secret (hidden): "))
        print("Installed for this signed-in Windows user. Check status after two minutes.")
    else:
        uninstall(root, ref)
        print("Removed the task and its local credential.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        sys.exit("Notification scheduler could not complete. Check the account, task, and protected files.")
