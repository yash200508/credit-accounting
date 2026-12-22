import { inflateSync, ZipPassThrough, zipSync } from 'fflate';
import { SaxesParser } from 'saxes';
import { scaled, stationPhone } from './data';
import { blank, newProfile, type Book } from './paper';

// One plain table for both formats. The first line for an account holds its
// terms and paper totals. Later lines repeat the identity and movement.
const columns = [
  'name',
  'mobile',
  'address',
  'book_ref',
  'limit_rs',
  'due_days',
  'grace_days',
  'annual_percent',
  'mode',
  'closing_principal_rs',
  'closing_interest_rs',
  'scope',
  'opening_date',
  'opening_principal_rs',
  'opening_interest_rs',
  'date',
  'kind',
  'amount_rs',
  'rate_percent',
  'reference',
] as const;
const previousColumns = ['account_no', 'name', 'mobile', ...columns.slice(3)];
const controls = columns.indexOf('date');
const maxRows = 10001; // plus the header
const patterns = {
  accounts: [
    'Split the file into groups of up to 1,000 customers. Keep each customer together.',
    'ఒక ఫైల్‌లో 1,000 ఖాతాల వరకు ఉంచండి. ఒక్కో ఖాతా వివరాలు కలిపి ఉంచండి.',
  ],
  size: [
    'Use a file up to 5 MB and 10,000 rows. Remove unused sheets and formatting.',
    '5 MB, 10,000 వరుసల లోపు ఫైల్ వాడండి. ఖాళీ షీట్లు, అనవసర ఫార్మాటింగ్ తొలగించండి.',
  ],
  format: [
    'Choose an unprotected .xlsx file or UTF-8 .csv saved from the template.',
    'నమూనాతో తయారు చేసిన పాస్‌వర్డ్ లేని .xlsx లేదా UTF-8 .csv ఫైల్ ఎంచుకోండి.',
  ],
  cells: [
    'Use one visible sheet with plain values. Remove formulas, macros, hidden rows and merged cells.',
    'ఒక షీటులో విలువలు మాత్రమే ఉంచండి. ఫార్ములాలు, మాక్రోలు, దాచిన వరుసలు, కలిపిన గడులు తొలగించండి.',
  ],
  columns: [
    'Check the template headers, column order and CSV quotes. Keep blank columns.',
    'నమూనా శీర్షికలు, వరుస క్రమం, CSV కొటేషన్ గుర్తులు చూడండి. ఖాళీ కాలమ్‌లు కూడా ఉంచండి.',
  ],
  account: [
    'Check name, mobile, address, book reference and terms. Enter each profile only once.',
    'పేరు, ఫోన్, చిరునామా, పేజీ, నిబంధనలు చూడండి. ఖాతా వివరాలు ఒక్కసారే ఇవ్వండి.',
  ],
  identity: [
    'Repeat the same name and mobile on every row. Without a mobile, repeat the name and full address.',
    'ప్రతి వరుసలో ఒకే పేరు, ఫోన్ ఇవ్వండి. ఫోన్ లేకపోతే పేరు, పూర్తి చిరునామా మళ్లీ ఇవ్వండి.',
  ],
  date: [
    'Use YYYY-MM-DD before handover. Keep entries in order from the opening date.',
    'ప్రారంభ తేదీ నుండి క్రమంగా, బదిలీకి ముందున్న తేదీలు YYYY-MM-DD రూపంలో ఇవ్వండి.',
  ],
  amount: [
    'Check limits, interest rates and rupees. Use plain nonnegative numbers with at most two decimals.',
    'పరిమితి, వడ్డీ శాతం, రూపాయలు చూడండి. సున్నా లేదా ధన సంఖ్యలను రెండు దశాంశాల వరకు ఇవ్వండి.',
  ],
  scope: [
    'Check full, opening or partial history and the opening fields. Use recorded interest for opening only.',
    'full, opening లేదా partial రకం, ప్రారంభ బకాయి వివరాలు చూడండి. opening కోసం recorded వాడండి.',
  ],
  entry: [
    'Check the entry type, amount or new rate, and reference. Calculated interest cannot include written charges.',
    'నమోదు రకం, మొత్తం లేదా కొత్త శాతం, రిఫరెన్స్ చూడండి. లెక్కించిన వడ్డీకి పుస్తక వడ్డీ మళ్లీ చేర్చవద్దు.',
  ],
  duplicate: [
    'This date, entry type and reference already exist for this account. Check the page and line.',
    'ఈ ఖాతాలో తేదీ, నమోదు రకం, రిఫరెన్స్ మళ్లీ వచ్చాయి. పేజీ, వరుస చూడండి.',
  ],
  missingProfile: [
    'Waiting for customer details with the same name and phone or address.',
    'అదే పేరు, ఫోన్ లేదా చిరునామాతో ఖాతాదారు వివరాలు ఇవ్వాలి.',
  ],
  missingEntries: [
    'Waiting for this customer’s transactions. Enter each one separately in the form.',
    'ఈ ఖాతాదారు లావాదేవీలు ఇవ్వాలి. ఫారమ్‌లో ఒక్కొక్కటి వేర్వేరుగా నమోదు చేయండి.',
  ],
  conflict: [
    'Conflicting customer details. Check the name, phone and address before approving.',
    'ఖాతాదారు వివరాలు సరిపోలడం లేదు. ఆమోదించే ముందు పేరు, ఫోన్, చిరునామా తనిఖీ చేయండి.',
  ],
};
type Issue = keyof typeof patterns;
export class UploadError extends Error {
  constructor(
    readonly code: Issue,
    readonly row = 0,
  ) {
    super(code);
  }
}
function check(ok: unknown, code: Issue, row?: number): asserts ok {
  if (!ok) throw new UploadError(code, row);
}
export function creditUploadError(error: unknown, t: (en: string, te: string) => string): string {
  const { code, row } = error instanceof UploadError ? error : new UploadError('format');
  const [en, te] = patterns[code];
  return (row ? t('Row ' + row + ' · ', 'వరుస ' + row + ' · ') : '') + t(en, te);
}
type Line = { row: number; values: string[] };
const decode = (bytes: Uint8Array) => new TextDecoder('utf-8', { fatal: true }).decode(bytes);
const encode = (text: string) => new TextEncoder().encode(text);

