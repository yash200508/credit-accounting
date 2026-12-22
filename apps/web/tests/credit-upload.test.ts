import { test, expect } from 'bun:test';
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';
import { readCreditFile, creditTemplate, creditUploadError } from '../app/credit-upload';
import { normalizeCreditBook } from '../app/credit-book';

const today = '2026-09-12';
const csv = () => creditTemplate('csv', today).text();
const readCSV = (text: string) => readCreditFile(new File([text], 'Ledger.csv'), today);
const sheet = 'xl/worksheets/sheet1.xml';
const packed = (data: Uint8Array) => readCreditFile(new File([new Uint8Array(data)], 'Ledger.xlsx'), today);
async function worksheet(edit: (raw: string, parts: Record<string, Uint8Array>) => string) {
  const source = new Uint8Array(await creditTemplate('xlsx', today).arrayBuffer());
  const parts = unzipSync(source);
  parts[sheet] = strToU8(edit(strFromU8(parts[sheet]), parts));
  return packed(zipSync(parts));
}

test('the CSV and Excel templates yield the same customer-only book and precise controls', async () => {
  const book = await readCSV(await csv());
  expect(await worksheet((x) => x)).toEqual(book);
  const clean = normalizeCreditBook(book);
  expect(clean.bookRef).toBe('Ledger');
  expect(book.accounts.map(({ profile }) => [profile.legacyId, profile.autoId, profile.address])).toEqual([
    ['1', 'true', 'Sample Road 1'],
    ['2', 'true', 'నమూనా వీధి 2'],
    ['3', 'true', 'Sample Road 3'],
  ]);
  expect(clean.accounts.map((a) => [a.scope, a.principalPaise, a.interestPaise, a.history.length])).toEqual([
    ['full', 800000, 4500, 2],
    ['opening', 300000, 3000, 0],
    ['partial', 150000, 2000, 2],
  ]);
  expect(clean.accounts[1].name).toBe('నమూనా రవాణా');
  expect(clean.accounts[2].history[1]).toMatchObject({ kind: 'WAIVER', paise: 500 });
  expect(clean).not.toHaveProperty('pumps');
  expect(clean).not.toHaveProperty('cashPaise');
});

const identityHeader =
  'name,mobile,address,book_ref,limit_rs,due_days,grace_days,annual_percent,mode,closing_principal_rs,closing_interest_rs,scope,opening_date,opening_principal_rs,opening_interest_rs,date,kind,amount_rs,rate_percent,reference';

test('undated profile rows and separate transactions match by phone or exact name and address', async () => {
  const profile = 'Book A,3000,30,5,18,recorded,500,0,full,,,,,,,,';
  const debit = ',,,,,,,,,,,,,2026-09-09,CREDIT,500,,Book A line 1';
  const form = [
    identityHeader,
    'Example,+12025550126,North,' + profile,
    'Example,,South,' + profile,
    'Example,,South' + debit,
    'Example,+1 (202) 555-0126,' + debit.replace('A line 1', 'A line 2'),
  ].join('\r\n');
  const result = await readCSV(form);
  expect(result.accounts[0].history[0].ref).toBe('Book A line 2');
  expect(result.accounts[1].history[0].ref).toBe('Book A line 1');
  expect(result.accounts[0].profile.phone).toBe('+12025550126');
  for (const change of [
    'Different,+12025550126,North',
    'Example,+12025550126,South',
    'Example,+12025550127,',
    'Example,,North',
    'Example,,',
  ]) {
    await expect(readCSV(form.replace('Example,+1 (202) 555-0126,', change))).rejects.toThrow('identity');
  }
  await expect(readCSV(form.replace('Example,,South' + debit, 'Example,,Southx' + debit))).rejects.toThrow(
    'identity',
  );
  await expect(readCSV(form.replace('North', 'x'.repeat(241)))).rejects.toThrow('identity');
  await expect(readCSV(form.replaceAll('South', 'North'))).rejects.toThrow('identity');
  await expect(
    readCSV(form.replace('Example,,South,Book A', 'Other,+12025550126,West,Book A')),
  ).rejects.toThrow('account');
});

test('the earlier numbered CSV still imports with the original number', async () => {
  const previous = identityHeader.replace('name,mobile,address', 'account_no,name,mobile');
  const result = await readCSV(
    [
      previous,
      '765,Example,,Book A,5000,30,5,18,recorded,500,0,full,,,,2026-09-09,CREDIT,800,,Ref A',
      '765,,,,,,,,,,,,,,,2026-09-10,PAYMENT,300,,Ref B',
    ].join('\n'),
  );
  expect(result.accounts[0].profile).toMatchObject({ legacyId: '765', autoId: 'false', name: 'Example' });
  expect(result.accounts[0].history.map((h) => h.kind)).toEqual(['CREDIT', 'PAYMENT']);
});

