"""Check Auth, PostgREST and Storage on a fresh, disposable CI Supabase stack.

Only the loopback URL and this repository's specific Docker database are allowed.
Uses synthetic users with random, ephemeral passwords. The stack is removed by CI.
"""

import base64
from concurrent.futures import ThreadPoolExecutor
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import tomllib
import uuid
from http.client import HTTPConnection


DATABASE = "supabase_db_credit-accounting-phase1-local-gamid"
STATION = "a1000000-0000-0000-0000-000000000001"
ROLES = {1: "OWNER", 3: "MANAGER", 4: "ATTENDANT", 5: "CUSTOMER", 6: "DRIVER"}
CONFIG = Path("supabase/config.toml")
TEST_PHONE = "12025550105"
REGISTER_PHONE = "12025550188"
LOCAL_HOOK = "pg-functions://postgres/public/ci_no_sms"
PLACEHOLDER = {"enabled": True, "account_sid": "test-only",
               "message_service_sid": "test-only", "auth_token": "test-only"}


def test_password():
    # Preserve the station policy while keeping every CI password ephemeral.
    return "Aa4!" + secrets.token_hex(24)


def with_test_phones(source):
    # CLI 2.109.1 disables phone login without a provider, even with test_otp.
    # Supply inert literals, never real credentials. A local SQL hook rejects
    # any attempted delivery outside the built-in test map.
    prefix, marker, rest = source.partition("[auth.sms]\n")
    sms, next_section, tail = rest.partition("\n[")
    if not marker or not next_section or "test_otp" in tomllib.loads(source)["auth"]["sms"]:
        raise RuntimeError("Unexpected local phone settings")
    sms = sms.replace("enable_signup = false", "enable_signup = true", 1)
    sms = sms.replace("enable_confirmations = false", "enable_confirmations = true", 1)
    code = secrets.randbelow(900000) + 100000
    register_code = secrets.randbelow(900000) + 100000
    # The CLI's auth.email.enable_signup switch controls the entire email
    # provider, including sign-in of existing fixtures. Restrict inserts in the
    # disposable database instead, keeping both login methods under test.
    prefix = prefix.replace("enable_signup = false", "enable_signup = true", 1)
    updated = (prefix + marker + sms + f'\n[auth.sms.test_otp]\n{TEST_PHONE} = "{code}"\n'
               + f'{REGISTER_PHONE} = "{register_code}"\n' + next_section + tail)
    prefix, marker, rest = updated.partition("[auth.sms.twilio]\n")
    _, next_section, tail = rest.partition("\n[")
    if not marker or not next_section:
        raise RuntimeError("Expected the default local provider section")
    dummy = "\n".join(f"{k} = {json.dumps(v)}" for k, v in PLACEHOLDER.items())
    updated = prefix + marker + dummy + next_section + tail
    updated += f'\n[auth.hook.send_sms]\nenabled = true\nuri = "{LOCAL_HOOK}"\n'
    validate_simulation(tomllib.loads(updated))
    return updated


def validate_simulation(settings):
    auth = settings["auth"]
    sms = auth["sms"]
    if (settings["project_id"] != DATABASE.removeprefix("supabase_db_")
            or not auth["enable_signup"] or not auth["email"]["enable_signup"] or auth["enable_anonymous_sign_ins"]
            or not sms["enable_signup"] or not sms["enable_confirmations"]
            or sms.get("twilio") != PLACEHOLDER
            or any(isinstance(v, dict) and v.get("enabled") for k, v in sms.items() if k != "twilio")
            or auth["hook"]["send_sms"] != {"enabled": True, "uri": LOCAL_HOOK}
            or set(sms.get("test_otp", {})) != {TEST_PHONE, REGISTER_PHONE}):
        raise RuntimeError("Expected a local-only test code with no SMS provider")
    return sms["test_otp"][TEST_PHONE]


def psql(statement):
    subprocess.run(
        ["docker", "exec", "-i", DATABASE, "psql", "-X", "-q", "-U", "postgres",
         "-d", "postgres", "-v", "ON_ERROR_STOP=1"],
        input=statement, encoding="utf-8", check=True,
    )


