import { expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { readCreditFile } from '../app/credit-upload';
import { normalizeCreditBook } from '../app/credit-book';
import { preview } from '../app/paper';

const script = readFileSync(new URL('../public/google-sheets-sync.gs', import.meta.url), 'utf8');
const headers = [
  'Timestamp', 'Customer name as written in the book', 'What are you entering?',
  'Address', 'Mobile if known', 'Book and page reference', 'Credit limit in rupees',
  'Payment period in days', 'Grace days', 'Annual interest rate', 'Past interest',
  'Closing principal in rupees', 'Closing interest in rupees', 'History type',
  'Opening date YYYY-MM-DD', 'Opening principal in rupees', 'Opening interest in rupees',
  'Transaction date YYYY-MM-DD', 'Transaction type', 'Amount in rupees', 'New annual percent',
  'Transaction reference or page and line', 'Same mobile number, if known',
  'Same address if there is no mobile number',
];
const config = {
  url: 'https://abcdefghijklmnopqrst.supabase.co',
  key: 'sb_publishable_' + 'X'.repeat(24),
  token: 'a'.repeat(64),
  sheetId: 'test_spreadsheet',
};
type Cell = string | number | Date;
type Delivery = { p_rows: { row: number; cells: string[] }[]; p_sheet: string; p_token: string };
function profile(name: string, phone: string, details: Cell[]) {
  return [new Date(), name, 'Customer details', 'Sample Town', phone, 'A1', ...details, ...Array(7).fill('')] as Cell[];
}
function transaction(name: string, phone: string, day: string, kind: string, amount: number) {
  return [new Date(), name, 'One transaction', ...Array(14).fill(''), day, kind, amount, '', day, phone,
    phone ? '' : 'Sample Town'] as Cell[];
}
const opening = () => profile('నమూనా', '+1 202 555 0194', [
  10000, 30, 5, 18, 'recorded', 3000, 30, 'opening', new Date('2026-12-19T18:30:00Z'), 3000, 30,
]);

// Execute the exact Apps Script distributed by the website. Every Google service is in memory.
function simulation() {
  const rows: Cell[][] = [[...headers], opening()];
  const props = new Map<string, string>();
  const triggers = new Set<{ getHandlerFunction(): string }>([{ getHandlerFunction: () => 'unrelated' }]);
  const requests: Delivery[] = [];
  const options = {
    code: JSON.stringify(config), failedRequest: -1, badResponse: false, formulaRow: -1, locked: false,
  };
  const sheet = {
    getLastRow: () => rows.length,
    getLastColumn: () => rows[0].length,
    getSheetId: () => 123,
    getRange: (row: number, col: number, count: number, width: number) => ({
      getValues: () => rows.slice(row - 1, row - 1 + count).map(v => v.slice(col - 1, col - 1 + width)),
      getValue: () => rows[row - 1][col - 1],
      getFormulas: () => Array.from({ length: count }, (_, i) => [i + row === options.formulaRow ? '=1+1' : '']),
    }),
  };
  const ui = {
    Button: { OK: 1 },
    ButtonSet: { OK_CANCEL: 1 },
    alert: () => {},
    prompt: () => ({ getSelectedButton: () => 1, getResponseText: () => options.code }),
  };
  const book = {
    getSheetByName: (name: string) => name === 'Form responses 1' ? sheet : null,
    getSpreadsheetTimeZone: () => 'Asia/Kolkata',
    getId: () => config.sheetId,
  };
  const services = {
    SpreadsheetApp: { getUi: () => ui, getActiveSpreadsheet: () => book },
    PropertiesService: { getUserProperties: () => ({
      getProperty: (key: string) => props.get(key),
      setProperty: (key: string, value: string) => props.set(key, value),
      setProperties: (values: Record<string, string>) => Object.entries(values).forEach(([k,v]) => props.set(k,v)),
      deleteProperty: (key: string) => props.delete(key),
    }) },
    LockService: { getScriptLock: () => ({
      waitLock() { if (options.locked) throw Error('locked'); options.locked = true; },
      releaseLock() { options.locked = false; },
    }) },
    ScriptApp: {
      getProjectTriggers: () => Array.from(triggers),
      deleteTrigger: (t: { getHandlerFunction(): string }) => triggers.delete(t),
      newTrigger: (name: string) => {
        const create = () => {
          const trigger = { getHandlerFunction: () => name };
          triggers.add(trigger);
          return trigger;
        };
        return {
          forSpreadsheet: (value: unknown) => { expect(value).toBe(book); return { onFormSubmit: () => ({ create }) }; },
          timeBased: () => ({ everyHours: (hours: number) => { expect(hours).toBe(1); return { create }; } }),
        };
      },
    },
    UrlFetchApp: {
      fetch(url: string, request: {headers: object; payload: string; followRedirects: boolean}) {
        expect(url).toBe(config.url + '/rest/v1/rpc/sheet_receive');
        expect(request.headers).toEqual({ apikey: config.key });
        expect(request.followRedirects).toBe(false);
        expect(options.locked).toBe(true);
        requests.push(JSON.parse(request.payload));
        return {
          getResponseCode: () => requests.length === options.failedRequest ? 503 : 200,
          getContentText: () => options.badResponse ? '{"ok":false}' : '{"ok":true}',
        };
      },
    },
    Utilities: {
      formatDate(value: Date, zone: string, format: string) {
        expect(zone).toBe('Asia/Kolkata');
        expect(format).toBe('yyyy-MM-dd');
        return new Date(value.getTime() + 330 * 60000).toISOString().slice(0, 10);
      },
    },
  };
  const sync = new Function(...Object.keys(services),
    script + '\nreturn {connect:connectBunkwise, deliver:syncBunkwiseNow, stop:disconnectBunkwise};'
  )(...Object.values(services)) as {connect(): void; deliver(): void; stop(): void};
  return { sync, options, rows, requests, triggers, props };
}

test('the three Google Form paths produce exact import cells and matching interest without reading formulas', async () => {
  const { sync, rows, requests, triggers } = simulation();
  sync.connect();
  expect(triggers.size).toBe(3);
  expect(requests).toEqual([{ p_token: config.token, p_sheet: config.sheetId, p_rows: [] }]);
  const mobile = '+1 202 555 0195';
  rows.push(opening(),
    profile('Full', mobile, [25000, 30, 0, 18.25, 'calculate', 8000, 45, 'full', '', '', '']),
    transaction('Full', mobile, '2026-12-13', 'CREDIT', 10000),
    transaction('Full', mobile, '2026-12-18', 'PAYMENT', 2000),
    profile('Partial', '', [12000, 30, 2, 18.25, 'calculate', 1500, 24, 'partial', '2026-12-16', 2000, 25]),
    transaction('Partial', '', '2026-12-19', 'PAYMENT', 500),
    transaction('Partial', '', '2026-12-21', 'WAIVER', 5),
  );
  sync.deliver();
  sync.deliver();
  expect(requests.length).toBe(2);
  const recorded = requests[1].p_rows;
  expect(recorded.map(r => r.row)).toEqual([3, 4, 5, 6, 7, 8, 9]);
  expect(recorded.every(r => r.cells.length === 20 && r.cells.every(v => typeof v === 'string'))).toBe(true);
  expect(recorded[0].cells[12]).toBe('2026-12-20');
  expect(recorded[1].cells[6]).toBe('0');
  expect(recorded[6].cells.slice(0,3)).toEqual(['Partial', '', 'Sample Town']);
  const columns = 'name,mobile,address,book_ref,limit_rs,due_days,grace_days,annual_percent,mode,closing_principal_rs,closing_interest_rs,scope,opening_date,opening_principal_rs,opening_interest_rs,date,kind,amount_rs,rate_percent,reference';
  const table = [columns, ...recorded.map(r => r.cells.join(','))].join('\n');
  const book = normalizeCreditBook(await readCreditFile(new File([table], 'sample.csv'), '2026-12-23'));
  expect(preview(book).checks.map(r => [r.matched, r.principal, r.interest])).toEqual([
    [true, 300000, 3000], [true, 800000, 4500], [true, 150000, 2400],
  ]);
});

test('failed batches retry from the last confirmed row, including after reinstall and token rotation', () => {
  const { sync, options, rows, requests, props, triggers } = simulation();
  sync.connect();
  rows.push(...Array.from({length: 58}, opening));
  options.failedRequest = 3;
  expect(sync.deliver).toThrow('row 53');
  expect(options.locked).toBe(false);
  expect(requests[1].p_rows.length).toBe(50);
  options.code = JSON.stringify({ ...config, token: 'b'.repeat(64) });
  sync.connect();
  expect(requests[4].p_rows).toEqual(requests[2].p_rows);
  expect(requests[4].p_token).toBe('b'.repeat(64));
  expect(triggers.size).toBe(3);
  sync.stop();
  expect([...triggers].map(t => t.getHandlerFunction())).toEqual(['unrelated']);
  expect([...props.values()].join('')).not.toContain('b'.repeat(64));
  sync.deliver();
  expect(requests.length).toBe(5);
});

test('setup rejects another spreadsheet, unrelated hosts and unconfirmed credentials', () => {
  const { sync, options, requests, props, triggers } = simulation();
  for (const change of [{sheetId:'other'}, {url:config.url + '.example.org'}, {key:'private'}]) {
    options.code = JSON.stringify({...config,...change});
    expect(sync.connect).toThrow('setup code');
  }
  expect(requests).toHaveLength(0);
  options.code = JSON.stringify(config);
  options.badResponse = true;
  expect(sync.connect).toThrow('did not confirm');
  expect(props.size).toBe(0);
  expect(triggers.size).toBe(1);
});

test('changed schema, raw formulas and a moved checkpoint pause sync without advancing', () => {
  const { sync, rows, requests, options } = simulation();
  sync.connect();
  rows.push(opening());
  rows[0][5] = 'Something new';
  expect(sync.deliver).toThrow('headings');
  rows[0][5] = headers[5];
  options.formulaRow = 3;
  expect(sync.deliver).toThrow('formulas');
  options.formulaRow = -1;
  const timestamp = rows[1][0];
  rows[1][0] = new Date(0);
  expect(sync.deliver).toThrow('order changed');
  rows[1][0] = timestamp;
  expect(requests).toHaveLength(1);
  sync.deliver();
  expect(requests[1].p_rows[0].row).toBe(3);
});