// Customer names and ledger references are single-line fields. Reject broken
// CSV quotes and extra separators instead of shifting a payment into a rate.
function csv(bytes: Uint8Array): Line[] {
  const lines = decode(bytes).split(/\r\n?|\n/, maxRows + 2);
  check(lines.length <= maxRows + 1, 'size');
  const result: Line[] = [];
  lines.forEach((line, i) => {
    if (!line.trim()) return;
    const row = i + 1,
      values: string[] = [];
    let pos = 0;
    while (pos <= line.length) {
      check(values.length < columns.length, 'columns', row);
      let value = '';
      if (line[pos] === '"') {
        pos++;
        while (true) {
          const end = line.indexOf('"', pos);
          check(end >= 0, 'columns', row);
          check(value.length + end - pos <= 256, 'cells', row);
          value += line.slice(pos, end);
          pos = end + 1;
          if (line[pos] !== '"') break;
          value += '"';
          pos++;
        }
        check(pos === line.length || line[pos] === ',', 'columns', row);
      } else {
        const comma = line.indexOf(',', pos);
        const end = comma < 0 ? line.length : comma;
        value = line.slice(pos, end);
        check(!value.includes('"'), 'columns', row);
        pos = end;
      }
      values.push(value.trim());
      pos++;
    }
    check(values.length === columns.length, 'columns', row);
    result.push({ row, values });
  });
  return result;
}

