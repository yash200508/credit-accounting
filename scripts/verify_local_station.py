"""Check Auth, PostgREST and Storage on a fresh, disposable CI Supabase stack.

Only the loopback URL and this repository's specific Docker database are allowed.
Uses synthetic users with random, ephemeral passwords. The stack is removed by CI.
"""

import base64
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import uuid
from http.client import HTTPConnection


DATABASE = "supabase_db_credit-accounting-phase1-local-gamid"
STATION = "a1000000-0000-0000-0000-000000000001"
ROLES = {1: "OWNER", 3: "MANAGER", 4: "ATTENDANT", 5: "CUSTOMER", 6: "DRIVER"}


def psql(statement):
    subprocess.run(
        ["docker", "exec", "-i", DATABASE, "psql", "-X", "-q", "-U", "postgres",
         "-d", "postgres", "-v", "ON_ERROR_STOP=1"],
        input=statement, encoding="utf-8", check=True,
    )


def api(path, key, token=None, payload=None, expected=(200,), verb=None):
    # No proxies, redirects, external hosts, credentials in logs or request tracing.
    conn = HTTPConnection("127.0.0.1", 54321, timeout=15)
    headers = {"apikey": key}
    if token:
        headers["Authorization"] = "Bearer " + token
    if isinstance(payload, bytes):
        headers["Content-Type"] = "image/jpeg"
    elif payload is not None:
        payload = json.dumps(payload).encode()
        headers["Content-Type"] = "application/json"
    try:
        conn.request(verb or ("GET" if payload is None else "POST"), path, payload, headers)
        response = conn.getresponse()
        data = response.read()
        if response.status not in expected:
            raise RuntimeError(f"Unexpected HTTP {response.status} from {path}")
        if response.status >= 400:
            return None
        return json.loads(data) if "json" in response.getheader("Content-Type", "") else data
    finally:
        conn.close()


def main():
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Only run in the disposable GitHub-hosted CI job")
    local = json.load(sys.stdin)
    if local["API_URL"].rstrip("/") not in {"http://127.0.0.1:54321", "http://localhost:54321"}:
        raise SystemExit("Expected the local Supabase gateway")
    key = local["ANON_KEY"]
    admin = local["SERVICE_ROLE_KEY"]
    password = secrets.token_hex(24)
    # Only activate passwordless, synthetic accounts in the throwaway stack.
    psql(f"""
      update auth.users set encrypted_password=extensions.crypt('{password}',extensions.gen_salt('bf')),
        confirmation_token='', recovery_token='', email_change='', email_change_token_new='',
        email_change_token_current='', phone_change='', phone_change_token='', reauthentication_token=''
      where id::text ~ '^10000000-0000-0000-0000-00000000000[123456]$'
        and email like '%@example.test' and encrypted_password is null;
    """)
    tokens = {}
    for suffix, role in ROLES.items():
        auth = api("/auth/v1/token?grant_type=password", key, payload={
            "email": role.lower() + "-a@example.test", "password": password,
        })
        if auth["user"]["id"] != f"10000000-0000-0000-0000-00000000000{suffix}":
            raise RuntimeError(f"Wrong {role} identity")
        tokens[role] = auth["access_token"]
        state = api("/rest/v1/rpc/bunk", key, tokens[role],
                    {"action": "state", "payload": {"stationId": STATION}})
        if state["role"] != role or (role in {"ATTENDANT", "DRIVER"} and state["customers"]):
            raise RuntimeError(f"Incorrect {role} scope")
        print(f"Verified {role} sign-in and station state")
    api("/rest/v1/rpc/bunk", key, key, {"action": "state", "payload": {"stationId": STATION}},
        expected=(401, 403))
    # Install the same private bucket and policy used by the station clients.
    if not api("/storage/v1/bucket/station-proof", admin, admin, expected=(200, 400, 404)):
        api("/storage/v1/bucket", admin, admin, {
            "id": "station-proof", "name": "station-proof", "public": False,
            "file_size_limit": 400000, "allowed_mime_types": ["image/jpeg"],
        }, expected=(200, 201))
    for name in ("station-proof", "check-proof"):
        psql(Path(f"supabase/storage/{name}.sql").read_text(encoding="utf-8"))
    entry = api("/rest/v1/rpc/bunk", key, tokens["OWNER"], {
        "action": "entry", "payload": {"stationId": STATION, "key": str(uuid.uuid4()),
        "kind": "EXPENSE", "label": "Demo invoice", "amount": 1000, "method": "CASH"},
    })
    file = f"/station-proof/{STATION}/{entry['id']}.jpg"
    # One white pixel, with no external image tools or personal files.
    image = base64.b64decode(
        "/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYn"
        "KSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgo"
        "KCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAA"
        "AAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAAAP/E"
        "ABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AKpAB//Z"
    )
    api("/storage/v1/object" + file, key, tokens["OWNER"], image, expected=(200, 201))
    api("/storage/v1/object" + file, key, tokens["OWNER"], image, expected=(400, 409))
    for role, token in tokens.items():
        allowed = role in {"OWNER", "MANAGER"}
        result = api("/storage/v1/object/authenticated" + file, key, token,
                     expected=(200,) if allowed else (400, 403, 404))
        if allowed and result != image:
            raise RuntimeError(f"Image download mismatch for {role}")
    print("Verified private expense upload, duplicate protection and all five read scopes")


if __name__ == "__main__":
    main()
