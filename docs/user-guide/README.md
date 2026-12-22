# Bunkwise user guide

**23 December 2026 · Test edition · Five roles · 109 annotated screens**

[Open the full PDF](Bunkwise-user-guide.pdf) · [Testing site](https://suryalakshmifuelspoint.dpdns.org/) · [Project status and remaining checks](../PROJECT_STATUS.md)

Use the numbered pictures to follow a task. The shared test station saves changes. Use invented records only.

## Pick your role

### Owner

Review sales, credit exposure and shortages. Only an owner can post old books or accept a shift difference.

[Read the station dashboard](02-station.md#ops-01) → [Set the manager credit ceiling](03-shifts.md#ops-15) → [Review a synced customer](07-books.md#books-06) → [Investigate a cash or meter difference](03-shifts.md#ops-22) → [Close the station day](10-closing.md#ops-24)

### Manager

Receive fuel, manage the team, prepare customer drafts and verify matching shifts within your access.

[Record a fuel delivery](02-station.md#ops-06) → [Check staffing and attendance](03-shifts.md#ops-17) → [Create a credit account](05-credit.md#accounts-02) → [Save a draft for owner review](07-books.md#books-05) → [Verify a matched shift](03-shifts.md#ops-21)

### Attendant

Check in, open your nozzle, bill the measured fuel and hand over the actual meter and cash totals.

[Check in and find your shift](03-shifts.md#ops-18) → [Start at the pump](04-sales.md#sale-01) → [Identify a credit customer or driver](04-sales.md#sale-07) → [Find a payer by QR code](06-payments.md#accounts-11) → [Submit actual meter and cash counts](03-shifts.md#ops-20)

### Customer

You decide who may collect fuel and approve each purchase. Check billing and report mistakes.

[Check your account before buying](08-customers.md#customer-01) → [Approve or decline a fuel request](08-customers.md#customer-02) → [Add a driver and set spending caps](05-credit.md#accounts-09) → [Authorize a future fill](08-customers.md#customer-08) → [Download your own statement](08-customers.md#customer-05)

### Driver

Present your QR, wait for the customer’s approval and check your own fills. Only the customer can authorize credit.

[Start a driver visit](09-drivers.md#driver-01) → [Track the customer’s decision](09-drivers.md#driver-02) → [Show or revoke your QR](09-drivers.md#driver-03) → [Find your fuel receipts](09-drivers.md#driver-04)

## All chapters

| Chapter | What you can do | PDF page |
| --- | --- | ---: |
| [01 · Start here](01-sign-in.md) | Sign in, choose a language, manage alerts and sign out. | 5 |
| [02 · Station operations](02-station.md) | Check the dashboard, update fuel stock and record supplier payments and expenses. | 15 |
| [03 · People and shifts](03-shifts.md) | Manage access, record attendance, start a shift and investigate differences. | 27 |
| [04 · Sales at the pump](04-sales.md) | Bill cash and digital sales, request credit and use a customer’s advance approval. | 37 |
| [05 · Credit accounts](05-credit.md) | Create an account, understand credit terms and manage drivers and limits. | 51 |
| [06 · Repayments and statements](06-payments.md) | Collect by QR or name, split a payment, print a receipt and check the ledger. | 61 |
| [07 · Paper books and Google Forms](07-books.md) | Bring over an old credit book and check the owner-approved opening figures. | 70 |
| [08 · Customer guide](08-customers.md) | Review bills, approve or decline requests and authorize a future fill. | 90 |
| [09 · Driver guide](09-drivers.md) | Identify yourself at the pump, follow a request and find receipts. | 100 |
| [10 · Daily reports and closing](10-closing.md) | Reconcile sales and collections, review disputes and close the business day. | 104 |
| [11 · Android and iPhone preview](11-mobile.md) | Explore the Flutter training app on phone-sized screens for all five roles. | 106 |

## Open on your phone

### Open the test station

Visit [the Bunkwise test site](https://suryalakshmifuelspoint.dpdns.org/) in your browser. Use the assigned email and password. Keep all test customers and amounts fictional. The shared test station saves submissions.

### Android

Open the site in Chrome. Select **More → Install and create shortcut → Install** when offered. The wording may vary. See [Chrome help](https://support.google.com/chrome/answer/9658361?co=GENIE.Platform%3DAndroid&hl=en).

### iPhone

Open the site in Safari. Use **Share → Add to Home Screen**, turn on **Open as Web App** if offered and tap **Add**. See [Apple’s instructions](https://support.apple.com/guide/iphone/open-as-web-app-iphea86e5236/ios).

### Practise without saving

The separate browser demo has a role picker. Changes reset on reload. The local Flutter demo resets on restart. Shared station accounts have fixed roles and save changes.

### Read the pictures

Follow the orange numbers in order. Tap an image in the online guide to enlarge it. English instructions use the exact controls where possible. Some examples show Telugu and dark mode.

### Keep test data separate

Demo names, QR codes and fuel codes are examples. Never reuse them. Practice screens use different sample visits and dates. Phone login and delivery settings are previews where services are disabled.

## If something goes wrong

### No approval or time expired

Stop the fill. Reopen Requests and check the exact vehicle, fuel and status. A name or phone lookup alone never authorizes fuel. For a phone-free visit use the matching advance approval.

### A bill or payment may have saved

Reconnect, refresh and compare the receipt number, amount, time and payment reference in Sales or Collections. Check the account before trying again. A payment entry records money already received.

### The account looks wrong

Read Statement → Full ledger. For an imported account open Paper register for earlier payments. Account history can be empty immediately after transfer because no new bill or repayment exists yet.

### A form is missing

Check the identity, last delivery and pending response count. A full or partial book needs dated lines. Resolve a missing or duplicate row before approving. Keep setup codes private.

### A shift does not balance

Recount cash, match receipts and recheck the meter. Hand any difference to the owner for investigation. Leave the day open until the station has resolved the outstanding work.

### Ask for help

Choose Settings & alerts → Report an issue. Include the station, role, date and receipt reference. Leave out passwords, QR codes, verification codes and other customers’ details.

[Private sheet setup](../google-forms-inbox.md) · [Credit book templates and fields](../customer-credit-import.md) · [Customer statement details](../customer-statements.md)