// Read just the required Open XML members. Limit both the compressed input
// and allocated output, and check CRCs before trusting financial fields.
// No file is written to disk or fetched from a workbook relationship.
function members(bytes: Uint8Array) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const u16 = (i: number) => view.getUint16(i, true);
  const u32 = (i: number) => view.getUint32(i, true);
  const files = new Map<string, string>();
  let eocd = bytes.length - 22;
  while (eocd >= Math.max(0, bytes.length - 65557) && u32(eocd) !== 0x06054b50) eocd--;
  check(eocd >= 0 && u32(eocd) === 0x06054b50 && !u32(eocd + 4), 'format');
  const count = u16(eocd + 10);
  let offset = u32(eocd + 16),
    total = 0;
  check(count <= 150 && offset + u32(eocd + 12) === eocd, 'size');
  for (let i = 0; i < count; i++) {
    check(u32(offset) === 0x02014b50 && !(u16(offset + 8) & 1), 'format');
    const method = u16(offset + 10),
      crc = u32(offset + 16),
      size = u32(offset + 20);
    const full = u32(offset + 24),
      length = u16(offset + 28),
      local = u32(offset + 42);
    const name = decode(bytes.subarray(offset + 46, offset + 46 + length));
    offset += 46 + length + u16(offset + 30) + u16(offset + 32);
    total += full;
    check(total <= 20 * 1024 ** 2 && size <= bytes.length, 'size');
    check(!/vbaProject|macrosheets|externalLinks|embeddings|activeX/i.test(name), 'cells');
    if (!/^xl\/(?:workbook|sharedStrings|worksheets\/sheet\d+)\.xml$/.test(name)) continue;
    check(!files.has(name) && u32(local) === 0x04034b50 && u16(local + 8) === method, 'format');
    const start = local + 30 + u16(local + 26) + u16(local + 28);
    check(decode(bytes.subarray(local + 30, local + 30 + u16(local + 26))) === name, 'format');
    check(start + size <= u32(eocd + 16) && (method === 0 || method === 8), 'format');
    const data = bytes.subarray(start, start + size);
    const value = method === 8 ? inflateSync(data, { out: new Uint8Array(full + 1) }) : data;
    const checksum = new ZipPassThrough(name);
    checksum.ondata = () => {};
    checksum.push(value, true);
    check(value.length === full && checksum.crc >>> 0 === crc, 'format');
    files.set(name, decode(value));
  }
  check(offset === eocd, 'format');
  return files;
}

function xml(
  source: string,
  open: (tag: string, attrs: Record<string, string>) => void,
  close?: (tag: string) => void,
  content?: (tag: string, text: string) => void,
) {
  const parser = new SaxesParser({ xmlns: false });
  const tags: string[] = [];
  parser.on('doctype', () => {
    throw new UploadError('cells');
  });
  parser.on('opentag', ({ name, attributes }) => {
    check(tags.length < 48, 'size');
    const local = name.split(':').pop()!;
    tags.push(local);
    open(local, attributes);
  });
  const append = (text: string) => content?.(tags[tags.length - 1], text);
  parser.on('text', append);
  parser.on('cdata', append);
  parser.on('closetag', () => close?.(tags.pop()!));
  parser.write(source).close();
}

