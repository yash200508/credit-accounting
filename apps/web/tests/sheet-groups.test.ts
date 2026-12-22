import { expect, test } from 'bun:test';
import { normalizeCreditBook } from '../app/credit-book';
import { creditUploadError } from '../app/credit-upload';
import { preview } from '../app/paper';
import { groupSheetRows, type SheetRow } from '../app/sheet-groups';

const today = '2026-12-23';
const a = ['Sample Couriers', '+1 202 555 0194', 'Road 1, Sample Nagar'];
const b = ['Sample Freight', '+1 202 555 0195', 'Road 2, Sample Nagar'];
const c = ['నమూనా రవాణా', '', 'నమూనా వీధి 3'];
const opening = [
  'A p1',
  '10000',
  '30',
  '5',
  '18',
  'recorded',
  '3000',
  '30',
  'opening',
  '2026-12-20',
  '3000',
  '30',
];
const full = ['B p2', '25000', '30', '0', '18.25', 'calculate', '8000', '45', 'full', '', '', ''];
const partial = [
  'C p3',
  '12000',
  '30',
  '2',
  '18.25',
  'calculate',
  '1500',
  '24',
  'partial',
  '2026-12-16',
  '2000',
  '25',
];
const row = (n: number, cells: string[]): SheetRow => ({ id: 'id-' + n, row: n, cells });
const details = (n: number, who = a, terms = opening) => row(n, [...who, ...terms, '', '', '', '', '']);
const entry = (n: number, who: string[], day: number, kind: string, amount: string, ref: string) =>
  row(n, [...who, ...Array<string>(12).fill(''), '2026-12-' + day, kind, amount, '', ref]);

test('interleaved Forms responses preserve exact ledger order and interest for all three options', () => {
  const input = [
    entry(8, c, 21, 'WAIVER', '5', 'C2'),
    details(6, b, full),
    details(2),
    entry(3, [b[0], '+12025550195', ''], 13, 'CREDIT', '10000', 'B1'),
    entry(7, b, 18, 'PAYMENT', '2000', 'B2'),
    details(4, c, partial),
    entry(5, c, 19, 'PAYMENT', '500', 'C1'),
  ];
  const original = structuredClone(input);
  const groups = groupSheetRows(input, today);
  expect(groups.map((g) => g.rows.map((item) => item.row))).toEqual([[2], [3, 6, 7], [4, 5, 8]]);
  expect(groups.map((g) => g.contact)).toEqual(['+12025550194', '+12025550195', c[2]]);
  expect(groups.map((g) => g.book?.accounts.length)).toEqual([1, 1, 1]);
  expect(groups[1].book?.cover.bookRef).toBe('Google Forms rows 3-7');
  expect(groups[1].book?.accounts[0].history.map((r) => r.ref)).toEqual(['B1', 'B2']);
  const checks = groups.map((g) => preview(normalizeCreditBook(g.book!)).checks[0]);
  expect(checks.map((r) => [r.principal, r.interest, r.matched])).toEqual([
    [300000, 3000, true],
    [800000, 4500, true],
    [150000, 2400, true],
  ]);
  groups[0].book!.accounts[0].profile.name = 'Edited';
  expect(input).toEqual(original);
});

test('incomplete profiles and orphan transactions wait, mismatches remain editable', () => {
  const charge = entry(9, b, 13, 'CREDIT', '10000', 'B1');
  expect(groupSheetRows([charge], today)[0].error?.message).toBe('missingProfile');
  const [waiting, ready] = groupSheetRows([details(3, b, full), details(4)], today);
  expect(waiting.error?.message).toBe('missingEntries');
  expect(waiting.book).toBeUndefined();
  expect(ready.book).toBeDefined();
  const [draft] = groupSheetRows([details(3, b, full), charge], today);
  expect(preview(normalizeCreditBook(draft.book!)).matched).toBe(false);
  expect(groupSheetRows([], today)).toEqual([]);
});

test('conflicting identities and duplicate response keys block all affected groups', () => {
  for (const input of [
    [details(2), details(3)],
    [details(2), details(3, ['Different', '+12025550194', 'Area'])],
    [details(2), details(3, [a[0].toUpperCase(), '', a[2].replace(' ', '  ')])],
    [details(2, c), details(3, [c[0], '', c[2].replace(' ', '  ')])],
    [details(2), details(2, b)],
    [details(2), { ...details(3, b), id: 'id-2' }],
  ]) {
    const groups = groupSheetRows(input, today);
    expect(groups.every((g) => g.error?.message === 'conflict' && !g.book)).toBe(true);
  }
  const separate = groupSheetRows([details(2), details(3, [a[0], b[1], a[2]])], today);
  expect(separate.filter((g) => g.book).length).toBe(2);
});

test('invalid responses stay visible with original sheet row numbers and never poison unrelated groups', () => {
  const bad = entry(15, b, 17, 'PAYMENT', '=1+1', 'B2');
  const input = [details(2), entry(8, b, 13, 'CREDIT', '10000', 'B1'), bad, details(21, b, full)];
  const [good, held] = groupSheetRows(input, today);
  expect(good.book).toBeDefined();
  expect(held.book).toBeUndefined();
  expect(held.rows).toHaveLength(3);
  expect(creditUploadError(held.error, (en) => en)).toContain('Row 15');
  expect(creditUploadError(held.error, (_, te) => te)).toContain('వరుస 15');
  for (const badRow of [
    row(15, [...b, 'invalid']),
    entry(15, b, 13, 'CREDIT', '10000', 'B1'),
    entry(15, b, 12, 'CREDIT', '1', 'B0'),
    entry(15, [b[0], b[1], 'Other'], 14, 'CREDIT', '1', 'B2'),
    entry(15, b, 14, 'PAYMENT', '1.234', 'B2'),
  ]) {
    const group = groupSheetRows([details(4, b, full), input[1], badRow], today)[0];
    expect(group.error).toBeDefined();
    expect(group.book).toBeUndefined();
  }
});
