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

## Configured development station

For a prepared development environment, apply the reviewed database setup, add station memberships and configure Auth. See [the station API](../../docs/app-api.md), [notification setup](../../docs/notifications.md) and [backup drills](../../docs/operations-pilot.md). The existing Phase 2E deployment workflow predates the station migrations. Leave it separate until promotion and rollback have been rehearsed.

Copy `.env.example` to the ignored `.env.local`. Set `NEXT_PUBLIC_DEMO_MODE=0`, `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` with an HTTPS project URL and its public `sb_publishable_` key. Both client platforms need the same backend to exchange approvals. Never include privileged database, service, messaging or private keys in client configuration. Only opt into sending after testing provider configuration and receiving approval for usage.

The sign-in page supports phone and password. First access and password recovery use phone verification. The repository leaves real phone sign-ups and outbound messages disabled. An administrator must link a verified number before it can access a station. A verified phone does not grant a role on its own.

The optional public Firebase client configuration uses `NEXT_PUBLIC_FIREBASE_CONFIG` as JSON and `NEXT_PUBLIC_FIREBASE_VAPID_KEY`. The service worker registers on the configured build. The app does not queue offline financial changes. When a payment response is uncertain, refresh and check the ledger first. An identical retry in the same session reuses its key. Do not reload the app or change the details and assume an earlier attempt failed.

## Release checklist

Run `bun run build` with demo mode set to 0. The static output is `apps/web/out` and includes the manifest, icons, Cloudflare headers and push worker. Check the build settings before every release. A build without backend configuration displays a signed-out configuration message. The manual GitHub Actions client job runs tests and a debug Android build without deploying. It has not been run on GitHub.

Validate live Auth, Storage, camera, notifications and both device platforms in a prepared development environment. Confirm customer history, interest, shift and inventory reconciliation against the full ledger. The UI loads recent records first. Statement exports reflect the displayed transactions and filters, not a full historical ledger migration. Load older records when needed. Rehearse encrypted restoration and capacity with representative data. Require independent security review and explicit go-live approval before production.