function sheet(bytes: Uint8Array): Line[] {
  const files = members(bytes);
  const sheets = [...files.keys()].filter((path) => path.startsWith('xl/worksheets/'));
  const manifest = files.get('xl/workbook.xml');
  check(manifest && sheets.length === 1, 'cells');
  let count = 0,
    macDates = false;
  xml(manifest, (tag, a) => {
    if (tag === 'workbookPr') macDates = ['1', 'true'].includes(a.date1904);
    if (tag === 'sheet') {
      check(!a.state || a.state === 'visible', 'cells');
      count++;
    }
  });
  check(count === 1, 'cells');
  const strings: string[] = [];
  const shared = files.get('xl/sharedStrings.xml');
  if (shared) {
    let text = '';
    xml(
      shared,
      (tag) => {
        check(tag !== 'rPh', 'cells');
        if (tag === 'si') text = '';
      },
      (tag) => {
        if (tag === 'si') {
          check(strings.length < maxRows * columns.length && text.length <= 256, 'size');
          strings.push(text);
        }
      },
      (tag, part) => {
        if (tag === 't') text += part;
      },
    );
  }

  const result: Line[] = [];
  let row = 0,
    col = -1,
    type = '',
    value = '',
    active = false,
    inRow = false,
    values: string[] = [];
  xml(
    files.get(sheets[0])!,
    (tag, a) => {
      check(
        !['f', 'mergeCell', 'rPh', 'formula'].includes(tag) && !['1', 'true'].includes(a.hidden),
        'cells',
        row,
      );
      if (tag === 'row') {
        const index = Number(a.r);
        check(Number.isSafeInteger(index) && index > row && index <= maxRows, 'columns', row);
        check(!inRow, 'cells', row);
        inRow = true;
        row = index;
        col = -1;
        values = Array(columns.length).fill('');
      }
      if (tag === 'c') {
        const loc = /^([A-T])([1-9]\d*)$/.exec(a.r);
        check(
          inRow && !active && loc && Number(loc[2]) === row && loc[1].charCodeAt(0) - 65 > col,
          'columns',
          row,
        );
        col = loc[1].charCodeAt(0) - 65;
        type = a.t || 'n';
        check(['n', 'd', 's', 'inlineStr'].includes(type), 'cells', row);
        active = true;
        value = '';
      }
    },
    (tag) => {
      if (tag === 'c') {
        if (type === 's') {
          check(/^\d+$/.test(value) && Number(value) < strings.length, 'format', row);
          value = strings[Number(value)];
        }
        if (value && (columns[col] === 'date' || columns[col] === 'opening_date')) {
          if (type === 'n') {
            const serial = Number(value);
            check(
              Number.isInteger(serial) && serial >= 0 && serial <= 2958465 && (macDates || serial !== 60),
              'date',
              row,
            );
            // Excel's 1900 date system includes a fictitious February 29.
            const base = macDates ? Date.UTC(1904, 0, 1) : Date.UTC(1899, 11, serial < 60 ? 31 : 30);
            value = new Date(base + serial * 86400000).toISOString().slice(0, 10);
          }
          if (type === 'd') value = value.replace(/T00:00:00(?:\.0+)?Z?$/, '');
        }
        values[col] = value.trim();
        active = false;
      }
      if (tag === 'row') {
        inRow = false;
        result.push({ row, values });
      }
    },
    (tag, part) => {
      if (active && (tag === 'v' || tag === 't')) {
        value += part;
        check(value.length <= 256, 'size', row);
      }
    },
  );
  return result;
}

function amount(value: string, row: number, max = 100000000000, digits = 2) {
  const n = scaled(value, digits);
  check(n !== null && n <= max, 'amount', row);
  return value;
}
function date(value: string, cutover: string, row: number) {
  check(
    /^\d{4}-\d{2}-\d{2}$/.test(value) &&
      value >= '1900-01-01' &&
      value < cutover &&
      Number.isFinite(Date.parse(value)) &&
      new Date(value).toISOString().slice(0, 10) === value,
    'date',
    row,
  );
  return value;
}

export function importPhone(mobile: string) {
  const raw = mobile.replace(/[ ()-]/g, '');
  return mobile ? stationPhone(/^91\d{10}$/.test(raw) ? '+' + raw : mobile) : '';
}

