# Separate test and station sites

Keep one **test** site for synthetic accounts and one **station** site for authorised business activity. Give each site its own HTTPS origin, Cloudflare Pages project, Supabase project, users and file storage. Keep real customer details off the test site. A second address for the same deployment would still write to the same database.

| Target | Test | Station |
| --- | --- | --- |
| Example address | test.example.org | station.example.org |
| Sign-in | Assigned test email | Station sign-in with the mobile flow available |
| Opening paper records | Practice | Owner review and one approved handover |
| Installed app name | Bunkwise Test | Bunkwise Station |
| Local deployable directory | `.local-state/sites/test/public` | `.local-state/sites/station/public` |

These example addresses are placeholders. The helper never creates a Cloudflare project, moves a domain, deploys a file, creates users or changes Supabase. The existing website stays unchanged until an operator publishes an approved release.

## Prepare a test build

Use Node 22 or later, Bun and the locked web dependencies. Run the commands from the repository root. Set the variables in a local process or a protected build job. The examples below contain placeholders and cannot connect. Supply only a client publishable key from the exact project named by its URL. Keep server keys, database connections, SMS credentials, backup keys and WhatsApp tokens entirely separate.

```powershell
Push-Location apps/web
bun install --frozen-lockfile
Pop-Location
$env:BUNK_TEST_ORIGIN = 'https://test.example.org'
$env:BUNK_TEST_SUPABASE_URL = 'https://<test-ref>.supabase.co'
$env:BUNK_TEST_SUPABASE_PUBLISHABLE_KEY = '<test-publishable-key>'
node --test scripts/ops/sites.test.mjs
node scripts/ops/sites.mjs test
node scripts/ops/sites.mjs test --build
```

Without a flag, the command only checks settings and prints the target, project reference, origin and output folder. The build uses a separate source copy with Bun under `.local-state/sites`. It excludes dotenv files, omits the training module, disables demo mode and limits the client connection policy to the chosen backend. Firebase push configuration remains off in these builds. OTP, WhatsApp, payment integrations and scheduled jobs require separate server-side provisioning. The email-only test screen is a user-interface control. Keep real delivery providers disabled on the test backend too.

Inspect `bunkwise-site.json` and `_headers` inside the output directory. The folder contains public browser assets. Upload only the selected target's `public` folder. Never upload the parent folder, which can include earlier builds or source files. The builder preserves the previous export in the new build's scratch folder and only replaces the current output after packaging checks pass.

## Publish and verify the test site

1. Use a dedicated Cloudflare Pages project for testing. If its free address is assigned during project creation, use that exact HTTPS origin in the settings before building. Cloudflare documents [static Next.js exports](https://developers.cloudflare.com/pages/framework-guides/nextjs/deploy-a-static-nextjs-site/) and [Direct Upload](https://developers.cloudflare.com/pages/get-started/direct-upload/).
2. Confirm that the test backend has the intended schema and synthetic logins. Configure its Auth site URL and redirect allowlist for the test origin. Do not add the station origin to that allowlist.
3. Upload only `.local-state/sites/test/public` to that test project. Keep the [Pages headers file](https://developers.cloudflare.com/pages/configuration/headers/) in the upload. There is no server runtime or secret required on Pages.
4. After publication run `node scripts/ops/sites.mjs test --verify` from the same checkout. This reads public files over HTTPS without signing in. It checks the published marker, site header, backend policy, service worker cache policy and index and worker digests against the local release.
5. Test the five synthetic roles, English and Telugu, both themes, paper preview and account separation on the intended phones. A successful file check does not verify those workflows.

## Station release remains on hold

Provision a separate station backend only when authorised. Never switch the URL on the same test project to business data. With both test settings and the following additional station settings available, inspect the plan first.

```powershell
$env:BUNK_STATION_ORIGIN = 'https://station.example.org'
$env:BUNK_STATION_SUPABASE_URL = 'https://<station-ref>.supabase.co'
$env:BUNK_STATION_SUPABASE_PUBLISHABLE_KEY = '<station-publishable-key>'
node scripts/ops/sites.mjs station
```

The helper rejects shared origins, project references and publishable keys. It also compares existing local release markers to protect against accidentally swapping a saved target. The production build remains blocked while any release check is missing. Record the evidence separately and set these process variables only after completing each requirement.

| Variable | Evidence and required value |
| --- | --- |
| BUNK_STATION_RECOVERY_VERIFIED | Record a successful restore of the intended database, identity and attachment backups. Set to the station project reference. |
| BUNK_STATION_SECURITY_REVIEWED | Record the independent review, remediation and sign-off. Set to the station project reference. |
| BUNK_STATION_RECONCILED | Independently reconcile the opening books, outstanding amounts, supplier balances, stock, cash and bank. Set to the station project reference. |
| BUNK_STATION_GO_LIVE_APPROVED | Obtain explicit owner approval for the final origin, database and release. Set to the exact HTTPS origin followed by `@` and the station project reference. |

These variables record operator attestations. They cannot prove the review, recovery or approval occurred. Keep them out of shared test jobs and unset them after the authorised release. When cleared, `node scripts/ops/sites.mjs station --build` produces only the local station export. Publish the station folder to the separate station project after approval. Use `node scripts/ops/sites.mjs station --verify` and verify role access, the [paper handover](paper-register/README.md), opening totals and first meter readings before recording business transactions. If the owner wants the existing branded hostname for the station, move the test site to its own origin first. Wait for separate authorisation before any hostname move or real import.

For a web rollback, republish the previous verified export for the **same target** and confirm its matching public marker. A web rollback leaves financial records untouched. Stop new postings and reconcile before any independent database recovery.