def api(path, key, token=None, payload=None, expected=(200,), verb=None, expected_error=None,
        auth_error=None):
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
        if expected_error:
            error = json.loads(data)
            if error.get("code") != "P0001" or error.get("message") != expected_error:
                raise RuntimeError(f"Expected application error {expected_error} from {path}")
        if auth_error and json.loads(data).get("error_code") != auth_error:
            raise RuntimeError(f"Expected authentication error {auth_error} from {path}")
        if response.status >= 400:
            return None
        return json.loads(data) if "json" in response.getheader("Content-Type", "") else data
    finally:
        conn.close()


def recover_proof(key, tokens, source, target):
    """Restore a downloaded encrypted fixture to another private path in this CI stack only."""
    from unittest.mock import patch
    from pyrage import x25519
    from ops import bundle

    original = api("/storage/v1/object/authenticated" + source, key, tokens["MANAGER"])
    secret = x25519.Identity.generate()
    with tempfile.TemporaryDirectory() as work, patch.dict(os.environ, {
        "BUNK_MANIFEST_KEY_HEX": secrets.token_hex(32), "BUNK_AGE_RECIPIENT": str(secret.to_public())
    }):
        archive = bundle.Bundle(Path(work), "storage")
        archive.add([original], bucket="station-proof", name=source)
        output = Path(work) / "restored"
        bundle.verify(archive.finish(), secret, output)
        recovered = (output / "00000000.bin").read_bytes()
        api("/storage/v1/object" + target, key, tokens["OWNER"], recovered, expected=(200, 201))
    for role, token in tokens.items():
        allowed = role in {"OWNER", "MANAGER"}
        result = api("/storage/v1/object/authenticated" + target, key, token,
                     expected=(200,) if allowed else (400, 403, 404))
        if allowed and result != original:
            raise RuntimeError(f"Recovered image mismatch for {role}")
    print("Verified encrypted proof download, restore to private Storage and all five read scopes")


def verify_register_storage(key, admin, tokens, image):
    bucket = "station-register"
    if not api("/storage/v1/bucket/" + bucket, admin, admin, expected=(200, 400, 404)):
        api("/storage/v1/bucket", admin, admin, {
            "id": bucket, "name": bucket, "public": False, "file_size_limit": 10485760,
            "allowed_mime_types": ["image/jpeg", "application/pdf", "image/png"],
        }, expected=(200, 201))
    psql(Path("supabase/storage/station-register.sql").read_text(encoding="utf-8"))
    station = str(uuid.uuid4())
    psql(f"""
        insert into public.stations(id,organization_id,station_code,display_name,time_zone_name,created_by,updated_by)
        select '{station}',organization_id,'SCAN-TEST','Scan fixture',time_zone_name,created_by,updated_by
        from public.stations where id='{STATION}';
    """)
    path = f"/{bucket}/{station}/{hashlib.sha256(image).hexdigest()}.jpg"
    upload, read = "/storage/v1/object" + path, "/storage/v1/object/authenticated" + path
    denied = (400, 401, 403, 404)
    owner = tokens["OWNER"]
    api(upload, key, owner, image, expected=denied)
    today = dt.datetime.now(dt.timezone(dt.timedelta(hours=5, minutes=30))).date()
    payload = {"stationId": station, "book": {
        "bookRef": "Scan fixture", "cutover": today.isoformat(), "cashPaise": 10000,
        "bankPaise": 0, "accounts": [], "pumps": [], "suppliers": [], "archive": []
    }}
    review = api("/rest/v1/rpc/bunk", key, owner, {"action": "paper_review", "payload": payload})
    payload.update(review=review["review"], confirm="Scan fixture", key=str(uuid.uuid4()))
    api("/rest/v1/rpc/bunk", key, owner, {"action": "paper_commit", "payload": payload})
    api(upload.rsplit("/", 1)[0] + "/bad-name.jpg", key, owner, image, expected=denied)
    for role, token in tokens.items():
        if role != "OWNER":
            api(upload, key, token, image, expected=denied)
    api(upload, key, owner, image, expected=(200, 201))
    api(upload, key, owner, image, expected=(400, 409))
    if api(read, key, owner) != image:
        raise RuntimeError("Register scan bytes changed")
    for role, token in tokens.items():
        if role != "OWNER":
            api(read, key, token, expected=denied)
    # Hide the disposable second station before the subsequent browser checks.
    psql(f"update public.stations set is_active=false where id='{station}';")
    api(read, key, owner, expected=denied)
    print("Verified owner-only handover scan upload, duplicate rejection and access after suspension")