function parse(lines: Line[], cutover: string, source: string): Book {
  const header = lines.shift();
  const numbered = header?.values[0] === 'account_no';
  const expected = numbered ? previousColumns : columns;
  check(header && expected.every((col, i) => header.values[i] === col), 'columns', header?.row);
  const book = blank(cutover);
  book.cover.bookRef =
    source
      .replace(/\.(xlsx|csv)$/i, '')
      .replace(/[\u0000-\u001f]/g, ' ')
      .trim()
      .slice(0, 120) || 'Credit book';
  const accounts = new Map<string, { account: Book['accounts'][number]; row: number }>();
  const byAddress = new Map<string, boolean>();
  const phones = new Set<string>(),
    seen = new Set<string>();
  for (const { row, values: v } of lines) {
    if (!v.some(Boolean)) continue;
    check(
      v.every((x) => x.length <= 256 && !/[\x00-\x1f\x7f]/.test(x) && !/^[=@]/.test(x)),
      'cells',
      row,
    );
    const [name, mobile, address] = numbered ? [v[1], v[2], ''] : v;
    const [
      bookRef,
      limit,
      due,
      grace,
      rate,
      mode,
      principal,
      interest,
      scope,
      start,
      op,
      oi,
      day,
      kind,
      paid,
      newRate,
      ref,
    ] = v.slice(3);
    const phone = importPhone(mobile);
    check(phone !== null, 'account', row);
    if (numbered) check(/^[1-9]\d{0,8}$/.test(v[0]), 'account', row);
    else check(name && (phone || address) && address.length <= 240, 'identity', row);
    // Never infer a customer from row order or from their name alone.
    const id = numbered ? v[0] : phone || JSON.stringify([name, address]);
    if (v.slice(numbered ? 1 : 3, controls).some(Boolean)) {
      check(
        !accounts.has(id) &&
          name &&
          bookRef &&
          name.length <= 100 &&
          bookRef.length <= 120 &&
          ['recorded', 'calculate'].includes(mode),
        'account',
        row,
      );
      check(!phone || !phones.has(phone), 'account', row);
      if (phone) phones.add(phone);
      if (address) {
        const key = JSON.stringify([name, address].map((v) => v.replace(/\s+/g, ' ').toLowerCase()));
        check(!byAddress.has(key) || (phone && byAddress.get(key)), 'identity', row);
        byAddress.set(key, !!phone);
      }
      const account: Book['accounts'][number] = newProfile(numbered ? Number(id) : book.accounts.length + 1);
      account.profile = {
        ...account.profile,
        autoId: numbered ? 'false' : 'true',
        address,
        name,
        phone,
        bookRef,
        mode,
        scope,
        limitPaise: amount(limit, row),
        dueDays: amount(due, row, 3650, 0),
        graceDays: amount(grace, row, 3650, 0),
        rateBps: amount(rate, row, 10000),
        principalPaise: amount(principal, row),
        interestPaise: amount(interest, row),
      };
      if (scope === 'full') check(!start && !op && !oi, 'scope', row);
      else {
        check(scope === 'partial' || (scope === 'opening' && mode === 'recorded'), 'scope', row);
        account.profile.openingDay = date(start, cutover, row);
        account.profile.openingPrincipalPaise = amount(op, row);
        account.profile.openingInterestPaise = amount(oi, row);
      }
      accounts.set(id, { account, row });
      book.accounts.push(account);
    }
    const item = accounts.get(id);
    check(item, numbered ? 'account' : 'identity', row);
    if (!numbered) {
      const customer = item.account.profile;
      check(name === customer.name && (!address || address === customer.address), 'identity', row);
    }
    if (!v.slice(controls).some(Boolean)) {
      check(item.row === row, 'entry', row);
      continue;
    }
    const { profile, history } = item.account;
    check(profile.scope !== 'opening', 'scope', row);
    date(day, cutover, row);
    check(day >= (history.at(-1)?.day || profile.openingDay || ''), 'date', row);
    check(
      ref &&
        ref.length <= 120 &&
        ['CREDIT', 'PAYMENT', 'INTEREST', 'INTEREST_PAYMENT', 'WAIVER', 'RATE'].includes(kind) &&
        (kind !== 'INTEREST' || profile.mode === 'recorded'),
      'entry',
      row,
    );
    const key = JSON.stringify([id, day, kind, ref]);
    check(!seen.has(key), 'duplicate', row);
    seen.add(key);
    const isRate = kind === 'RATE';
    check(isRate ? !paid : !newRate, 'entry', row);
    const paise = isRate ? amount(newRate, row, 10000) : amount(paid, row);
    check(isRate || Number(paise) > 0, 'amount', row);
    history.push({ day, kind, ref, paise });
  }
  check(accounts.size, 'account');
  check(accounts.size <= 1000, 'accounts');
  for (const { account, row } of accounts.values()) {
    check(account.profile.scope === 'opening' || account.history.length > 0, 'scope', row);
  }
  return book;
}

