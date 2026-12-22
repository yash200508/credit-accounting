import { decimal, scaled, stationPhone } from './data';
export type Row = Record<string, string>;
export type Book = {
  cover: Row;
  accounts: { profile: Row; history: Row[] }[];
  suppliers: Row[];
  pumps: Row[];
  archive: Row[];
};
export type Check = {
  legacyId: number;
  principal: number;
  interest: number;
  rateBps?: number;
  matched: boolean;
};
export type Review = {
  matched: boolean;
  checks: Check[];
  review?: string;
  existing?: boolean;
};
const creditKinds = ['CREDIT', 'PAYMENT', 'INTEREST', 'INTEREST_PAYMENT', 'RATE'];
const archivedKinds = ['SALE', 'DELIVERY', 'EXPENSE', 'SUPPLIER_PAYMENT', 'OTHER'];
export const blank = (cutover: string): Book => ({
  cover: { cutover, bookRef: '', cashPaise: '0', bankPaise: '0' },
  accounts: [],
  suppliers: [],
  pumps: [],
  archive: [],
});
export function newProfile(id: number): Book['accounts'][number] {
  return {
    profile: {
      legacyId: String(id),
      name: '',
      phone: '',
      bookRef: '',
      limitPaise: '',
      rateBps: '0',
      dueDays: '30',
      graceDays: '0',
      mode: 'recorded',
      principalPaise: '',
      interestPaise: '',
    },
    history: [] as Row[],
  };
}
export function sample(cutover: string): Book {
  const past = (n: number) => new Date(Date.parse(cutover) - n * 86400000).toISOString().slice(0, 10);
  return {
    cover: {
      cutover,
      bookRef: 'Day book · 1',
      cashPaise: '5000',
      bankPaise: '23000',
    },
    accounts: [
      {
        profile: {
          ...newProfile(1).profile,
          name: 'Sample Transport',
          bookRef: 'A · 24',
          limitPaise: '25000',
          rateBps: '18.25',
          mode: 'calculate',
          principalPaise: '8000',
          interestPaise: '45',
        },
        history: [
          { day: past(10), kind: 'CREDIT', ref: 'A24-1', paise: '10000' },
          { day: past(5), kind: 'PAYMENT', ref: 'A24-2', paise: '2000' },
        ],
      },
    ],
    pumps: [
      {
        name: 'Petrol',
        nozzle: 'P1',
        ratePaise: '106',
        stockMl: '3400',
        meterMl: '24320',
        capacityMl: '10000',
        costPaise: '306000',
      },
    ],
    suppliers: [{ name: 'Sample depot', ref: 'S-4', paise: '12000' }],
    archive: [{ day: past(1), kind: 'EXPENSE', ref: 'Day book 1 · Cash', paise: '200' }],
  };
}
export function date(v: string) {
  if (
    !/^\d{4}-\d\d-\d\d$/.test(v) ||
    v < '1900-01-01' ||
    !Number.isFinite(Date.parse(v)) ||
    new Date(v).toISOString().slice(0, 10) !== v
  )
    throw Error('DAY');
  return Date.parse(v) / 86400000;
}
function digits(k: string) {
  return k.endsWith('Ml') ? 3 : k.endsWith('Paise') || k === 'paise' || k === 'rateBps' ? 2 : 0;
}
const numeric = (k: string) =>
  k.endsWith('Ml') ||
  k.endsWith('Paise') ||
  ['legacyId', 'dueDays', 'graceDays', 'rateBps', 'paise'].includes(k);
