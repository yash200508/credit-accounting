"""Run the connected browser check after verify_local_station.py in disposable CI."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tomllib

from verify_local_station import CONFIG, ROLES, REGISTER_PHONE, TEST_PHONE, psql, test_password, validate_simulation


GATEWAY = "http://127.0.0.1:54321"
WEB = Path("apps/web")


def public_config(status):
    if status["API_URL"].rstrip("/") not in {GATEWAY, "http://localhost:54321"}:
        raise SystemExit("Expected the local Supabase gateway")
    key = status.get("PUBLISHABLE_KEY", "")
    if not key.startswith("sb_publishable_"):
        raise SystemExit("Local publishable key required for the connected client")
    return {
        "NEXT_PUBLIC_DEMO_MODE": "0",
        "NEXT_PUBLIC_TEST_EMAIL_ONLY": "0",
        "NEXT_PUBLIC_SUPABASE_URL": GATEWAY,
        "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY": key,
        "NEXT_PUBLIC_FIREBASE_CONFIG": "",
        "NEXT_PUBLIC_FIREBASE_VAPID_KEY": "",
    }


def main():
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("Only run in the disposable GitHub-hosted CI job")
    config = tomllib.loads(CONFIG.read_text(encoding="utf-8"))
    otp = validate_simulation(config)
    register_otp = config["auth"]["sms"]["test_otp"][REGISTER_PHONE]
    # Only public settings go into the static build. Never pass CLI status to a client.
    settings = public_config(json.load(sys.stdin))
    subprocess.run(["bun", "run", "build"], cwd=WEB, check=True, env={**os.environ, **settings})

    # Rotate just the five synthetic accounts and activate the unlinked seventh
    # fixture. These passwords are created after the build and never written to disk.
    passwords = {i: test_password() for i in (*ROLES, 7)}
    replacement = test_password()
    for password in (*passwords.values(), otp, register_otp, replacement):
        print(f"::add-mask::{password}", flush=True)
    values = ",".join(f"('{i}','{password}')" for i, password in passwords.items())
    psql(f"""
      do $fixtures$
      declare changed integer;
      begin
        if to_regprocedure('public.ci_no_sms(jsonb)') is null then
          raise exception 'Missing disposable station fixture';
        end if;
        update auth.users u set
          encrypted_password=extensions.crypt(f.password,extensions.gen_salt('bf')),
          phone='1202555010'||f.suffix, phone_confirmed_at=now(),
          confirmation_token='', recovery_token='', email_change='', email_change_token_new='',
          email_change_token_current='', phone_change='', phone_change_token='', reauthentication_token=''
        from (values {values}) f(suffix,password)
        where u.id::text='10000000-0000-0000-0000-00000000000'||f.suffix
          and u.email like '%@example.test'
          and (u.phone='1202555010'||f.suffix
               or (f.suffix='7' and nullif(u.phone,'') is null and u.encrypted_password is null));
        get diagnostics changed = row_count;
        if changed <> 6 then raise exception 'Incorrect synthetic user set'; end if;
      end;
      $fixtures$;
    """)
    subprocess.run(
        ["bun", "run", "playwright", "test", "--config=playwright.connected.config.ts"],
        cwd=WEB, check=True, env={
            **os.environ,
            "BUNK_FIXTURE_PASSWORDS": json.dumps(passwords),
            "BUNK_FIXTURE_PHONE": "+" + TEST_PHONE,
            "BUNK_FIXTURE_OTP": otp,
            "BUNK_REGISTER_OTP": register_otp,
            "BUNK_REGISTER_PHONE": "+" + REGISTER_PHONE,
            "BUNK_FIXTURE_REPLACEMENT": replacement,
        },
    )


if __name__ == "__main__":
    main()
