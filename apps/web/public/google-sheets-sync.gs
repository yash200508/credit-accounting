/**
 * Bunkwise customer credit books. Paste into Extensions > Apps Script in the
 * private response spreadsheet, save, and run connectBunkwise once. Keep the
 * raw response tab append-only. Only the owner should have edit access.
 * @OnlyCurrentDoc
 */
const BW_CONFIG = 'bunkwise.connection.v1';
const BW_POSITION = 'bunkwise.checkpoint.v1';
const BW_HEADERS = [
  'Timestamp', 'Customer name as written in the book', 'What are you entering?',
  'Address', 'Mobile if known', 'Book and page reference', 'Credit limit in rupees',
  'Payment period in days', 'Grace days', 'Annual interest rate', 'Past interest',
  'Closing principal in rupees', 'Closing interest in rupees', 'History type',
  'Opening date YYYY-MM-DD', 'Opening principal in rupees', 'Opening interest in rupees',
  'Transaction date YYYY-MM-DD', 'Transaction type', 'Amount in rupees', 'New annual percent',
  'Transaction reference or page and line', 'Same mobile number, if known',
  'Same address if there is no mobile number',
];

function connectBunkwise() {
  const book = SpreadsheetApp.getActiveSpreadsheet();
  const initial = responseTab_(book).getLastRow();
  const ui = SpreadsheetApp.getUi();
  const input = ui.prompt('Connect Bunkwise', 'Paste the private setup code from the owner account. ' +
    'First setup skips existing rows. Reconnecting resumes from the last confirmed row.', ui.ButtonSet.OK_CANCEL);
  if (input.getSelectedButton() !== ui.Button.OK) return;
  const config = readConfig_(input.getResponseText().trim(), book);
  withBunkwiseLock_(function (props) {
    const tab = responseTab_(book);
    const checkpoint = getCheckpoint_(props, tab, initial);
    // Authenticate without sending any customer data. Keep the previous setup on failure.
    deliverBunkwise_(config, []);
    const old = bunkwiseTriggers_();
    const added = [];
    try {
      added.push(ScriptApp.newTrigger('syncBunkwiseNow').forSpreadsheet(book).onFormSubmit().create());
      added.push(ScriptApp.newTrigger('syncBunkwiseNow').timeBased().everyHours(1).create());
      props.setProperties({ [BW_POSITION]: JSON.stringify(checkpoint), [BW_CONFIG]: JSON.stringify(config) });
    } catch (error) {
      added.forEach(trigger => ScriptApp.deleteTrigger(trigger));
      throw new Error('Could not install both triggers. Check Apps Script permissions and quotas.');
    }
    old.forEach(trigger => ScriptApp.deleteTrigger(trigger));
  });
  syncBunkwiseNow();
  ui.alert('Connected. New responses go to the owner for review. Pending deliveries retry hourly.');
}

function syncBunkwiseNow() {
  withBunkwiseLock_(function (props) {
    const saved = props.getProperty(BW_CONFIG);
    if (!saved) return;
    const book = SpreadsheetApp.getActiveSpreadsheet();
    const config = readConfig_(saved, book);
    const tab = responseTab_(book);
    const checkpoint = getCheckpoint_(props, tab);
    const end = tab.getLastRow();
    const zone = book.getSpreadsheetTimeZone();
    // Read the Forms tab directly, without waiting for the Import CSV formula.
    // An overlapping event, missed trigger or lost HTTP reply is safe to retry.
    while (checkpoint.row < end) {
      const first = checkpoint.row + 1;
      const count = Math.min(50, end - checkpoint.row);
      const range = tab.getRange(first, 1, count, BW_HEADERS.length);
      const values = range.getValues();
      const formulas = range.getFormulas();
      const rows = values.map((v, i) => {
        const row = first + i;
        const transaction = v[2] === 'One transaction';
        if (!v[0] || (!transaction && v[2] !== 'Customer details') || formulas[i].some(Boolean)) {
          throw new Error('Check response row ' + row + ' for missing fields or formulas, then retry.');
        }
        const cells = [v[1], transaction ? v[22] : v[4], transaction ? v[23] : v[3], ...v.slice(5, 22)]
          .map(value => value instanceof Date ? Utilities.formatDate(value, zone, 'yyyy-MM-dd') : String(value).trim());
        if (cells.some(cell => cell.length > 512)) throw new Error('Shorten the long answer in response row ' + row + '.');
        return { row, cells };
      });
      deliverBunkwise_(config, rows);
      checkpoint.row += count;
      checkpoint.stamp = String(values[count - 1][0].valueOf());
      props.setProperty(BW_POSITION, JSON.stringify(checkpoint));
    }
  });
}

