# Bunkwise for Android and iPhone

The Flutter client shares the station RPC with the web app. It supports English and Telugu, a system theme and manual light or dark themes. Language and theme preferences stay on the device.

## Try the local demo

From `apps/mobile` run the following with a current Flutter SDK, a development device or emulator and the appropriate platform tools. This project was tested with Flutter 3.50.3 and Dart 3.14.3.

```sh
flutter pub get
flutter test
flutter run
```

When both Supabase parameters are absent, the default is an isolated, in-memory demo. The role selector is only available without Supabase settings. Sample changes are lost on restart. No OTP, push or WhatsApp service is contacted. Use sample values only.

1. Select Customer. Approve the pending ₹5,000 purchase within five minutes.
2. Open the top-right menu, choose Switch role and select Attendant. Under Fills, start the fill and complete the bill. Choose Litres and enter 50 L at ₹96/L.
3. Check the ₹4,800 receipt and ₹200 unused authorization. Switch back to Customer to view credit history. Driver history excludes account balances.
4. In Manager, open Shifts to review an example cash discrepancy. Only Owner can clear it.
5. Use the theme menu and translation icon to test both appearance settings and languages.

## Check the QR scanner on a phone

1. As Driver or Customer, select **Show my QR** and confirm. Save a screenshot of the demo code and display it on a second screen.
2. In the same running app, switch to Attendant. Select **Scan QR for credit sale** and **Scan demo QR**. Allow camera access and point at the saved code. Confirm the account and vehicle before requesting a fill. **Use sample driver** works without camera access.
3. Switch back to the issuing role, choose **Revoke QR** and confirm. Scan the old code again as Attendant. The app should reject it. Issue a new code to continue.

Codes work only within this demo session. Restarting the app clears them. Never use live customer codes in this test.

The demo uses separate illustrative station totals and a few recent bills. It is a training aid. It does not model every server constraint, authorization, interest calculation or identity operation.

## Practice a customer-approved fill

Use a fresh demo session. Only a customer can approve a credit purchase.

1. As **Customer**, select **Approve a future fill**. Choose Arjun Rao, nozzle D2, `AP 16 AB 3333`, ₹500 and 60 minutes. Confirm and privately save the one-time code. The approved maximum is reserved immediately.
2. As **Attendant**, choose **Scan QR for credit sale** and **Use sample driver**. Select the approved D2 fill. For a phone-free test, use **Use a one-time code** instead, with the sample customer's number `+12025550123` and the saved code. The station must be online in a connected build.
3. Type the exact plate and confirm. Bill 5 L at ₹96/L. The resulting ₹480 bill releases ₹20 of unused credit. Reusing the code or approval must fail.
4. For a second trial, let an unused approval expire or cancel it in **Fills**. Replacing a driver QR leaves advance approvals intact. Disabling the driver cancels their unused approvals.

In **Accounts**, customers manage their own drivers. Managers and owners manage station customers' drivers. **Edit driver limits** takes a per-fill and daily cap. Leave a cap blank for no driver-specific limit or enter zero to block. Customer credit limits still apply.

Owners can edit terms, set available credit by changing the limit, or adjust principal with a reason. An adjustment appears in the account history and does not change collections. Use **Collect** when receiving a payment.

## Connect to a prepared development station

Supply a local file outside version control. The following values are client configuration only. Never put a service key, WhatsApp credential or Firebase private key in a client build.

```json
{
  "SUPABASE_URL": "https://PROJECT.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "sb_publishable_REPLACE",
  "BUNKWISE_DEMO": "false",
  "BUNKWISE_WEB_URL": "https://YOUR-DEVELOPMENT-SITE"
}
```

```sh
flutter run --dart-define-from-file=/path/to/local-settings.json
```

Apply the reviewed station schema, including the `station_access` migration, and provision an owner in the development environment first. See [the RPC guide](../../docs/app-api.md). Invalid or incomplete client settings fail closed. Password login uses the platform credential store for sessions.

### Sign in and assign roles

1. Sign in with an existing phone number or email and password. A 10-digit phone number defaults to India. Use the international prefix for other countries. Only offline training builds offer a role picker. The server chooses the role associated with the signed-in user and station.
2. **First sign-in** verifies a phone and can create an Auth user. **Forgot password?** requests a code for an existing phone only. Both require a configured delivery hook. Use the non-delivering fixture during development. Set a password before using the station. The intermediate OTP session stays in memory. Email-only accounts require administrator assistance with recovery.
3. **Station access needed** means the signed-in user has no current permission for that station. An owner or manager can use **Accounts → Link user** to match a verified number to an existing customer or driver. Only the owner can link a manager or attendant. Check the station, role and phone number before confirming. The user can then tap **Retry**.
4. The owner can open **Menu → Station access** to find a member by name, role or last four phone digits and pause or restore access. Finish open shifts and active fills before pausing. Relevant pending requests, unused approvals and QR codes are cancelled. Restoring access preserves the role and history. The user must issue a new QR and re-enable notifications if needed. A customer’s driver permission remains a separate control.
5. When assigned to multiple stations, use **Menu → Switch station**. Sign out before handing the device to another person.

The app hides connected station screens in the background and checks membership on resume. While visible it rechecks permissions every 30 seconds, including during forms and receipt viewing. A denied check clears the snapshot and closes station screens. The database still checks each command independently.

The app refreshes when resumed and supports pull to refresh. Active approval screens refresh periodically in the foreground. Receipts are generated on demand and may be saved or shared through the operating system. Payment records confirm settlement already received. No transfer is initiated. Confirm activity after any uncertain network result before issuing another charge. A matching retry reuses the command key during that session. Account and activity screens cover the server snapshot, up to 300 recent rows per activity collection. Use the server ledger for reconciliation.

## Optional receipt storage and push

For receipt photos, configure the private `station-proof` bucket and [storage policies](../../supabase/storage/station-proof.sql). On a saved purchase or expense in History, an owner or manager can choose **Receipt photo**, preview a locally compressed JPEG, and save it once. Copies in the demo stay in memory. The gallery picker and authenticated storage require a device and configured development project for integration testing.

Set public client values `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_MESSAGING_SENDER_ID` and `FIREBASE_PROJECT_ID` for the matching platform registration. Android uses `in.bunkoffice.bunk_mobile` and iOS uses `in.bunkoffice.bunkMobile`. The recipient can enable this device in Notifications after signing in. The current backend stores one push target per station and recipient, so enrollment replaces any previous target. The backend uses FCM registration tokens. Keep Firebase installation-ID registration off until the sender and token schema are migrated.

Android testing needs the Android SDK and a device with Google Play services for FCM. On macOS, configure Xcode signing, Push Notifications capability, APNs credentials and matching Firebase registration for iOS. Check token registration, QR camera permissions, credential storage and push delivery on real devices before pilot use. Store signing and distribution are separate release steps. No publishing or external messaging is needed for the local tests.

## Verification

```sh
dart format --set-exit-if-changed lib test
dart analyze
flutter test
flutter test test/connected_test.dart
flutter test --dart-define=BUNKWISE_CAPTURE=true test/station_test.dart
```

The connected tests use the Supabase Dart client with a simulated HTTP transport. They cover the five roles, role changes, station switching, blocked access, owner controls, manager linking, phone setup and recovery. They do not exercise a deployed database, device storage or real delivery. The optional last command captures demo widget screens under `build/review/`. These images are generated locally, without a live database.
