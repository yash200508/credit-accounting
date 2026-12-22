# Gas Station Credit Accounting

**Bunkwise guides** · [Illustrated instructions by role](docs/user-guide/README.md) · [Download the illustrated PDF](docs/user-guide/Bunkwise-user-guide.pdf) · [Project status, verification and next steps](docs/PROJECT_STATUS.md)

Use fictional data on the [testing site](https://suryalakshmifuelspoint.dpdns.org/). Business use and real customer transfers remain on hold.

## Bunkwise web and mobile clients

[Try the offline demo](output/demo/Bunkwise.html) locally in a browser. It uses sample data and resets on reload.
See the [web setup and walkthrough](apps/web/README.md), [Flutter setup](apps/mobile/README.md),
[station API](docs/app-api.md), [notifications](docs/notifications.md) and [pilot operations](docs/operations-pilot.md).
For **customer credit books only**, use [Accounts → Import old customer accounts](docs/customer-credit-import.md).
Choose complete history, opening amounts or an opening balance with later entries. No desktop software is required.
The separate [station handover](docs/paper-register/README.md) also covers operational records.
Choose **Owner → profile menu → Paper books → Try a sample book → Review opening balances**.
The sample shows ₹8,000 of principal and ₹45 of interest. Posting is disabled in practice.
See [customer statements](docs/customer-statements.md), [separate test and station sites](docs/two-sites.md)
and [phone checks](docs/mobile-pilot.md). Hosted activation and real transfers remain pending.
The [pilot verification record](docs/pilot-verification.md) separates automated checks from outstanding field tests.

### Test the station

Open the [client builds](https://github.com/yash200508/credit-accounting/actions/workflows/bunkwise-clients.yml)
and select a successful run. Sign in to GitHub to download its artifacts within seven days.
The Android ZIP contains a debug APK for a test device. The web ZIP contains the static training PWA.
The unsigned iOS job checks compilation only. Use the PWA on an iPhone until a signed build is available.

1. Choose **Customer** in the demo and approve the waiting request.
2. Switch to **Attendant** on the same device, dispense the approved amount and confirm the bill.
3. Check the receipt and available balance as **Customer**, then check the restricted history as **Driver**.
4. Check stock, collections and shifts as **Manager** and **Owner**. Switch between Telugu and English.

The training apps use samples independently. Keep each workflow on one device and in one session.
Changes reset on reload or restart. Never enter real customer data or use a training receipt for a sale.

### Host the sample PWA

Build from `apps/web` with `bun install --frozen-lockfile` and `bun run build:demo`.
Upload only the contents of the generated `apps/web/out/` to a dedicated static HTTPS site.
The export includes a demo-only service worker and headers for Cloudflare Pages and Vercel.
A provider subdomain is sufficient. Check the manifest and offline reload on the final URL.
Keep the demo on a different origin from any live station. Do not link a live database to the sample.

## Desktop application

A Java 17 + JavaFX desktop application for managing gas-station/customer credit accounts in local offline mode. The current app uses a local SQLite database and keeps money values as integer paise for safer accounting calculations.

## Current repository state

- Application type: JavaFX desktop app packaged by Maven.
- Entry point: `com.gasstation.app.App`.
- Current database: local SQLite.
- Database path: `${user.home}/.credit-accounting/credit.db`.
- Main source tree: `src/main/java/com/gasstation/app`.
- Packaging scripts: `build-app-image.bat` and `build-installer.bat` for Windows app image/MSI packaging.
- A local Supabase backend under `supabase/` now includes forced RLS, atomic
  customer/account creation, idempotent fuel-credit posting, an append-only
  double-entry ledger, explicit principal/interest cash repayments, safe driver
  attribution, ledger-derived obligations, and exact daily simple-interest
  accrual with immutable source evidence, station-local catch-up scheduling,
  governed append-only reversals, typed correction replacements, independent
  owner approval, dependency blocking, and concurrency validation. Phase 2E
  adds a manual, fail-closed hosted-development deployment path, fake-data
  smoke harnesses, advisors, and logical backup/restore tooling. No client or
  production deployment is implemented.

## Local desktop setup

Prerequisites:

- Java 17+
- Maven 3.9+
- Windows packaging requires `jpackage` and the JavaFX runtime jars in `fx/`.

Common commands:

```bash
mvn test
mvn clean package
```

If Maven Central is blocked by the Codex/cloud environment proxy, dependency and plugin resolution can fail before compilation starts. In that case, retry in an environment with Maven Central access or a configured internal Maven mirror. See `docs/maven-build-troubleshooting.md` for safe mirror/cache guidance that does not commit secrets.

## Dependency-free smoke test

A small no-framework smoke test is available for core business logic and can run even before adding a full JUnit suite:

```bash
mkdir -p target/smoke-tests
javac -encoding UTF-8 -cp src/main/java -d target/smoke-tests src/test/java/com/gasstation/app/BusinessLogicSmokeTest.java
java -cp target/smoke-tests:src/main/java com.gasstation.app.BusinessLogicSmokeTest
```

This checks money parsing/formatting, interest calculation, KPI overdue/FIFO behavior, reminder placeholder rendering, transaction void-status behavior, DAO void-filter source checks, and import amount validation behavior.

## Packaging

Windows app image:

```bat
build-app-image.bat
```

Windows MSI installer:

```bat
build-installer.bat
```

The installer documentation must stay aligned with the database path used by `Db`.

## Known limitations

- The app is currently local/offline desktop only.
- There is no implemented role-based login yet.
- The JavaFX client is not yet connected to the local Supabase REST/PostgreSQL foundation.
- The one hosted Supabase development project remains gated by explicit user
  approval and recorded validation; there is no production database, Flutter
  client, Next.js dashboard, or production deployment.
- The Java and local database suites cover the Phase 0/1 baseline plus Phase
  2A credit posting, Phase 2B repayment/allocation, Phase 2C automated daily
  interest, and Phase 2D governed reversals/corrections.
  Overpayment/customer-credit balances, historical restatement, automated
  correction cascades, payment methods beyond cash, production migration, and
  production scheduler operation remain deferred.
- Maven builds depend on external Maven repository availability unless dependencies are cached or mirrored; see `docs/maven-build-troubleshooting.md`.

## AI Assistance Disclosure

A previous project review report was generated by Codex based on repository inspection. That review summarized the current project structure, implemented features, technical stack, known issues, and recommended next steps. No code changes, commits, pull requests, deployments, or production changes were made during that review. This upgrade work starts from the actual cloud repository state only, and earlier ChatGPT-suggested prompts were not applied unless confirmed by repository changes.

## Future migration plan: desktop SQLite to Supabase

The accepted target architecture is:

```text
Future Flutter Client          -> Supabase Auth/API -> PostgreSQL + RLS
Future Next.js Admin Dashboard -> Supabase Auth/API -> PostgreSQL + RLS
```

The JavaFX/SQLite application remains unchanged while the new backend is developed and reconciled incrementally. Start with:

- [`docs/current-state-audit.md`](docs/current-state-audit.md)
- [`docs/architecture.md`](docs/architecture.md)
- [`docs/development-roadmap.md`](docs/development-roadmap.md)
- [`docs/architecture-decisions/0001-supabase-flutter-nextjs.md`](docs/architecture-decisions/0001-supabase-flutter-nextjs.md)
- [`docs/architecture-decisions/0002-append-only-ledger.md`](docs/architecture-decisions/0002-append-only-ledger.md)
- [`docs/credit-posting-workflow.md`](docs/credit-posting-workflow.md)
- [`docs/architecture-decisions/0003-trusted-financial-posting-functions.md`](docs/architecture-decisions/0003-trusted-financial-posting-functions.md)
- [`docs/architecture-decisions/0004-ledger-and-idempotency-model.md`](docs/architecture-decisions/0004-ledger-and-idempotency-model.md)
- [`docs/repayment-allocation-workflow.md`](docs/repayment-allocation-workflow.md)
- [`docs/architecture-decisions/0005-repayment-allocation-model.md`](docs/architecture-decisions/0005-repayment-allocation-model.md)
- [`docs/phase-2b-validation-results.md`](docs/phase-2b-validation-results.md)
- [`docs/daily-interest-accrual-workflow.md`](docs/daily-interest-accrual-workflow.md)
- [`docs/phase-2c-validation-results.md`](docs/phase-2c-validation-results.md)
- [`docs/architecture-decisions/0006-daily-simple-interest-and-grace-policy.md`](docs/architecture-decisions/0006-daily-simple-interest-and-grace-policy.md)
- [`docs/architecture-decisions/0007-interest-rounding-and-fractional-carry.md`](docs/architecture-decisions/0007-interest-rounding-and-fractional-carry.md)
- [`docs/architecture-decisions/0008-station-local-accrual-scheduling.md`](docs/architecture-decisions/0008-station-local-accrual-scheduling.md)
- [`docs/reversal-and-correction-workflow.md`](docs/reversal-and-correction-workflow.md)
- [`docs/phase-2d-validation-results.md`](docs/phase-2d-validation-results.md)
- [`docs/architecture-decisions/0009-append-only-financial-reversals.md`](docs/architecture-decisions/0009-append-only-financial-reversals.md)
- [`docs/architecture-decisions/0010-maker-checker-correction-approval.md`](docs/architecture-decisions/0010-maker-checker-correction-approval.md)
- [`docs/architecture-decisions/0011-dependency-aware-correction-blocking.md`](docs/architecture-decisions/0011-dependency-aware-correction-blocking.md)

Phases 2C and 2D were completed locally. Phase 2E is the development-only
hosted reproduction and operations gate; it never migrates real customer data
or authorizes production scheduling.

Phase 2E entry points:

- [`docs/hosted-development-environment.md`](docs/hosted-development-environment.md)
- [`docs/development-deployment-runbook.md`](docs/development-deployment-runbook.md)
- [`docs/development-backup-restore-runbook.md`](docs/development-backup-restore-runbook.md)
- [`docs/development-operations-runbook.md`](docs/development-operations-runbook.md)
- [`docs/phase-2e-validation-results.md`](docs/phase-2e-validation-results.md)