// Form submissions arrive separately. Preserve their sheet row numbers so that
// validation errors point to the original response even if details came last.
export function readSheetAccount(rows: { row: number; cells: string[] }[], cutover: string): Book {
  check(rows.length && rows.length < maxRows, 'size');
  const lines = rows.map(({ row, cells }) => {
    check(cells.length === columns.length && cells.every((v) => typeof v === 'string'), 'columns', row);
    const values = cells.map((value) => value.trim());
    check(values[0] && (values[1] || values[2]), 'identity', row);
    return { row, values };
  });
  const profiles = lines.filter(({ values }) => values.slice(3, controls).some(Boolean));
  check(profiles.length, 'missingProfile', lines[0].row);
  check(profiles.length === 1, 'conflict', profiles[1]?.row);
  const profile = profiles[0];
  const history = lines.filter((line) => line !== profile);
  if (['full', 'partial'].includes(profile.values[columns.indexOf('scope')]))
    check(history.length || profile.values.slice(controls).some(Boolean), 'missingEntries', profile.row);
  return parse(
    [{ row: 1, values: [...columns] }, profile, ...history],
    cutover,
    'Google Forms rows ' + lines[0].row + '-' + lines.at(-1)!.row,
  );
}

export async function readCreditFile(file: File, cutover: string): Promise<Book> {
  check(file.size && file.size <= 5 * 1024 ** 2, 'size');
  check(/\.(xlsx|csv)$/i.test(file.name), 'format');
  try {
    const bytes = new Uint8Array(await file.arrayBuffer());
    return parse(/\.csv$/i.test(file.name) ? csv(bytes) : sheet(bytes), cutover, file.name);
  } catch (e) {
    if (e instanceof UploadError) throw e;
    throw new UploadError('format');
  }
}

