import { test, expect } from 'bun:test';
import { loadBook, normalize, preview, sample } from '../app/paper';
import { Demo } from '../app/demo';

test('paper closing principal and simple interest agree through the previous evening', () => {
  const book = sample('2026-06-30');
  const clean = normalize(book);
  expect(normalize(loadBook(clean))).toEqual(clean);
  expect(preview(clean).checks[0]).toMatchObject({ principal: 800000, interest: 4500, matched: true });
  const a = book.accounts[0];
  a.profile.graceDays = '1';
  expect(preview(normalize(book)).checks[0]).toMatchObject({ interest: 4000, matched: false });
  a.history.push({ day: '2026-06-26', kind: 'INTEREST', paise: '30', ref: 'A-12' });
  expect(() => preview(normalize(book))).toThrow('DOUBLE');
  a.profile.mode = 'recorded';
  a.profile.interestPaise = '23';
  a.history.push({ day: '2026-06-27', kind: 'INTEREST_PAYMENT', paise: '7', ref: 'A-13' });
  expect(preview(normalize(book)).checks[0]).toMatchObject({ interest: 2300, matched: true });
});
test('historical rate changes, fractional paise, missing mobile, invalid dates and duplicate accounts', () => {
  const book = sample('2026-06-30'),
    a = book.accounts[0];
  a.profile.phone = '';
  a.history.push({ day: '2026-06-25', kind: 'RATE', paise: '36.5', ref: 'New terms' });
  expect(preview(normalize(book)).checks[0].interest).toBe(6500);
  book.accounts.push(a);
  expect(() => normalize(book)).toThrow('DUPLICATE');
  book.accounts.pop();
  a.history[0].day = '2026-02-31';
  expect(() => normalize(book)).toThrow('DAY');
  a.history[0].day = '2026-06-21';
  a.history[1].paise = '10000.01';
  expect(() => preview(normalize(book))).toThrow('OVERPAYMENT');
});
test('repeated page lines are rejected, while a split receipt shares its reference', () => {
  const book = sample('2026-06-30');
  const history = book.accounts[0].history;
  history.push({ ...history[1], ref: '  ' + history[1].ref, paise: '1' });
  expect(() => normalize(book)).toThrow('REPEATED_LINE');
  history[2].kind = 'INTEREST_PAYMENT';
  expect(normalize(book).accounts[0].history).toHaveLength(3);
  book.archive.push({ ...book.archive[0] });
  expect(() => normalize(book)).toThrow('REPEATED_LINE');
});
test('credit policy blocks new fuel only, blank restores access', async () => {
  const d = new Demo('OWNER');
  const terms = {
    customerId: 'demo-kiran',
    limit: 5000000,
    dueDays: 10,
    graceDays: 0,
    rateBps: 1500,
    overdueReminders: false,
  };
  await d.call('terms', { ...terms, blockAfterDays: 3 });
  expect((await d.call('state')).customers[0]).toMatchObject({ daysLate: 4, overdueReminders: false });
  const request = { vehicle: 'AP 16 AB 5487', productId: 'D2', minutes: 60, amount: 50000 };
  d.role = 'CUSTOMER';
  await expect(d.call('preapprove', request)).rejects.toThrow('OVERDUE_BLOCKED');
  d.role = 'OWNER';
  await d.call('terms', { ...terms, blockAfterDays: null });
  d.role = 'CUSTOMER';
  expect((await d.call('preapprove', request)).id).toBeTruthy();
});