test('Excel shared strings, sparse cells and Excel serial dates read without shifts', async () => {
  const day = Math.round((Date.parse('2026-09-02') - Date.UTC(1899, 11, 30)) / 86400000);
  const b = await worksheet((s, parts) => {
    parts['xl/sharedStrings.xml'] = strToU8(
      '<sst><si><r><t>Sample </t></r><r><t>Transport</t></r></si></sst>',
    );
    return s
      .replace(/<c r="A2".*?<\/c>/, '<c r="A2" t="s"><v>0</v></c>')
      .replace(/<c r="B2".*?<\/c>/, '')
      .replace(/<c r="P2".*?<\/c>/, '<c r="P2"><v>' + day + '</v></c>');
  });
  expect(b).toEqual(await readCSV(await csv()));
});

test('Excel 1904 date system honors the workbook flag', async () => {
  const day = Math.round((Date.parse('2026-09-02') - Date.UTC(1904, 0, 1)) / 86400000);
  const b = await worksheet((s, parts) => {
    const name = 'xl/workbook.xml';
    parts[name] = strToU8(strFromU8(parts[name]).replace('<sheets>', '<workbookPr date1904="1"/><sheets>'));
    return s.replace(/<c r="P2".*?<\/c>/, '<c r="P2"><v>' + day + '</v></c>');
  });
  expect(b.accounts[0].history[0].day).toBe('2026-09-02');
});

test('CSV accepts escaped punctuation and rejects invalid rows without echoing customer details', async () => {
  const table = await csv();
  const invoice = await readCSV(table.replaceAll('Sample Transport', '"Ravi, ""A"""'));
  expect(invoice.accounts[0].profile.name).toBe('Ravi, "A"');
  const error = await readCSV(table.replace('Sample Transport', '"PRIVATE')).catch((e) => e);
  expect(creditUploadError(error, (en) => en)).toContain('Row 2');
  expect(creditUploadError(error, (_, te) => te)).toContain('వరుస 2');
  expect(creditUploadError(error, (en) => en)).not.toContain('PRIVATE');
});

test('bad dates, money, duplicate references, mismatched scopes and labels fail without dropping rows', async () => {
  const table = await csv();
  const [, one, two] = table.trim().split(/\r?\n/);
  for (const [bad, reason] of [
    [table.replace('address', 'book_ref'), 'columns'],
    [table.replace('Book C p2', 'Book,C p2'), 'columns'],
    [table.replace('2026-09-02', '2026-02-30'), 'date'],
    [table.replace('2026-09-02', today), 'date'],
    [table.replace('2026-09-08', '2026-09-03'), 'date'],
    [table.replace('10000,,', '10000.001,,'), 'amount'],
    [table.replace('18.25', '100.01'), 'amount'],
    [table.replace('CREDIT', 'INTEREST'), 'entry'],
    [table.replace('WAIVER', 'OTHER'), 'entry'],
    [table.replace('partial', 'opening'), 'scope'],
    [table.replace('Sample Transport', '=1+1'), 'cells'],
    [table + one, 'account'],
    [table + two, 'duplicate'],
    [table.replace('A1-2', 'A1-2,0'), 'columns'],
  ])
    await expect(readCSV(bad)).rejects.toThrow(reason);
});

test('reject workbook formulas, hidden entries, invalid coordinates, second sheets, macros and broken archives', async () => {
  for (const update of [
    (s: string) => s.replace('<is>', '<f>1+1</f><is>'),
    (s: string) => s.replace('<row r="2"', '<row hidden="1" r="2"'),
    (s: string) => s.replace('r="L2"', 'r="L3"'),
    (s: string) => s.replace(/<c r="P2".*?<\/c>/, '<c r="P2"><v>60</v></c>'),
    (s: string) => s.replace('<worksheet ', '<!DOCTYPE worksheet><worksheet '),
  ])
    await expect(worksheet(update)).rejects.toThrow();
  for (const extra of ['xl/vbaProject.bin', 'xl/worksheets/sheet2.xml'])
    await expect(
      worksheet((s, parts) => {
        parts[extra] = strToU8('unused');
        return s;
      }),
    ).rejects.toThrow('cells');
  const bytes = new Uint8Array(await creditTemplate('xlsx', today).arrayBuffer());
  await expect(packed(bytes.slice(0, -4))).rejects.toThrow('format');
  await expect(readCreditFile(new File(['x'], 'bank.xls'), today)).rejects.toThrow('format');
  await expect(packed(new Uint8Array(5 * 1024 * 1024 + 1))).rejects.toThrow('size');
});