// All template cells are text. Account identifiers, phone prefixes and ISO
// dates survive spreadsheet edits and can be read in Telugu or English.
function workbook(rows: string[][]): Blob {
  const ns = 'http://schemas.openxmlformats.org/';
  const xmlns = ns + 'spreadsheetml/2006/main';
  const rel = ns + 'officeDocument/2006/relationships';
  const content = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
  const parts: Record<string, Uint8Array> = {};
  const put = (name: string, body: string) => {
    parts[name] = encode('<?xml version="1.0" encoding="UTF-8"?>' + body);
  };
  put(
    '[Content_Types].xml',
    `<Types xmlns="${ns}package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Override PartName="/xl/workbook.xml" ContentType="${content}sheet.main+xml"/>
<Override PartName="/xl/worksheets/sheet1.xml" ContentType="${content}worksheet+xml"/>
<Override PartName="/xl/styles.xml" ContentType="${content}styles+xml"/></Types>`,
  );
  put(
    '_rels/.rels',
    `<Relationships xmlns="${ns}package/2006/relationships"><Relationship Id="rId1" Type="${rel}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
  );
  put(
    'xl/workbook.xml',
    `<workbook xmlns="${xmlns}" xmlns:r="${rel}"><sheets><sheet name="Customer credit" sheetId="1" r:id="rId1"/></sheets></workbook>`,
  );
  put(
    'xl/_rels/workbook.xml.rels',
    `<Relationships xmlns="${ns}package/2006/relationships">
<Relationship Id="rId1" Type="${rel}/worksheet" Target="worksheets/sheet1.xml"/>
<Relationship Id="rId2" Type="${rel}/styles" Target="styles.xml"/></Relationships>`,
  );
  put(
    'xl/styles.xml',
    `<styleSheet xmlns="${xmlns}">
<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><color rgb="FFFFFFFF"/><sz val="11"/><name val="Calibri"/></font></fonts>
<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF164C60"/></patternFill></fill></fills>
<borders count="1"><border/></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="49" fontId="1" fillId="2" borderId="0" xfId="0" applyFill="1" applyFont="1"/></cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`,
  );
  const cols = columns
    .map(
      (name, i) =>
        `<col min="${i + 1}" max="${i + 1}" width="${[0, 2, 3, 19].includes(i) ? 26 : Math.max(15, name.length + 4)}" style="1" customWidth="1"/>`,
    )
    .join('');
  const records = rows
    .map(
      (row, i) =>
        `<row r="${i + 1}" ht="${i ? 21 : 28}" customHeight="1">` +
        row
          .map(
            (v, j) =>
              `<c r="${String.fromCharCode(65 + j)}${i + 1}" t="inlineStr" s="${i ? 1 : 2}"><is><t>${v}</t></is></c>`,
          )
          .join('') +
        '</row>',
    )
    .join('');
  put(
    'xl/worksheets/sheet1.xml',
    `<worksheet xmlns="${xmlns}"><sheetViews><sheetView workbookViewId="0"><pane xSplit="1" ySplit="1" topLeftCell="B2" activePane="bottomRight" state="frozen"/></sheetView></sheetViews>
<cols>${cols}</cols><sheetData>${records}</sheetData></worksheet>`,
  );
  return new Blob([new Uint8Array(zipSync(parts))], {
    type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  });
}

export function creditTemplate(format: 'xlsx' | 'csv', cutover: string): Blob {
  const past = (n: number) => new Date(Date.parse(cutover) - 86400000 * n).toISOString().slice(0, 10);
  const gaps = Array<string>(controls - 3).fill('');
  const rows = [
    [...columns],
    [
      'Sample Transport',
      '',
      'Sample Road 1',
      'Book A p1',
      '25000',
      '30',
      '0',
      '18.25',
      'calculate',
      '8000',
      '45',
      'full',
      '',
      '',
      '',
      past(10),
      'CREDIT',
      '10000',
      '',
      'A1-1',
    ],
    ['Sample Transport', '', 'Sample Road 1', ...gaps, past(5), 'PAYMENT', '2000', '', 'A1-2'],
    [
      'నమూనా రవాణా',
      '',
      'నమూనా వీధి 2',
      'Book B p4',
      '10000',
      '30',
      '5',
      '18',
      'recorded',
      '3000',
      '30',
      'opening',
      past(1),
      '3000',
      '30',
      '',
      '',
      '',
      '',
      '',
    ],
    [
      'Sample Haulage',
      '',
      'Sample Road 3',
      'Book C p2',
      '12000',
      '30',
      '5',
      '18',
      'recorded',
      '1500',
      '20',
      'partial',
      past(7),
      '2000',
      '25',
      past(4),
      'PAYMENT',
      '500',
      '',
      'C2-1',
    ],
    ['Sample Haulage', '', 'Sample Road 3', ...gaps, past(2), 'WAIVER', '5', '', 'C2-2'],
  ];
  if (format === 'xlsx') return workbook(rows);
  return new Blob(['\ufeff' + rows.map((r) => r.join(',')).join('\r\n') + '\r\n'], {
    type: 'text/csv;charset=utf-8',
  });
}