def verify_station_day(key, tokens, proof):
    """Only the five unprivileged, disposable Auth sessions may run these commands."""
    def rpc(role, action, *, error=None, **fields):
        payload = {"stationId": STATION, "key": str(uuid.uuid4()), **fields}
        return api("/rest/v1/rpc/bunk", key, tokens[role], {"action": action, "payload": payload},
                   expected=(400,) if error else (200,), expected_error=error)

    def check(condition, reason):
        if not condition:
            raise RuntimeError(reason)

    def retry(action, **fields):
        # Two independent HTTP connections racing with the same command key.
        command = dict(fields, key=str(uuid.uuid4()))
        with ThreadPoolExecutor(max_workers=2) as pool:
            attempts = [pool.submit(rpc, "ATTENDANT", action, **command) for _ in range(2)]
            first, second = (attempt.result() for attempt in attempts)
        check(first.get("id") and first == second, f"{action} replay returned a different result")
        rpc("ATTENDANT", action, error="BUNK_KEY_CONFLICT", **dict(command, label="changed"))

    foreign_station = "b1000000-0000-0000-0000-000000000001"
    for role in tokens:
        rpc(role, "state", stationId=foreign_station, error="BUNK_NO_ACCESS")
    rpc("ATTENDANT", "entry", kind="PURCHASE", error="BUNK_FORBIDDEN")
    rpc("CUSTOMER", "repay", principal=100, method="CASH", error="BUNK_FORBIDDEN")
    account, = rpc("CUSTOMER", "state")["customers"]
    customer = account["id"]
    check(account["principal"] == account["interest"] == 0, "Expected a clean customer fixture")
    product = rpc("OWNER", "product", name="Test petrol", nozzle="P1", rate=10600,
                  stock=3400000, capacity=5000000)["id"]

    def stock(state):
        return next(p["stock"] for p in state["products"] if p["id"] == product)

    supplier = "Sample depot"
    purchase = rpc("MANAGER", "entry", kind="PURCHASE", label=supplier, amount=900000,
                   productId=product, volume=100000)
    recover_proof(key, tokens, proof, f"/station-proof/{STATION}/{purchase['id']}.jpg")
    state = rpc("OWNER", "state")
    check(stock(state) == 3500000 and state["suppliers"] == [{"name": supplier, "due": 900000}],
          "100 L delivery or supplier balance mismatch")
    rpc("MANAGER", "entry", kind="SUPPLIER_PAYMENT", label=supplier, amount=100000)
    rpc("MANAGER", "entry", kind="SUPPLIER_PAYMENT", label=supplier, amount=800001,
        error="BUNK_SUPPLIER_OVERPAYMENT")
    check(rpc("OWNER", "state")["suppliers"][0]["due"] == 800000, "Supplier payment mismatch")
    token = rpc("DRIVER", "issue_qr")["token"]
    shift = rpc("ATTENDANT", "open_shift", nozzle="P1", opening=0, float=0)["id"]
    sale = {"nozzle": "P1", "productId": product}
    retry("sale", **sale, amount=50000, volume=4717, method="CASH")
    check(stock(rpc("MANAGER", "state")) == 3495283, "Cash sale should deduct 4.717 L once")
    rpc("ATTENDANT", "request", productId=product, amount=500000, token=token, vehicle="X",
        error="BUNK_VEHICLE_INVALID")

    def fill(limit, amount, volume):
        vehicle = "AP 16 AB 2486"
        request = rpc("ATTENDANT", "request", token=token, productId=product,
                      amount=limit, vehicle=vehicle)["id"]
        rpc("DRIVER", "decide", id=request, approve=True, error="BUNK_FORBIDDEN")
        rpc("CUSTOMER", "decide", id=request, approve=True)
        rpc("ATTENDANT", "start_fill", id=request)
        fields = dict(sale, method="CREDIT", requestId=request, vehicle=vehicle)
        if limit == 50000:
            rpc("ATTENDANT", "sale", **fields, amount=95400, volume=9000, error="BUNK_APPROVAL_REQUIRED")
        retry("sale", **fields, amount=amount, volume=volume)
        rpc("ATTENDANT", "start_fill", id=request, error="BUNK_REQUEST_UNAVAILABLE")
        rpc("ATTENDANT", "sale", **fields, amount=amount, volume=volume, error="BUNK_APPROVAL_REQUIRED")
        driver = rpc("DRIVER", "state")
        check(any(q["id"] == request and q["status"] == "COMPLETED" for q in driver["requests"])
              and not driver["customers"] and "daily" not in driver and "suppliers" not in driver
              and all(b["method"] == "CREDIT" for b in driver["bills"]), "Driver status or scope mismatch")

    def reconcile(due, collections, ml, sales):
        balance, = rpc("CUSTOMER", "state")["customers"]
        state = rpc("OWNER", "state")
        day = state["daily"][-1]
        check(balance["principal"] == due and balance["available"] == account["available"] - due
              and day["collections"] == collections and day["sales"] == sales
              and stock(state) == 3500000 - ml and day["volume"] == ml,
              "Outstanding, credit availability, stock, sales or collections mismatch")

    fill(50000, 42400, 4000)
    reconcile(42400, 0, 8717, 92400)
    # Give the empty test account sufficient principal to exercise a partial INR 1,000 payment.
    fill(106000, 106000, 10000)
    rpc("ATTENDANT", "lookup", token=token)
    retry("repay", customerId=customer, method="CASH", principal=100000, interest=0)
    reconcile(48400, 100000, 18717, 198400)
    rpc("ATTENDANT", "lookup", token=token)
    rpc("ATTENDANT", "repay", customerId=customer, method="CASH", principal=48401,
        error="RPP_PRINCIPAL_EXCEEDS_DUE")
    rpc("ATTENDANT", "repay", customerId=customer, method="UPI", principal=48401,
        reference="TEST1234", error="BUNK_OVERPAYMENT")
    reconcile(48400, 100000, 18717, 198400)
    # Rejection must preserve both the QR match and the reference for correction.
    retry("repay", customerId=customer, method="UPI", principal=48400, reference="TEST1234")
    reconcile(0, 148400, 18717, 198400)
    rpc("ATTENDANT", "close_shift", id=shift, closing=18717, cash=150000)
    rpc("MANAGER", "verify_shift", id=shift)
    print("Verified delivery, cash and credit fills, concurrent retries, overpayments and correction")

    shift = rpc("ATTENDANT", "open_shift", nozzle="P1", opening=18717, float=0)["id"]
    rpc("ATTENDANT", "sale", **sale, method="CASH", amount=106000, volume=10000)
    rpc("ATTENDANT", "close_shift", id=shift, closing=29717, cash=96000)
    rpc("MANAGER", "verify_shift", id=shift, error="BUNK_SHIFT_UNAVAILABLE_OR_OWNER_REQUIRED")
    rpc("OWNER", "verify_shift", id=shift)
    review = next(s for s in rpc("MANAGER", "state")["shifts"] if s["id"] == shift)
    check(review["status"] == "CLOSED" and review["closing"] - review["expectedMeter"] == 1000
          and review["cash"] - review["expectedCash"] == -10000, "Shift variance was lost")
    reconcile(0, 148400, 28717, 304400)
    print("Verified exact reconciliation, owner-only discrepancy review and five-role isolation")