function disconnectBunkwise() {
  withBunkwiseLock_(function (props) {
    props.deleteProperty(BW_CONFIG);
    bunkwiseTriggers_().forEach(trigger => ScriptApp.deleteTrigger(trigger));
  });
  SpreadsheetApp.getUi().alert('Sync stopped. Also disconnect Google Sheets in Bunkwise to revoke the setup code.');
}

function withBunkwiseLock_(run) {
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    run(PropertiesService.getUserProperties());
  } finally {
    lock.releaseLock();
  }
}

function bunkwiseTriggers_() {
  return ScriptApp.getProjectTriggers().filter(t => t.getHandlerFunction() === 'syncBunkwiseNow');
}

function responseTab_(book) {
  const tab = book.getSheetByName('Form responses 1');
  if (!tab || tab.getLastColumn() !== BW_HEADERS.length ||
      tab.getRange(1, 1, 1, BW_HEADERS.length).getValues()[0].some((v, i) => v !== BW_HEADERS[i])) {
    throw new Error('Restore the original Form responses 1 tab and all 24 question headings before syncing.');
  }
  return tab;
}

function getCheckpoint_(props, tab, initial) {
  const saved = props.getProperty(BW_POSITION);
  const position = saved ? JSON.parse(saved) : { tab: tab.getSheetId(), row: initial };
  if (position.tab !== tab.getSheetId() || !Number.isInteger(position.row) ||
      position.row < 1 || position.row > tab.getLastRow()) {
    throw new Error('The response tab or its row numbers changed. Restore the original rows before syncing.');
  }
  const stamp = String(tab.getRange(position.row, 1).getValue().valueOf());
  if (!stamp || (saved && stamp !== position.stamp)) {
    throw new Error('The response order changed. Restore the original order before syncing.');
  }
  position.stamp = stamp;
  return position;
}

function readConfig_(text, book) {
  let config;
  try {
    config = JSON.parse(text);
  } catch (error) {
    throw new Error('Paste the complete private setup code from Bunkwise.');
  }
  if (!config || config.sheetId !== book.getId() ||
      !/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(config.url) ||
      !/^sb_publishable_[a-zA-Z0-9_-]{20,120}$/.test(config.key) ||
      !/^[a-f0-9]{64}$/.test(config.token)) {
    throw new Error('Use the setup code for this response spreadsheet from the Bunkwise owner account.');
  }
  return config;
}

function deliverBunkwise_(config, rows) {
  let accepted = false;
  try {
    const response = UrlFetchApp.fetch(config.url + '/rest/v1/rpc/sheet_receive', {
      method: 'post',
      contentType: 'application/json',
      headers: { apikey: config.key },
      payload: JSON.stringify({ p_sheet: config.sheetId, p_token: config.token, p_rows: rows }),
      followRedirects: false,
      muteHttpExceptions: true,
    });
    accepted = response.getResponseCode() === 200 && JSON.parse(response.getContentText()).ok === true;
  } catch (error) {
    // Do not include credentials, response text, or form answers in trigger failure emails.
  }
  if (!accepted) throw new Error(rows.length
    ? 'Delivery paused at response row ' + rows[0].row + '. Check the connection and pending review queue. Sync will retry.'
    : 'Bunkwise did not confirm the setup code. Check the connection and try again.');
}
