# Connect Google Forms to customer credit books

Open **Accounts → Import old customer accounts** as the station owner. The Google Forms inbox on this screen stages proposals. Nothing here directly changes sales, cash, stock, customer logins or balances. Use only invented data on the test site.

## First connection

1. Use the private response spreadsheet linked to your credit book form. Keep edit access with the owner. An editor of this spreadsheet can also change its bound script. Give staff the form link alone when they need to enter old records.
2. In Bunkwise choose **Connect Google Sheets**, paste the response spreadsheet link and choose **Create setup code**. Keep the page open. Each replacement invalidates the previous code.
3. Choose **Copy script**. In the response spreadsheet open **Extensions → Apps Script**. Paste into an empty script file and save. The [script source](../apps/web/public/google-sheets-sync.gs) contains no station secrets. If the script is already installed, skip this step.
4. Select **connectBunkwise** and choose **Run**. Use the Google account that owns the sheet. Review the requested permissions for the current spreadsheet, external connections and installing triggers. Return to the spreadsheet for the **Connect Bunkwise** prompt.
5. In Bunkwise choose **Copy private setup code**. Paste it only into that prompt. Keep it out of cells, messages and the script source. It can submit pending responses to this station but cannot read accounts or post balances. Choose **Forget code** once connected. Replace your clipboard contents. The code is saved in the connecting Google user's script properties.
6. Confirm the Google success message and the last delivery time in Bunkwise. On the first connection the script starts **after the last existing response**. It leaves previously imported responses alone. Make sure that accounts being entered are complete before switching over.

## Daily use

- Submit one customer profile. For a full history or partial history, submit each later transaction in date order. Use the exact name and mobile on each response, or use the same complete name and address when the mobile is unknown. No account number is needed.
- Open the inbox on a phone or computer. It checks for changes every 30 seconds while visible. Use **Refresh inbox** to check immediately. **View responses** shows the source row numbers. If an entry is wrong, dismiss that row and send a corrected response through the form. The source sheet is unchanged.
- Choose **Review customer** when all rows have arrived. Compare the dated transactions, interest method, grace period, payments, waivers and closing amounts to the paper book. Matching totals alone cannot tell you if a future response is missing. Calculated interest runs through the day before transfer. Check the totals again if the date changes.
- Confirm the balances and choose **Check with station**. Enter the exact station name and confirm the import. If responses change before approval, reopen the latest customer draft. The posting and removal of the selected rows from the inbox happen together. Original submissions remain in the sheet. Review the resulting account statement.
- Use this for transferring old books once per customer. Record subsequent purchases and repayments in Bunkwise. The sync is one way. Edits to previously sent sheet cells do not update the app. Avoid importing the same pending accounts via CSV.

## Delivery and recovery

The [Google installable triggers](https://developers.google.com/apps-script/guides/triggers/installable) send new responses on submission. A second trigger retries missed rows hourly. The script reads **Form responses 1** with its original 24 headings directly so it does not depend on formula recalculation. Keep the response tab append-only. Do not sort, delete or move rows. The **Import CSV** tab remains available for manual transfers.

A checkpoint advances after the server confirms a batch. Retries of the same sheet row are safe. The server refuses conflicting repeats. Approve or dismiss pending responses before reaching the 1,000-row limit. If delivery pauses, check **Apps Script → Executions**, correct any source or permission problem, and run **syncBunkwiseNow**. Reconnect with the original Google account to retain its checkpoint. Check for missing rows if the Google account or bound script project changes.

To stop, choose **Sync settings → Disconnect** in Bunkwise and run **disconnectBunkwise** in Apps Script. This revokes the sender and removes its triggers. Pending reviews stay available. Changing spreadsheets requires resolving pending responses first.

No paid connector or messaging service is required. [Google Apps Script quotas](https://developers.google.com/apps-script/guides/services/quotas) and the station's existing hosting and database allowances apply.