def main():
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Only run in the disposable GitHub-hosted CI job")
    if sys.argv[1:] == ["--configure-local-phones"]:
        CONFIG.write_text(with_test_phones(CONFIG.read_text(encoding="utf-8")), encoding="utf-8")
        return
    code = validate_simulation(tomllib.loads(CONFIG.read_text(encoding="utf-8")))
    local = json.load(sys.stdin)
    if local["API_URL"].rstrip("/") not in {"http://127.0.0.1:54321", "http://localhost:54321"}:
        raise SystemExit("Expected the local Supabase gateway")
    key = local["ANON_KEY"]
    admin = local["SERVICE_ROLE_KEY"]
    password = test_password()
    # Only activate passwordless, synthetic accounts in the throwaway stack.
    psql(f"""
      create function public.ci_fixture_only() returns trigger language plpgsql as $$
      begin
        if new.phone is distinct from '{REGISTER_PHONE}' or nullif(new.email,'') is not null then
          raise exception 'Only the synthetic registration number is allowed';
        end if;
        return new;
      end; $$;
      create trigger ci_restrict_signup before insert on auth.users
        for each row execute function public.ci_fixture_only();
      create function public.ci_no_sms(event jsonb) returns jsonb language plpgsql as $$
      begin
        raise exception 'Delivery is forbidden in the simulation';
      end; $$;
      revoke execute on function public.ci_no_sms(jsonb) from public, anon, authenticated;
      grant execute on function public.ci_no_sms(jsonb) to supabase_auth_admin;
      update auth.users set encrypted_password=extensions.crypt('{password}',extensions.gen_salt('bf')),
        phone='1202555010' || right(id::text,1), phone_confirmed_at=now(),
        confirmation_token='', recovery_token='', email_change='', email_change_token_new='',
        email_change_token_current='', phone_change='', phone_change_token='', reauthentication_token=''
      where id::text ~ '^10000000-0000-0000-0000-00000000000[123456]$'
        and email like '%@example.test' and encrypted_password is null;
    """)
    tokens = {}
    for suffix, role in ROLES.items():
        auth = api("/auth/v1/token?grant_type=password", key, payload={
            "phone": f"+1202555010{suffix}", "password": password,
        })
        if auth["user"]["id"] != f"10000000-0000-0000-0000-00000000000{suffix}":
            raise RuntimeError(f"Wrong {role} identity")
        tokens[role] = auth["access_token"]
        state = api("/rest/v1/rpc/bunk", key, tokens[role],
                    {"action": "state", "payload": {"stationId": STATION}})
        if state["role"] != role or (role in {"ATTENDANT", "DRIVER"} and state["customers"]):
            raise RuntimeError(f"Incorrect {role} scope")
        print(f"Verified {role} sign-in and station state")
    # Exercise recovery for an existing synthetic customer only. The CLI
    # handles this number with its in-memory test code, without sending SMS.
    phone = "+" + TEST_PHONE
    # Inspect only the synthetic mapping and refuse to request a code unless
    # the running local Auth service has that same number and test code.
    mapping = subprocess.check_output(
        ["docker", "inspect", "--format",
         '{{range .Config.Env}}{{if eq (index (split . "=") 0) "GOTRUE_SMS_TEST_OTP"}}{{.}}{{end}}{{end}}',
         DATABASE.replace("_db_", "_auth_")],
        text=True,
    )
    register_code = tomllib.loads(CONFIG.read_text(encoding="utf-8"))["auth"]["sms"]["test_otp"][REGISTER_PHONE]
    if any(value not in mapping for value in (TEST_PHONE, code, REGISTER_PHONE, register_code)):
        raise RuntimeError("Missing local simulated phone mapping")
    api("/auth/v1/otp", key, payload={"phone": phone, "create_user": False})
    verified = api("/auth/v1/verify", key, payload={"type": "sms", "phone": phone, "token": code})
    api("/auth/v1/user", key, verified["access_token"], {"password": secrets.token_hex(24)},
        verb="PUT", expected=(422,), auth_error="weak_password")
    replacement = test_password()
    api("/auth/v1/user", key, verified["access_token"], {"password": replacement}, verb="PUT")
    api("/auth/v1/token?grant_type=password", key, payload={"phone": phone, "password": password},
        expected=(400, 401))
    recovered = api("/auth/v1/token?grant_type=password", key, payload={"phone": phone, "password": replacement})
    if recovered["user"]["id"] != "10000000-0000-0000-0000-000000000005":
        raise RuntimeError("Recovery changed the customer identity")
    tokens["CUSTOMER"] = recovered["access_token"]
    print("Verified simulated phone recovery, old password rejection and new login")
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
    verify_station_day(key, tokens, file)
    verify_register_storage(key, admin, tokens, image)


if __name__ == "__main__":
    main()
