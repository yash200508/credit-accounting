# Phone rehearsal for Bunkwise

Use invented data only. Keep business accounts, private customer records, real phone numbers and provider credentials off every test device. A phone-sized browser test or a compiled package leaves physical-device behavior unverified.

## Private tester setup

Use a private tester repository or the station's own runner. Follow the [Mobile Agent Testers Windows quick start](https://github.com/pierridotite/mobile-agent-testers#quick-start) in the private copy, including setup.ps1 and local sign-in. Never commit the credentials or paste them into a message. Provide only the tester repository path after setup. Review model usage costs and runner allowances before starting any paid work. Confirm the test reports and screenshots stay private.

| Setting | Value |
| --- | --- |
| Source repository | yash200508/credit-accounting |
| Revision | Reviewed commit on codex/station-access |
| App folder | apps/mobile |
| Framework | flutter |
| Android identifier | in.bunkoffice.bunk_mobile |
| Build arguments | `--dart-define=BUNKWISE_DEMO=true` |

The demo uses sample accounts. Exercise authenticated sessions separately using the isolated [test environment](two-sites.md). Keep separate sessions or sign out before changing identities. Do not trigger real messages. Test the paper entry form on web or PWA. The native apps expose historical statements.

## Five roles to exercise

| Role | Scenario | Expected outcome |
| --- | --- | --- |
| Owner | Review a sample register on the phone website, open a sample page, switch interest methods, change a paper total by ₹1 and reopen a saved draft. | The mismatch is visible and the draft survives. Practice cannot post. |
| Manager | Open a shift, record a discrepancy, review an account and check the menu. | The discrepancy needs owner review. No paper import or private original pages. |
| Attendant | Scan a driver code, try plate X, then a valid plate, and bill within a customer-approved limit. | Invalid plate fails. The saved approval can be used once. |
| Customer | On a linked synthetic account, view paper history, download a monthly ledger, approve a driver and check remaining credit. | Only this customer's data appears. Opening balances count once. |
| Driver | Present a QR code, check history, rotate the phone and return from the lock screen. | Only assigned data appears. Customer approval and management actions remain unavailable. |

## On real devices

1. Record the app revision, model, operating system, browser, language, text size, theme and result for each case. Test a small Android and an iPhone, with English, Telugu, both themes and large accessibility text.
2. Install the PWA from the isolated test site. Check the icon, relaunch, sign-out, private data clearance, network loss and recovery. Repeat a submission after an interrupted response and verify one bill, one stock change and one account movement.
3. Exercise camera permission denied and allowed, poor light, scanning from another screen, document selection, long register pages, CSV opening and sharing to a private destination. Check both principal and interest columns.
4. For native testing, install the sample Android build on a test device. An iPhone requires a signed native test build. Test notification permissions and delivery only after a test provider and recipients have been authorised.
5. Reconcile the balances and evidence. Record blocked, untested and failed checks separately. Keep business use and real imports on hold until the release checks in the [two-site guide](two-sites.md) have passed.
