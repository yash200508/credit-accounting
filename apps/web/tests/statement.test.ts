import { test, expect } from 'bun:test';
import { ledgerRows, readStatement, sampleStatement, type Statement } from '../app/ledger';
import type { State } from '../app/data';
import { tr } from '../app/kit';

const scope = { stationId: 'test', accountId: 'account', userId: 'owner' };
const report: Statement = {
  ...scope,
  month: '2026-12',
  currentMonth: '2026-12',
  version: 806,
  count: 3,
  openingP: 100000,
  openingI: 50,
  closingP: 80000,
  closingI: 31,
  rows: [
    { id: 'i1', date: '2026-12-01', kind: 'INTEREST_CHARGE', p: 0, i: 25 },
    { id: 'p1', date: '2026-12-02', kind: 'CUSTOMER_REPAYMENT', p: -25000, i: -44 },
    { id: 'a1', date: '2026-12-03', kind: 'PRINCIPAL_INCREASE', p: 5000, i: 0, reason: 'Adjustment' },
  ],
};
test('downloads every page, with separate principal and interest, balance in decimal INR', async () => {
  const calls: unknown[] = [];
  const v = await readStatement(scope, 'current', async (m, offset) => {
    calls.push([m, offset]);
    return { ...report, rows: report.rows.slice(offset, offset + 2) };
  });
  expect(calls).toEqual([
    ['current', 0],
    ['2026-12', 2],
  ]);
  const csv = ledgerRows(tr('en'), 'Station', 'Customer', v);
  expect(csv[4]).toEqual(['Closing balance', '800.00', '0.31', '800.31']);
  expect(csv.at(-2)?.slice(2, 7)).toEqual(['', '250.00', '', '0.44', '750.31']);
  expect(csv.at(-1)?.at(-1)).toBe('Adjustment');
  expect(ledgerRows(tr('te'), 'Station', 'Customer', v)[4][0]).toBe('ముగింపు బకాయి');
});
test('mixed revisions, wrong customer, duplicate rows, truncation and unreconciled pages stop export', async () => {
  for (const invalid of [
    { version: 807 },
    { accountId: 'other' },
    { userId: 'other' },
    { stationId: 'elsewhere' },
    { rows: [] },
    { rows: [report.rows[0]] },
    { rows: [{ ...report.rows[2], p: 5001 }] },
  ]) {
    await expect(
      readStatement(scope, 'current', async (_, offset) =>
        offset === 0
          ? { ...report, rows: report.rows.slice(0, 2) }
          : { ...report, rows: report.rows.slice(2), ...invalid },
      ),
    ).rejects.toThrow();
  }
});
test('paper register exports as evidence, separately from opening postings', async () => {
  const paper = await readStatement(scope, 'paper', async () => ({
    ...report,
    month: 'paper',
    count: 2,
    openingP: 0,
    openingI: 0,
    closingP: 2400,
    closingI: 0,
    rows: [
      { id: '1', date: '2021-03-01', kind: 'CREDIT', p: 2400, i: 0 },
      { id: '2', date: '2021-04-01', kind: 'RATE', p: 0, i: 0, reason: '12%' },
    ],
  }));
  const csv = ledgerRows(tr('en'), 'Station', 'Customer', paper);
  expect(csv[1][1]).toBe('Paper register');
  expect(csv.at(-1)?.at(-1)).toBe('12%');
  expect(csv.at(-1)?.[6]).toBe('24.00');
});
test('partial history exports opening amounts once and a waiver reduces only interest', async () => {
  const paper: Statement = {
    ...report,
    month: 'paper',
    count: 4,
    openingP: 0,
    openingI: 0,
    closingP: 97500,
    closingI: 250,
    rows: [
      { id: '1', date: '2023-09-01', kind: 'OPENING_PRINCIPAL', p: 100000, i: 0 },
      { id: '2', date: '2023-09-01', kind: 'OPENING_INTEREST', p: 0, i: 325 },
      { id: '3', date: '2023-09-02', kind: 'PAYMENT', p: -2500, i: 0 },
      { id: '4', date: '2023-09-02', kind: 'WAIVER', p: 0, i: -75, reason: 'Page 8' },
    ],
  };
  const v = await readStatement(scope, 'paper', async (_, offset) => ({
    ...paper,
    rows: paper.rows.slice(offset, offset + 2),
  }));
  const csv = ledgerRows(tr('en'), 'Station', 'Customer', v);
  expect(csv[3]).toEqual(['Balance at transfer', '975.00', '2.50', '977.50']);
  expect(csv.at(-4)?.[1]).toBe('Opening principal');
  expect(csv.at(-3)?.[1]).toBe('Opening interest');
  expect(csv.at(-1)?.slice(1, 7)).toEqual(['Interest waived', '', '', '', '0.75', '977.50']);
  expect(csv.at(-1)?.at(-1)).toBe('Page 8');
  const telugu = ledgerRows(tr('te'), 'Station', 'Customer', v);
  expect(telugu[3][0]).toBe('బదిలీ సమయానికి బకాయి');
  expect(telugu.at(-1)?.[1]).toBe('వడ్డీ మాఫీ');
});
test('sample period uses station midnight, not the device calendar', () => {
  const s = {
    ...scope,
    timeZone: 'Asia/Kolkata',
    bills: [
      { id: 'a', at: '2026-10-31T18:29:00Z', customerId: 'account', method: 'CREDIT', amount: 100 },
      { id: 'b', at: '2026-10-31T18:30:00Z', customerId: 'account', method: 'CREDIT', amount: 123 },
    ],
    entries: [],
  } as unknown as State;
  const account = {
    id: 'account',
    principal: 223,
    interest: 0,
    name: 'Test',
    phone: '',
    limit: 500,
    available: 277,
    dueDays: 30,
    graceDays: 5,
    rateBps: 0,
  };
  expect(sampleStatement(s, account, '2026-11')).toMatchObject({ openingP: 100, closingP: 223, count: 1 });
});
