# Import old customer accounts

An owner or manager can open **Accounts → Import old customer accounts** on the website, including a phone browser. Transfer one customer's credit book or several together. Bring over the outstanding principal and interest once. The historical rows explain those amounts and stay separate from current sales, collections, pump meters, stock and supplier balances.

**Use invented records only on the test website.** Never upload real customer books to the test station. Real transfers and business use still require separate approval.

## 1. Choose a source

- **Manual entry** lets you type each account and its dated transactions.
- **Photo / PDF** opens a reference page on your device. Read and type the entries yourself. No handwriting service runs.
- **Excel / CSV** offers examples in both formats. Use **Choose Excel or CSV** to load one file. The browser reads it locally and fills the same editable form. No spreadsheet service or subscription is needed. A connected review sends the entered account data to the station database.

Give the register a recognizable name. Set **Transfer date** to the first day of new accounting for those customers. Entries belong to earlier dates. Include all records through the previous evening. An owner can import into a new customer or select an eligible unused account under **Import into**. Do not overlay an account already in use.

- **Google Forms** sends new responses from a private Google response sheet to the owner's inbox. See [Connect Google Forms](google-forms-inbox.md) for the one-time setup. Only the owner can link a sheet, read pending responses and decide what to import.

## 2. Choose the history for each customer

| History | Enter | Example in the downloadable template |
| --- | --- | --- |
| Complete history | Start from zero. Enter every dated purchase, payment and relevant interest movement. | Sample Transport has ₹10,000 credit and a ₹2,000 payment. Ten days at 18.25% with the payment halfway through leave ₹8,000 principal and ₹45 interest. |
| Opening balance only | Supply a dated outstanding principal and interest amount with no individual entries. Use written interest. | నమూనా రవాణా carries ₹3,000 principal and ₹30 interest. |
| Partial history | Supply the balance at the **start** of the opening date. Enter every later transaction, including any on that date. | Sample Haulage starts with ₹2,000 principal and ₹25 interest. A ₹500 repayment and ₹5 interest waiver leave ₹1,500 and ₹20. |

Use a documented opening date. It determines the age of carried principal when the original debits are unavailable. If that date or the applicable terms are uncertain, stop and resolve them before posting.

For **As written in the book**, enter the actual interest charges. For **Calculate daily simple interest**, use the annual percentage, grace days and any dated rate changes. Calculated interest uses unpaid closing principal after grace and a fixed 365-day year. Do not add written charges on top of it. Interest already due is separate from principal. In either mode the last dated rate becomes the annual rate going forward. Check the rate shown for every customer before approval.

## 3. Prepare the optional spreadsheet

Download an example first. Keep the headings and their order. Remove all sample rows before preparing a different book. Use one visible worksheet in a standard unencrypted `.xlsx` file, or save a UTF-8 comma-separated `.csv`. Use plain values, no formulas, macros, merged cells or hidden rows. Use up to 5 MB, 1,000 customers and 10,000 data rows per file. The existing station handover spreadsheets have a different format.

| Columns | What to enter |
| --- | --- |
| `name`, `mobile`, `address`, `book_ref` | No account number is required. Enter the name, mobile and address as written. Use text for phones and keep addresses within 240 characters. Enter the book and page on the first line only. |
| `limit_rs`, `due_days`, `grace_days`, `annual_percent`, `mode` | Approved credit limit, payment days, grace days, starting annual percentage and either `recorded` or `calculate`. Enter 18 for 18%. |
| `closing_principal_rs`, `closing_interest_rs` | The two independently checked paper totals through the evening before transfer. |
| `scope`, `opening_date`, `opening_principal_rs`, `opening_interest_rs` | Use `full` with blank opening fields, or `opening` or `partial` with all three opening fields. Enter 0 explicitly for a zero amount. |
| `date`, `kind`, `amount_rs`, `rate_percent`, `reference` | The first line may hold the first movement, or you can leave these fields blank and start entries on the following line. For subsequent rows, repeat the customer's identity, leave `book_ref` through `opening_interest_rs` blank and fill the applicable movement fields. |

Repeat the same name and phone on every transaction row. The address is optional on subsequent rows with a phone. If repeated, it must match. If the phone is unknown, leave it blank and repeat the **exact name and full address** on every row. Never substitute a made-up number. Resolve conflicting identities against the original paper before continuing. Enter each customer's terms and closing totals only once.

The previous template with `account_no`, `name`, `mobile` as its first three headings remains supported. Only that older format requires repeating the old number on each movement row.

Enter dates as YYYY-MM-DD in chronological order. Preserve the order of same-day transactions. Use rupee amounts with at most two decimal places, without currency signs or thousands separators. Keep a unique page and line reference for each transaction.

| Kind | How to record it |
| --- | --- |
| CREDIT | Fuel or other credit given to the customer. |
| PAYMENT | Principal repaid. |
| INTEREST | Written interest charged in recorded mode. |
| INTEREST_PAYMENT | Interest paid. A split receipt can share one reference with a PAYMENT row. |
| WAIVER | Interest waived. This is not a cash collection. |
| RATE | New annual percentage in `rate_percent`. Leave `amount_rs` blank. Other kinds require a positive amount and a blank rate field. |

## 4. Reconcile and approve

Enter **Paper principal due** and **Paper interest due** separately. Choose **Review opening balances**. The downloadable example should match **₹12,500 principal + ₹95 interest = ₹12,595** across three customers. Resolve mismatches, overpayments, duplicate references and credit limit issues before proceeding.

Managers can use **Save draft** and give the file privately to the owner. It is plain text containing account information. Keep it on a protected device. The owner uses **Open saved draft**, reviews again and confirms the exact station name. Only the owner can approve a posting. Confirm the transfer date matches the station's current day when submitting.

After an approved import, compare each customer's account and [statement](customer-statements.md) with the original book. Preserve the paper copies. Historical lines are supporting evidence. Adding them to the carried balance again would count the same debt twice.
