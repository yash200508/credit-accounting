import { decimal, scaled, type Customer } from './data';
import { blank, date, loadBook, newProfile, normalize, sample, type Book, type Row } from './paper';

export type Scope = 'full' | 'opening' | 'partial';
export const creditDraftVersion = 'bunkwise-customer-draft-v1';

export function emptyCreditBook(day: string): Book {
  const book = blank(day);
  book.cover.bookRef = 'Customer register';
  book.accounts.push(creditProfile(1));
  return book;
}

export function creditProfile(id: number) {
  const account = newProfile(id);
  account.profile.scope = 'full';
  account.profile.autoId = 'true';
  account.profile.address = '';
  account.profile.interestPaise = '0';
  return account;
}

export function practiceCreditBook(day: string) {
  const book = emptyCreditBook(day);
  book.accounts = sample(day).accounts;
  Object.assign(book.accounts[0].profile, { scope: 'full', autoId: 'true', address: 'Sample Road 1' });
  return book;
}

export function chooseExisting(r: Row, customer?: Customer) {
  if (!customer) {
    delete r.customerId;
    r.name = '';
    r.phone = '';
    r.address = '';
    return;
  }
  Object.assign(r, {
    customerId: customer.id,
    name: customer.name,
    phone: customer.phone,
    address: customer.address || '',
    limitPaise: decimal(customer.limit),
    rateBps: decimal(customer.rateBps),
    dueDays: String(customer.dueDays),
    graceDays: String(customer.graceDays),
  });
}

// This draft has no place for operational transactions. Reject station files
// rather than silently losing their stock, cash, or supplier fields.
export function readCreditDraft(value: unknown, stationId: string) {
  const doc = value as {
    format?: string;
    station?: string;
    practice?: boolean;
    book?: unknown;
  };
  if (!doc || doc.format !== creditDraftVersion || doc.station !== stationId) throw Error('DRAFT');
  const book = loadBook({ format: 'bunkwise-paper-draft-v1', book: doc.book });
  checkCustomerOnly(book);
  if (book.accounts.some(({ profile }) => !['full', 'opening', 'partial'].includes(profile.scope)))
    throw Error('SCOPE');
  return { book, practice: doc.practice === true };
}

function checkCustomerOnly(book: Book) {
  if (book.accounts.length > 1000) throw Error('ACCOUNTS');
  if (
    !book.accounts.length ||
    book.archive.length ||
    book.pumps.length ||
    book.suppliers.length ||
    scaled(book.cover.cashPaise ?? '0') !== 0 ||
    scaled(book.cover.bankPaise ?? '0') !== 0
  )
    throw Error('CUSTOMERS_ONLY');
}

function openingAmount(value: string) {
  const n = scaled(value ?? '');
  if (n === null || n > 100000000000) throw Error('AMOUNT');
  return n;
}

// Convert rupees to paise exactly once. Only send transfer metadata and
// customer entries, never the source file or a station book payload.
export function normalizeCreditBook(book: Book) {
  checkCustomerOnly(book);
  const cutover = book.cover.cutover;
  const today = date(cutover);
  const ids = new Set<string>();
  const byAddress = new Map<string, boolean>();
  const fold = (value: string) => value.trim().replace(/\s+/g, ' ').toLowerCase();
  for (const { profile: r, history } of book.accounts) {
    if (!['full', 'opening', 'partial'].includes(r.scope)) throw Error('SCOPE');
    if (
      [
        r.name,
        r.bookRef,
        r.limitPaise,
        r.principalPaise,
        r.interestPaise,
        r.dueDays,
        r.graceDays,
        r.rateBps,
      ].some((v) => !v?.trim()) ||
      history.some((h) => !h.paise?.trim())
    )
      throw Error('INCOMPLETE');
    const address = r.address?.trim() ?? '';
    if (address.length > 500 || /[\x00-\x1f]/.test(address)) throw Error('ADDRESS');
    if (r.autoId === 'true' && !r.phone?.trim() && !address && !r.customerId) throw Error('IDENTITY');
    if (address) {
      const identity = JSON.stringify([fold(r.name), fold(address)]);
      const hasPhone = !!r.phone?.trim();
      if (byAddress.has(identity) && (!hasPhone || !byAddress.get(identity))) throw Error('DUPLICATE');
      byAddress.set(identity, hasPhone);
    }
    if (r.customerId) {
      if (!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(r.customerId)) throw Error('ACCOUNT');
      if (ids.has(r.customerId.toLowerCase())) throw Error('DUPLICATE');
      ids.add(r.customerId.toLowerCase());
    }
    if (r.scope === 'opening') {
      if (history.length || r.mode !== 'recorded') throw Error('SCOPE');
    } else if (!history.length) throw Error('HISTORY');
    if (r.scope !== 'full') {
      if (!r.openingDay || date(r.openingDay) >= today || history.some((h) => h.day < r.openingDay))
        throw Error('OPENING_DAY');
    } else if (r.openingDay || r.openingPrincipalPaise || r.openingInterestPaise) throw Error('SCOPE');
  }
  const normalized = normalize(book, true);
  const accounts = normalized.accounts.map((a, i) => {
    const r = book.accounts[i].profile;
    const opening =
      r.scope === 'full'
        ? {}
        : {
            openingDay: r.openingDay,
            openingPrincipalPaise: openingAmount(r.openingPrincipalPaise),
            openingInterestPaise: openingAmount(r.openingInterestPaise),
          };
    return {
      ...a,
      scope: r.scope,
      ...(r.autoId === 'true' ? { autoId: true } : {}),
      ...(r.address?.trim() ? { address: r.address.trim() } : {}),
      ...opening,
      ...(r.customerId ? { customerId: r.customerId } : {}),
    };
  });
  const result = { cutover, bookRef: normalized.bookRef, accounts };
  if (new TextEncoder().encode(JSON.stringify(result)).length > 4400000) throw Error('SIZE');
  return result;
}
