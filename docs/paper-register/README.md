# Moving from paper books to Bunkwise

A station can start from paper alone. The owner can enter the register directly in the web app, or prepare a private JSON file with the optional CSV templates below. For the first rehearsal use invented names, numbers, amounts and pages in the test environment. Keep actual registers, exports and photographs off Git and out of public chat.

## Practice first

Open the [offline demo](../../output/demo/Bunkwise.html) in a browser. Select **Owner → profile menu → Paper books → Try a sample book → Review opening balances**. The result should match ₹8,000 in principal and ₹45 in interest. Change the paper interest to ₹44 to see a mismatch. Practice cannot post balances.

To transcribe entries, choose **New blank draft**, then **Photo or PDF**. View a JPEG or PNG alongside the form, or open a PDF in a separate tab. Use one page at a time, up to 10 MB. Enter the information manually. The viewer does not recognize handwriting. **Save draft** downloads a plain file without the images. Store that file on a private, encrypted device. Use **Open draft or register JSON** to continue later. Keep each original page identifiable by its book, page and line number.

After an approved business handover, the owner can optionally store a private copy of an original page if the station's private file storage has been configured. This is a separate, explicit upload. The station should keep its own backup of the originals.

## 1. Pick the handover date

Choose the first day the station will use Bunkwise. Close the paper day book through the previous evening. Keep the books, number the pages, and mark the last receipt included. Preserve an independent backup of the records. Have a second person compare every customer balance, unpaid supplier amount, bank balance, counted cash, opening tank volume and meter reading against the originals.

Use a separate empty business station for the eventual import. The existing test station already has activity and cannot accept a second opening. Production access and real customer imports require separate approval.

## 2. Enter the paper records

These files contain examples only. Copy the headers to private files on an encrypted drive and replace the sample rows. Preserve the exact column names and order. Use UTF-8 CSV, YYYY-MM-DD dates, and decimal numbers without thousands separators. Type account numbers and phone columns as text in a spreadsheet. Use a unique book, page and line reference for each entry.

| File | Information |
| --- | --- |
| [customers.csv](customers.csv) | One customer per positive account number. Include the approved limit, payment period, grace days, starting annual percentage, and the independently checked closing principal and interest. |
| [entries.csv](entries.csv) | Every historical customer movement in date order per account. Preserve written order on the same day. Keep settled accounts and their history. |
| [pumps.csv](pumps.csv) | Optional nozzle, fuel, stock, meter and capacity in litres, retail rate per litre, and total opening stock value at cost. Avoid counting a shared tank twice. |
| [suppliers.csv](suppliers.csv) | Optional single positive closing payable per supplier, with the paper reference. |
| [archive.csv](archive.csv) | Optional earlier station activity, including sales, deliveries, expenses, supplier payments and other notes. Historical activity is archived separately from the new day’s totals. |

If an account has no mobile number, leave the mobile cell empty. This preserves the balance without creating login access. Later the owner can link an independently verified customer number once. Never enter a substitute number. A known number on paper does not itself create a login.

### Reading each line

| Kind | Amount and effect |
| --- | --- |
| CREDIT | Fuel given on credit increases principal. |
| PAYMENT | Principal repayment consumes the oldest unpaid debit first. |
| INTEREST | Interest written into the ledger increases interest due in recorded mode. |
| INTEREST_PAYMENT | Payment reduces interest only. For a split receipt use one PAYMENT and one INTEREST_PAYMENT line. |
| RATE | Leave amount_rs blank and enter the new annual percentage in annual_percent. |

Use **recorded** for actual interest charges and collections entered in the books. Use **calculate** only when all original dates, rates, grace periods and repayments are known, and the agreed rules match the calculation. It applies simple interest to unpaid principal, uses a fixed 365-day year, starts on the debit date plus grace days, and rounds cumulative amounts to the nearest paise with halves rounded up. Daily calculations use the closing balance. A RATE change applies from that date. Do not enter INTEREST charges in calculate mode. Correct discrepancies against paper before continuing.

If a page only shows a balance brought forward, recover the original unpaid debit dates before relying on overdue blocking or computed interest. Never invent dates. An omitted repayment, a duplicate page or a missing earlier volume can change the result. Make separate notes of any unavailable history and resolve it before the business handover.

## 3. Optional offline check and conversion

Run from the project root with Python 3.11 or newer. The supplied test records close on 5 January 2026. These commands use that date only for the example, with 6 January as the first new business day.

```powershell
python scripts/ops/paper_register.py --customers docs/paper-register/customers.csv --entries docs/paper-register/entries.csv --cutover 2026-01-06 --book-ref "Ledger A"
```

Expected output includes 3 customers, 10 entries, one pending mobile, 96,500 paise of principal (₹965) and 1,036 paise of interest (₹10.36). By default the tool checks the files in memory and prints totals. It never connects to a database.

For an optional import file, choose a new private filename outside the repository. Here is a complete synthetic example for Windows.

```powershell
python scripts/ops/paper_register.py --customers docs/paper-register/customers.csv --entries docs/paper-register/entries.csv --pumps docs/paper-register/pumps.csv --suppliers docs/paper-register/suppliers.csv --archive docs/paper-register/archive.csv --cash-rs 1200.50 --bank-rs 0 --cutover 2026-01-06 --book-ref "Ledger A" --output "$HOME\paper-example.json"
```

The generated file contains personal and financial details in plain text. Keep it private. The converter refuses to overwrite an existing file. When preparing an approved handover, substitute your own protected files, book reference, actual opening date and independently checked cash and bank amounts. The website accepts a customer-only file. Complete any omitted station fields before review, since absent amounts start at zero. A historical example can be previewed offline. The station database only accepts a handover dated today in its local time zone.

## 4. Review and reconcile

Load the file in the owner's paper-register screen. Compare the per-account checks with paper and independently total the station balances. Resolve every mismatch. If the register is too large for the preview, keep the source files and arrange a supervised import. Do not split one station into repeated openings.

After approval, review the exact book, confirm the station name and submit once. An exact retry returns the same result. A changed book cannot replace the posted history. Verify the first shift's meter against the submitted reading and print or save the opening reports. If anything differs, stop new postings and have the owner reconcile before continuing.

The customer ledger starts with separate principal and interest receivables. A carry-forward is never a new sale, cash collection or new interest income. Outstanding principal retains the original unpaid dates and same-day order. The old register closes at the reviewed whole-paise total. Fractional paise start accumulating anew with the first day of the new books. The scheduler starts at handover and does not re-charge earlier days. The archived history remains separate from new operations.