function inputRow(data: unknown): Row {
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error('INPUT');
  return Object.fromEntries(
    Object.entries(data).map(([key, val]) => {
      if (numeric(key) && Number.isSafeInteger(val)) return [key, decimal(val, digits(key))];
      if (typeof val === 'string' && !numeric(key)) return [key, val];
      throw Error('INPUT');
    }),
  );
}
function rows(v: unknown): unknown[] {
  if (!Array.isArray(v)) throw Error('INPUT');
  return v;
}
export function loadBook(data: unknown): Book {
  if (!data || typeof data !== 'object' || Array.isArray(data)) throw Error('INPUT');
  const d = data as Record<string, unknown>;
  if (d.format === 'bunkwise-paper-draft-v1') {
    const draft = d.book as Book;
    const raw = (o: Row) => {
      if (
        !o ||
        typeof o !== 'object' ||
        Array.isArray(o) ||
        !Object.values(o).every((x) => typeof x === 'string')
      )
        throw Error('INPUT');
    };
    raw(draft.cover);
    draft.accounts.forEach((a) => {
      raw(a.profile);
      a.history.forEach(raw);
    });
    [draft.pumps, draft.archive, draft.suppliers].forEach((arr) => arr.forEach(raw));
    return draft;
  }
  const accounts = rows(d.accounts).map((v) => {
    const { history, ...profile } = v as Record<string, unknown>;
    return { profile: inputRow(profile), history: rows(history).map(inputRow) };
  });
  return {
    cover: inputRow({
      bookRef: d.bookRef,
      cutover: d.cutover,
      cashPaise: d.cashPaise ?? 0,
      bankPaise: d.bankPaise ?? 0,
    }),
    accounts,
    suppliers: rows(d.suppliers ?? []).map(inputRow),
    pumps: rows(d.pumps ?? []).map(inputRow),
    archive: rows(d.archive ?? []).map(inputRow),
  };
}
function required(r: Row, k: string, max = 120) {
  const value = (r[k] || '').trim();
  if (!value || value.length > max || /[\x00-\x1f]/.test(value)) throw Error('INPUT');
  return value;
}
function number(r: Row, k: string, max = 100000000000) {
  const n = scaled(r[k] || '', digits(k));
  if (n == null || n > max) throw Error('AMOUNT');
  return n;
}
function movement(r: Row, cutoff: number, archive = false, waivers = false) {
  const kind = required(r, 'kind');
  const day = required(r, 'day');
  if (date(day) >= cutoff) throw Error('DAY');
  const paise = number(r, 'paise');
  if (
    (!(archive ? archivedKinds : creditKinds).includes(kind) && !(waivers && kind === 'WAIVER')) ||
    (!archive && kind !== 'RATE' && paise === 0) ||
    (kind === 'RATE' && paise > 10000)
  )
    throw Error('ENTRY');
  return { kind, day, paise, ref: required(r, 'ref', archive ? 200 : 120) };
}
function movements(entries: Row[], cutoff: number, archive = false, waivers = false) {
  const result = entries.map((r) => movement(r, cutoff, archive, waivers));
  const keys = result.map(({ day, kind, ref }) => JSON.stringify([day, kind, ref]));
  if (new Set(keys).size !== keys.length) throw Error('REPEATED_LINE');
  return result;
}
function unique(keys: string[]) {
  if (new Set(keys).size !== keys.length) throw Error('DUPLICATE');
}
export function normalize(book: Book, waivers = false) {
  const cutoff = date(book.cover.cutover);
  const accounts = book.accounts.map(({ profile: r, history }) => {
    const phone = r.phone ? stationPhone(r.phone) : '';
    const mode = r.mode,
      legacyId = number(r, 'legacyId', 999999999);
    if (phone === null || !legacyId || !['recorded', 'calculate'].includes(mode) || history.length > 10000)
      throw Error('ACCOUNT');
    return {
      legacyId,
      name: required(r, 'name', 100),
      phone,
      bookRef: required(r, 'bookRef'),
      mode,
      limitPaise: number(r, 'limitPaise'),
      principalPaise: number(r, 'principalPaise'),
      interestPaise: number(r, 'interestPaise'),
      rateBps: number(r, 'rateBps', 10000),
      dueDays: number(r, 'dueDays', 3650),
      graceDays: number(r, 'graceDays', 3650),
      history: movements(history, cutoff, false, waivers),
    };
  });
  const pumps = book.pumps.map((r) => {
    const capacityMl = number(r, 'capacityMl', 10000000000),
      stockMl = number(r, 'stockMl', 10000000000),
      ratePaise = number(r, 'ratePaise', 1000000);
    if (!ratePaise || !capacityMl || stockMl > capacityMl) throw Error('PUMP');
    return {
      name: required(r, 'name', 100),
      nozzle: required(r, 'nozzle', 40).toUpperCase(),
      capacityMl,
      stockMl,
      ratePaise,
      costPaise: number(r, 'costPaise'),
      meterMl: number(r, 'meterMl', 9999999999999),
    };
  });
  const suppliers = book.suppliers.map((r) => ({
    name: required(r, 'name', 100),
    ref: required(r, 'ref'),
    paise: number(r, 'paise'),
  }));
  if (suppliers.some((r) => !r.paise)) throw Error('AMOUNT');
  unique(accounts.map((a) => a.phone).filter(Boolean));
  unique(accounts.map((a) => String(a.legacyId)));
  unique(pumps.map((p) => p.nozzle));
  unique(suppliers.map((r) => r.name.toLowerCase()));
  const result = {
    cutover: book.cover.cutover,
    bookRef: required(book.cover, 'bookRef'),
    cashPaise: number(book.cover, 'cashPaise'),
    bankPaise: number(book.cover, 'bankPaise'),
    accounts,
    pumps,
    suppliers,
    archive: movements(book.archive, cutoff, true),
  };
  if (!accounts.length && !pumps.length && !suppliers.length && !result.bankPaise && !result.cashPaise)
    throw Error('INPUT');
  if (new TextEncoder().encode(JSON.stringify(result)).length > 4400000) throw Error('SIZE');
  return result;
}
// A local preview keeps a draft on the owner's device. Only the server can post.
type AccountInput = ReturnType<typeof normalize>['accounts'][number] & {
  openingDay?: string;
  openingPrincipalPaise?: number;
  openingInterestPaise?: number;
};
export function preview(book: { cutover: string; accounts: AccountInput[] }): Review {
  const checks = book.accounts.map((a) => {
    const lots: { day: number; amount: number }[] = [];
    let previous = a.openingDay ? date(a.openingDay) : -25567,
      principal = a.openingPrincipalPaise ?? 0,
      interest = a.openingInterestPaise ?? 0,
      numerator = BigInt(0),
      rate = a.rateBps,
      charged = 0,
      first = 0;
    if (principal) lots.push({ day: previous, amount: principal });
    function through(stop: number) {
      if (stop < previous) throw Error('DAY');
      if (a.mode === 'calculate' && stop > previous) {
        for (let j = first; j < lots.length; j++) {
          const lot = lots[j];
          numerator +=
            BigInt(lot.amount) *
            BigInt(rate) *
            BigInt(Math.max(0, stop - Math.max(lot.day + a.graceDays, previous)));
        }
        const cumulative = Number((numerator + BigInt(1825000)) / BigInt(3650000));
        if (!Number.isSafeInteger(cumulative)) throw Error('AMOUNT');
        interest += cumulative - charged;
        charged = cumulative;
      }
      previous = stop;
    }
    for (const r of a.history) {
      through(date(r.day));
      if (r.kind === 'CREDIT') {
        lots.push({ day: previous, amount: r.paise });
        principal += r.paise;
      }
      if (r.kind === 'PAYMENT') {
        principal -= r.paise;
        let left = r.paise;
        if (principal < 0) throw Error('OVERPAYMENT');
        while (left) {
          const lot = lots[first];
          const applied = Math.min(lot.amount, left);
          lot.amount -= applied;
          left -= applied;
          if (!lot.amount) first++;
        }
      }
      if (r.kind === 'RATE') rate = r.paise;
      if (r.kind === 'INTEREST') {
        if (a.mode !== 'recorded') throw Error('DOUBLE');
        interest += r.paise;
      }
      if (r.kind === 'INTEREST_PAYMENT' || r.kind === 'WAIVER') {
        interest -= r.paise;
        if (interest < 0) throw Error('OVERPAYMENT');
      }
    }
    through(date(book.cutover));
    return {
      legacyId: a.legacyId,
      principal,
      interest,
      rateBps: rate,
      matched: principal === a.principalPaise && interest === a.interestPaise && principal <= a.limitPaise,
    };
  });
  return { checks, matched: checks.every((c) => c.matched) };
}
