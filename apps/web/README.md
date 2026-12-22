# Bunkwise web app

## Try it without an account

Open [the standalone demo](../../output/demo/Bunkwise.html) in a current browser. The single HTML file contains the app, fonts, illustrations and synthetic data. Network requests are blocked in this copy. Use sample information only. Reload to reset the practice station. Theme and language preferences stay on this device.

Use the role selector under the name at the top right. On smaller screens, open the menu first. The web demo shares data across roles in one tab. Flutter has a separate demonstration station. Switching roles is unavailable in the connected web build.

1. As Owner, open a nozzle, review bills, and compare sales against repayments. The profile menu includes the staff directory, suppliers, shifts and alert preferences.
2. As Customer, open the waiting vehicle and approve up to ₹5,000 within five minutes. If it expired, switch to Attendant, open Scan QR, use the sample driver, enter a vehicle and request approval. Return to Customer.
3. As Attendant, open the approved request, start dispensing and enter 50 litres at ₹96. Confirm the ₹4,800 bill. The unused ₹200 is released.
4. Return to Customer to see the new bill and available credit. The Driver can see the corresponding bill and present a QR without seeing the balance.
5. Reload before practising shift close on the unchanged sample. As Attendant, submit a closing meter of 25,225 L and ₹18,300 cash. The manager can review the ₹200 difference. Only the owner can accept the difference and close the shift.
6. For a photo, open Expenses & suppliers, locate the activity row and choose Photo. In the demo use a sample photo. The production path requires the private Storage setup.

## Local builds and tests

Use Node 24, Bun 1.4.4 and Chrome. Run these from `apps/web`. The browser tests run against the demo static export on loopback with synthetic data.

```sh
bun install --frozen-lockfile
bun run typecheck
bun run test
bun run build:demo
bun run e2e
bun run standalone
```

Use `bun run preview` to serve the last static export on [localhost](http://127.0.0.1:3180). Use `bun run demo` for hot reload. The single-file sample is for local training. It is separate from the Next.js export and cannot be used as a station deployment.

### Install the training PWA

Serve the contents of `out/` from `bun run build:demo` at the root of a dedicated HTTPS test origin. Open the site while online, then use the browser's Install app or Add to Home Screen option. Keep the exported files unchanged, including the HTML. Script injection, automatic HTML rewrites or sign-in redirects can prevent the offline worker from verifying the bundle. Serve `/sw.js` with revalidation enabled.

Only the demo build caches its static training bundle. After the service worker finishes installing, the sample opens offline and resets its training data on reload. The browser tests verify the manifest and icons, exercise offline reopening, and scan a rendered driver QR through a simulated video stream. Check physical cameras and installation on target devices separately.

## Configured development station

For a prepared development environment, apply the reviewed database setup, add station memberships and configure Auth. See [the station API](../../docs/app-api.md), [notification setup](../../docs/notifications.md) and [backup drills](../../docs/operations-pilot.md). The existing Phase 2E deployment workflow predates the station migrations. Leave it separate until promotion and rollback have been rehearsed.

Copy `.env.example` to the ignored `.env.local`. Set `NEXT_PUBLIC_DEMO_MODE=0`, `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` with an HTTPS project URL and its public `sb_publishable_` key. Both client platforms need the same backend to exchange approvals. Never include privileged database, service, messaging or private keys in client configuration. Only opt into sending after testing provider configuration and receiving approval for usage.

The connected sign-in page supports phone or email with a password. Phone numbers with ten digits use +91. Use + and the country code for international numbers. For a closed, pre-provisioned email test station, set `NEXT_PUBLIC_TEST_EMAIL_ONLY=1` when building. This hides the phone flow and labels the screen for sample data. Provider restrictions still belong in Supabase Auth.

First phone access and password recovery are separate. Only first access requests account creation. Phone verification uses a temporary in-memory session until the password is saved. The repository leaves real phone sign-ups and outbound messages disabled. In an environment with verified phones, ask the owner to open **Team & access → Link verified phone**. Managers can link existing customer and driver records. Only owners can assign employees. An unlinked login shows **Check access** and **Sign out**. A user cannot choose a role in the connected build.

Owners can open **Team & access → Station access**, find the person by name, role or last four verified phone digits, and pause or restore their access. Finish open shifts and fills first. Pausing cancels outstanding requests, invalidates the affected QR credentials and clears notification preferences. A restored user may need to issue a new QR and opt back in. The database checks membership on every command. The web app also checks the visible session on resume and at 30-second intervals.

The Supabase CI workflow runs `scripts/verify_connected_web.py` with a local-only Supabase CLI status object after the disposable station HTTP tests. It builds a connected export, creates isolated browser sessions and checks the shared station records. No hosted settings, delivery provider or real identities are needed.

The optional public Firebase client configuration uses `NEXT_PUBLIC_FIREBASE_CONFIG` as JSON and `NEXT_PUBLIC_FIREBASE_VAPID_KEY`. The service worker registers on the configured build. The app does not queue offline financial changes. When a payment response is uncertain, refresh and check the ledger first. An identical retry in the same session reuses its key. Do not reload the app or change the details and assume an earlier attempt failed.

## Release checklist

Run `bun run build` with demo mode set to 0. The static output is `apps/web/out` and includes the manifest, icons, Cloudflare headers and push worker. Check the build settings before every release. A build without backend configuration displays a signed-out configuration message.

GitHub Actions verifies client changes on pull requests, on pushes to main and on manual runs. Successful jobs save the sample-only PWA and Android debug APK for seven days and compile the unsigned iPhone demo. These jobs do not publish to a store or connect to hosted customer data. Use a separate origin for each of the demo and live apps.

Validate live Auth, Storage, camera, notifications and both device platforms in a prepared development environment. Confirm customer history, interest, shift and inventory reconciliation against the full ledger. The UI loads recent records first. Statement exports reflect the displayed transactions and filters, not a full historical ledger migration. Load older records when needed. Rehearse encrypted restoration and capacity with representative data. Require independent security review and explicit go-live approval before production.
