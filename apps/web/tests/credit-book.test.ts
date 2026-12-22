import { describe, expect, test } from 'bun:test';
import {
  creditDraftVersion,
  normalizeCreditBook,
  practiceCreditBook,
  readCreditDraft,
} from '../app/credit-book';
import { preview } from '../app/paper';

const full = () => practiceCreditBook('2026-01-11');
function partial() {
  const book = full();
  const { profile, history } = book.accounts[0];
  Object.assign(profile, {
    scope: 'partial',
    openingDay: '2026-01-01',
    openingPrincipalPaise: '10000',
    openingInterestPaise: '200',
    interestPaise: '245',
  });
  history.shift();
  return book;
}
const review = (book: ReturnType<typeof full>) => preview(normalizeCreditBook(book));

describe('customer-only transfers', () => {
  test('names with addresses can be imported without a paper account number', () => {
    const book = full();
    const a = book.accounts[0];
    expect(normalizeCreditBook(book).accounts[0]).toMatchObject({
      autoId: true,
      address: 'Sample Road 1',
      phone: '',
    });
    a.profile.address = '  ';
    expect(() => review(book)).toThrow('IDENTITY');
    a.profile.address = 'Test Road';
    const b = structuredClone(a);
    Object.assign(b.profile, { legacyId: '2', address: 'test   road' });
    book.accounts.push(b);
    expect(() => review(book)).toThrow('DUPLICATE');
    b.profile.address = 'Other Road';
    expect(review(book).checks).toHaveLength(2);
  });
  test('only customer data is sent and unpaid interest never compounds', () => {
    const book = partial();
    expect(Object.keys(normalizeCreditBook(book)).sort()).toEqual(['accounts', 'bookRef', 'cutover']);
    expect(review(full()).checks[0]).toMatchObject({ principal: 800000, interest: 4500, matched: true });
    expect(review(book).checks[0]).toMatchObject({ principal: 800000, interest: 24500, matched: true });
    book.accounts[0].profile.graceDays = '2';
    expect(review(book).checks[0]).toMatchObject({ interest: 23500, matched: false });
  });
  test('split payment, waiver and written charges stay separate from principal', () => {
    const book = partial();
    const { profile, history } = book.accounts[0];
    Object.assign(profile, { mode: 'recorded', interestPaise: '155' });
    history.push(
      { ...history[0], kind: 'INTEREST_PAYMENT', paise: '50' },
      { day: '2026-01-07', kind: 'INTEREST', paise: '10', ref: 'p. 8' },
      { day: '2026-01-07', kind: 'WAIVER', paise: '5', ref: 'p. 9' },
      { day: '2026-01-08', kind: 'RATE', paise: '12.25', ref: 'p. 10' },
    );
    expect(review(book).checks[0]).toMatchObject({
      principal: 800000,
      interest: 15500,
      rateBps: 1225,
      matched: true,
    });
    profile.mode = 'calculate';
    expect(() => review(book)).toThrow('DOUBLE');
    profile.mode = 'recorded';
    history[3].paise = '160.01';
    expect(() => review(book)).toThrow('OVERPAYMENT');
  });
  test('opening only requires recorded values and independently checked totals', () => {
    const book = partial(),
      a = book.accounts[0];
    Object.assign(a.profile, { scope: 'opening', mode: 'recorded' });
    expect(() => review(book)).toThrow('SCOPE');
    a.history = [];
    expect(review(book).matched).toBe(false);
    Object.assign(a.profile, { principalPaise: '10000', interestPaise: '200' });
    expect(review(book).matched).toBe(true);
    a.profile.mode = 'calculate';
    expect(() => review(book)).toThrow('SCOPE');
  });
  test('bad dates, repeated payments, and overpayments cannot pass', () => {
    const book = partial(),
      a = book.accounts[0],
      row = a.history[0];
    a.profile.openingDay = '2026-01-07';
    expect(() => review(book)).toThrow('OPENING_DAY');
    a.profile.openingDay = '2026-01-01';
    row.day = book.cover.cutover;
    expect(() => review(book)).toThrow('DAY');
    row.day = '2026-01-01';
    a.history.push({ ...row });
    expect(() => review(book)).toThrow('REPEATED_LINE');
    a.history.pop();
    row.paise = '10000.01';
    expect(() => review(book)).toThrow('OVERPAYMENT');
  });
  test('draft belongs to its station and refuses operational records', () => {
    const book = full(),
      draft = { format: creditDraftVersion, book, station: 'A', practice: true };
    expect(readCreditDraft(draft, 'A').practice).toBe(true);
    expect(() => readCreditDraft(draft, 'B')).toThrow('DRAFT');
    book.cover.cashPaise = '0.01';
    expect(() => readCreditDraft(draft, 'A')).toThrow('CUSTOMERS_ONLY');
    book.cover.cashPaise = '0';
    book.pumps.push({ name: 'P1' });
    expect(() => review(book)).toThrow('CUSTOMERS_ONLY');
  });
  test('one entry per account and at most 1000 customers', () => {
    const book = full();
    book.accounts[0].profile.customerId = 'a1234567-1234-1234-1234-123456789012';
    const second = structuredClone(book.accounts[0]);
    second.profile.legacyId = '2';
    book.accounts.push(second);
    expect(() => review(book)).toThrow('DUPLICATE');
    book.accounts = Array(1001).fill(second);
    expect(() => review(book)).toThrow('ACCOUNTS');
  });
});
