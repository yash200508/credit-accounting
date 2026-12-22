import { describe, expect, test } from 'bun:test';
import { decimal, expireRequests, litres, money, scaled, vehicleNumber, stationPhone } from '../app/data';
import { Demo } from '../app/demo';
import { message, passwordRejection, validNewPassword } from '../app/auth';
import { tr } from '../app/kit';

const time = Date.parse('2026-12-18T17:45:00+05:30');
function station() {
  return new Demo('OWNER', () => time);
}
test('sign-in and linking normalize phone numbers identically', () => {
  expect(stationPhone('98765 43210')).toBe('+919876543210');
  expect(stationPhone('+91 (98765) 43210')).toBe('+919876543210');
  expect(stationPhone('+1-202-555-0107')).toBe('+12025550107');
  for (const v of ['', '+012345678', '9876abc210', '12345', '1234567890123', '+919876543210#'])
    expect(stationPhone(v)).toBeNull();
});
test('only the owner can pause access, without orphaning an open shift', async () => {
  const demo = station();
  const params = { id: 'demo-MANAGER', active: false, key: 'pause-manager' };
  await expect(demo.call('set_access', { ...params, id: 'demo-ATTENDANT' })).rejects.toThrow('ACCESS_BUSY');
  demo.role = 'MANAGER';
  expect((await demo.call('state')).accessMembers).toBeUndefined();
  await expect(demo.call('set_access', params)).rejects.toThrow('FORBIDDEN');
  demo.role = 'OWNER';
  await demo.call('set_access', params);
  expect((await demo.call('state')).team?.some((p) => p.role === 'MANAGER')).toBe(false);
  demo.role = 'MANAGER';
  await expect(demo.call('state')).rejects.toThrow('NO_ACCESS');
  await expect(demo.call('sale', cash)).rejects.toThrow('NO_ACCESS');
  demo.role = 'OWNER';
  await demo.call('set_access', { id: params.id, active: true });
  await demo.call('set_access', params);
  demo.role = 'MANAGER';
  expect((await demo.call('state')).role).toBe('MANAGER');
});
const cash = { productId: 'P1', nozzle: 'P1', volume: 10000, amount: 106000, method: 'CASH' };
const credit = {
  productId: 'D2',
  nozzle: 'D2',
  vehicle: 'AP 16 AB 2486',
  volume: 50000,
  amount: 480000,
  method: 'CREDIT',
};
const initial = { id: 'demo-request' };

test('first access and recovery require 12 characters and all four character groups', () => {
  expect(validNewPassword('SampleOnly1!')).toBe(true);
  expect(validNewPassword('SampleOnly1_')).toBe(true);
  for (const invalid of [
    'SampleOne1!', // Eleven characters.
    'sampleonly1!',
    'SAMPLEONLY1!',
    'SampleOnlya!',
    'SampleOnly11',
    'SampleOnly1 ',
  ])
    expect(validNewPassword(invalid)).toBe(false);
  expect(passwordRejection('weak_password', tr('en'))).toContain('too weak');
  expect(passwordRejection('weak_password', tr('te'))).toContain('బలహీనంగా');
  expect(passwordRejection('same_password', tr('en'))).toContain('different');
  expect(passwordRejection('same_password', tr('te'))).toContain('భిన్నమైన');
});

describe('integer money and volume', () => {
  test('uses Indian digit groups, retaining every paise', () => {
    expect(money(18642000)).toBe('₹1,86,420');
    expect(money(18642001)).toBe('₹1,86,420.01');
    expect(money(10)).toBe('₹0.10');
    expect(money(-250)).toBe('−₹2.50');
    expect(litres(1894700)).toBe('1,894.7 L');
    expect(litres(52083)).toBe('52.083 L');
    expect(litres(null)).toBe('—');
    expect(money(undefined)).toBe('—');
  });
  test('exact text conversion across decimal boundaries', () => {
    for (const digits of [0, 2, 3])
      for (const value of [0, 1, 29, 100, 5019, 99_999_999_999, Number.MAX_SAFE_INTEGER]) {
        expect(scaled(decimal(value, digits), digits)).toBe(value);
      }
    for (const bad of ['1e2', '1.23.4', '+1', '-1', '0.009', '1.', '12a', '1,000', '', '90071992547409.92'])
      expect(scaled(bad)).toBeNull();
    expect(scaled(' 0.29 ')).toBe(29);
    expect(scaled('52.083', 3)).toBe(52083);
  });
});

describe('per-tab training simulation', () => {
  test('vehicle syntax is shared by requests and walk-in bills', async () => {
    const d = station();
    for (const plate of ['AP 16 AB 2486', 'ts9abc9876', 'AP12345', '24-bh-1234-a', '24 BH 1234 AA']) {
      expect(vehicleNumber(plate)).toBe(plate.toUpperCase());
    }
    expect(vehicleNumber('  ap  16--AB 2486  ')).toBe('AP  16--AB 2486');
    expect(vehicleNumber(' ', false)).toBe('');
    expect(vehicleNumber(' ')).toBeNull();
    await expect(d.call('request', { ...credit, token: d.driverToken, vehicle: '' })).rejects.toThrow(
      'BUNK_VEHICLE_INVALID',
    );
    for (const vehicle of [
      'X',
      '1234567',
      'AP-AB-2486',
      'AP 16 AB 248',
      '24 BH 1234',
      'AP-16-AB-2486-',
      '-AP16AB2486',
      'AP/16/AB/2486',
      'AP\t16AB2486',
      'AP 16 ß 2486',
      'AP' + ' '.repeat(30) + '16AB2486',
    ]) {
      expect(vehicleNumber(vehicle)).toBeNull();
      await expect(d.call('request', { ...credit, token: d.driverToken, vehicle })).rejects.toThrow(
        'BUNK_VEHICLE_INVALID',
      );
      await expect(d.call('sale', { ...cash, vehicle })).rejects.toThrow('BUNK_VEHICLE_INVALID');
    }
    await d.call('sale', { ...cash, vehicle: ' 24-bh-1234-a ' });
    expect((await d.call('state')).bills[0].vehicle).toBe('24-BH-1234-A');
  });

  test('pending status expires at the deadline, including on a stale decision', async () => {
    let now = time;
    const d = new Demo('CUSTOMER', () => now);
    const pending = await d.call('state');
    now = Date.parse(pending.requests[0].expires);
    expect(expireRequests(pending, now - 1)).toBe(pending);
    expect(expireRequests(pending, now).requests[0].status).toBe('EXPIRED');
    expect(pending.requests[0].status).toBe('PENDING');
    for (const approve of [true, false]) {
      await expect(d.call('decide', { ...initial, approve })).rejects.toThrow('REQUEST_EXPIRED');
    }
    const expired = await d.call('state');
    expect(expired.requests[0].status).toBe('EXPIRED');
    expect(expired.customers[0].available).toBe(3320000);
  });

  test('only owners can add employees, and only admins see the roster', async () => {
    const d = station();
    const staff = { role: 'ATTENDANT', name: 'Demo Employee', phone: '+12025550194' } as const;
    d.role = 'MANAGER';
    await expect(d.call('link', staff)).rejects.toThrow('FORBIDDEN');
    d.role = 'OWNER';
    const { id } = await d.call('link', staff);
    d.role = 'MANAGER';
    expect((await d.call('state')).team?.at(-1)).toEqual({
      id: String(id),
      name: staff.name,
      role: staff.role,
    });
    d.role = 'ATTENDANT';
    const { team, entries } = await d.call('state');
    expect(team).toBeUndefined();
    expect(entries.some((e) => e.mine && e.kind === 'CHECK_IN')).toBe(true);
  });
  test('reports and latest transactions agree before and after a sale', async () => {
    const d = station(),
      s = await d.call('state');
    expect(s.daily).toHaveLength(14);
    expect(s.daily?.at(-1)).toEqual({
      day: '2026-12-18',
      sales: 18642000,
      volume: 1894700,
      bills: 162,
      collections: 3480000,
      repayments: 12,
    });
    expect(s.customers).toHaveLength(38);
    expect(s.customers.reduce((sum, c) => sum + c.principal + c.interest, 0)).toBe(42850000);
    expect(s.bills.slice(0, 4).map((b) => b.amount)).toEqual([480000, 106000, 120000, 212000]);
    expect(new Set(s.bills.map((b) => b.id)).size).toBe(s.bills.length);
    expect((await d.call('state', { before: s.bills[0].at })).bills[0].id).toEqual('0161');
    s.customers[0].principal = 1;
    expect((await d.call('state')).customers[0].principal).toBe(1680000);
    await d.call('sale', cash);
    const posted = await d.call('state');
    expect(posted.daily?.at(-1)).toMatchObject({ sales: 18748000, volume: 1904700, bills: 163 });
    expect(posted.products[0].stock).toBe(3390000);
  });

  test('does not disclose balances or allow actions across roles', async () => {
    const d = station();
    await expect(d.call('state', { stationId: 'not-my-station' })).rejects.toThrow('NO_ACCESS');
    d.role = 'ATTENDANT';
    const s = await d.call('state');
    expect(s.customers).toHaveLength(0);
    expect(s.bills.every((b) => b.staff === s.name)).toBe(true);
    expect(s.daily).toBeUndefined();
    expect(s.suppliers).toBeUndefined();
    await expect(d.call('sale', cash)).rejects.toThrow('PRODUCT_UNAVAILABLE');
    await expect(d.call('customer', { name: 'test' })).rejects.toThrow('FORBIDDEN');
    await expect(d.call('decide', { ...initial, approve: true })).rejects.toThrow('FORBIDDEN');
    d.role = 'DRIVER';
    const driver = await d.call('state');
    expect(driver.bills.every((b) => b.driverId === driver.drivers[0].id)).toBe(true);
    expect(driver.customers.length + driver.entries.length + driver.shifts.length).toBe(0);
    expect(driver.products.every((p) => p.stock === null)).toBe(true);
    await expect(d.call('decide', { ...initial, approve: true })).rejects.toThrow('FORBIDDEN');
    await expect(d.call('lookup', { token: d.driverToken })).rejects.toThrow('FORBIDDEN');
    d.role = 'CUSTOMER';
    const customer = await d.call('state');
    expect(customer.customers).toHaveLength(1);
    expect(customer.entries.every((e) => e.reference === null)).toBe(true);
    await expect(d.call('sale', cash)).rejects.toThrow('FORBIDDEN');
  });

  test('rotates QR, reserves a single fill and only bills the actual amount', async () => {
    const d = station();
    d.role = 'DRIVER';
    const old = d.driverToken;
    const { token } = await d.call('issue_qr', { key: 'rotate' });
    expect(token).toMatch(/^[a-f0-9]{64}$/);
    await expect(d.call('issue_qr', { key: 'rotate' })).rejects.toThrow('ROTATE_QR');
    d.role = 'ATTENDANT';
    await expect(d.call('lookup', { token: old })).rejects.toThrow('QR_INVALID');
    const account = await d.call('lookup', { token });
    expect(account).toMatchObject({ name: 'Kiran Logistics', driver: 'Arjun Rao', available: 3320000 });
    const { id } = await d.call('request', { ...credit, token, amount: 500000 });
    await expect(d.call('start_fill', { id })).rejects.toThrow('REQUEST_UNAVAILABLE');
    d.role = 'CUSTOMER';
    await d.call('decide', { id, approve: true });
    expect((await d.call('state')).customers[0].available).toBe(2820000);
    d.role = 'OWNER';
    await d.call('price', { productId: 'D2', rate: 10100 });
    await expect(d.call('start_fill', { id })).rejects.toThrow('FORBIDDEN');
    d.role = 'ATTENDANT';
    await d.call('start_fill', { id });
    const bill = { ...credit, requestId: id, key: 'make-bill' };
    await expect(d.call('sale', { ...bill, amount: 500001 })).rejects.toThrow('APPROVAL_REQUIRED');
    await expect(d.call('sale', { ...bill, vehicle: 'AP 16 AB 2487' })).rejects.toThrow('APPROVAL_REQUIRED');
    await expect(d.call('sale', { ...bill, volume: 50010 })).rejects.toThrow('PRICE_OR_STOCK');
    const first = await d.call('sale', bill);
    expect(await d.call('sale', bill)).toEqual(first);
    await expect(d.call('sale', { ...bill, amount: 480001 })).rejects.toThrow('KEY_CONFLICT');
    await expect(d.call('sale', { ...bill, key: 'other' })).rejects.toThrow('APPROVAL_REQUIRED');
    d.role = 'CUSTOMER';
    const s = await d.call('state');
    expect(s.customers[0]).toMatchObject({ principal: 2160000, available: 2840000 });
    expect(s.bills[0]).toMatchObject({ approvedAmount: 500000, rate: 9600, amount: 480000, requestId: id });
  });

  test('approval expires five minutes after requesting and holds through dispensing', async () => {
    let now = time;
    const d = new Demo('CUSTOMER', () => now);
    await d.call('decide', { ...initial, approve: true });
    now += 272000;
    const s = await d.call('state');
    expect(s.requests[0].status).toBe('EXPIRED');
    expect(s.customers[0].available).toBe(3320000);
    d.role = 'ATTENDANT';
    await expect(d.call('start_fill', initial)).rejects.toThrow('REQUEST_EXPIRED');
    const { id } = await d.call('request', { ...credit, token: d.customerToken });
    d.role = 'CUSTOMER';
    await d.call('decide', { id, approve: true });
    d.role = 'ATTENDANT';
    await d.call('start_fill', { id });
    now += 301000;
    await expect(d.call('close_shift', { id: 'demo-shift', cash: 0, closing: 26000000 })).rejects.toThrow(
      'ACTIVE_FILL',
    );
    d.role = 'CUSTOMER';
    expect((await d.call('state')).customers[0].available).toBe(2840000);
    d.role = 'MANAGER';
    await expect(d.call('cancel_fill', { id })).rejects.toThrow('REASON_REQUIRED');
    await d.call('cancel_fill', { id, label: 'Pump not started' });
    d.role = 'CUSTOMER';
    expect((await d.call('state')).customers[0].available).toBe(3320000);
  });

  test('overpayment is rejected without touching balances, history, reference, or retry key', async () => {
    const d = station();
    const before = await d.call('state');
    const account = before.customers[0];
    const payment = {
      customerId: account.id,
      method: 'UPI',
      key: 'partial',
      reference: 'DEMO-RETRY',
      interest: 0,
    };
    for (const principal of [account.principal + 1, account.principal * 2]) {
      await expect(d.call('repay', { ...payment, principal })).rejects.toThrow('BUNK_OVERPAYMENT');
      expect(await d.call('state')).toEqual(before);
    }
    const partial = { ...payment, principal: 100075 };
    const recorded = await d.call('repay', partial);
    expect(await d.call('repay', partial)).toEqual(recorded);
    const after = await d.call('state');
    expect(after.entries).toHaveLength(before.entries.length + 1);
    expect(after.customers[0].principal).toBe(account.principal - partial.principal);
    const remainder = after.customers[0].principal;
    const second = { customerId: account.id, method: 'CASH', principal: remainder + 1 };
    await expect(d.call('repay', second)).rejects.toThrow('BUNK_OVERPAYMENT');
    expect(await d.call('state')).toEqual(after);
    await d.call('repay', { ...second, principal: remainder });
    expect((await d.call('state')).customers[0].principal).toBe(0);
    await expect(d.call('repay', { ...second, principal: 1 })).rejects.toThrow('BUNK_OVERPAYMENT');
  });

  test('connected repayment rejections have English and Telugu explanations', () => {
    for (const code of [
      'BUNK_OVERPAYMENT',
      'RPP_PRINCIPAL_EXCEEDS_DUE',
      'RPP_INTEREST_EXCEEDS_DUE',
      'RPP_NOTHING_DUE',
      'BUNK_SUPPLIER_OVERPAYMENT',
    ]) {
      const response = { message: code };
      expect(message(response, tr('en'), 1680001)).toContain('₹16,800.01');
      const te = message(response, tr('te'), 1680001);
      expect(te).toContain('₹16,800.01');
      expect(te).toContain('బకాయి');
      expect(te).not.toContain(code);
    }
    expect(message({ message: 'BUNK_INVALID_REPAYMENT' }, tr('en'))).toContain('positive payment');
  });

  test('digital references are shared by bills and repayments; failed attempts leave no traces', async () => {
    const d = station();
    const customerId = (await d.call('state')).customers[0].id;
    const payment = { method: 'UPI', principal: 20000, customerId, reference: 'UPI-NEW' };
    await expect(d.call('repay', { ...payment, interest: 1 })).rejects.toThrow('BUNK_OVERPAYMENT');
    await d.call('repay', payment);
    await expect(d.call('sale', { ...cash, method: 'UPI', reference: 'upi-new' })).rejects.toThrow(
      'DUPLICATE_REFERENCE',
    );
    const s = await d.call('state');
    expect(s.customers[0].principal).toBe(1660000);
    expect(s.daily?.at(-1)).toMatchObject({ collections: 3500000, repayments: 13, bills: 162 });
  });

  test('no day close with open shifts; a short till requires owner review', async () => {
    const d = station();
    await expect(d.call('entry', { kind: 'DAY_CLOSE' })).rejects.toThrow('DAY_PENDING');
    d.role = 'ATTENDANT';
    await d.call('close_shift', { id: 'demo-shift', cash: 1830000, closing: 25225000 });
    d.role = 'MANAGER';
    const s = await d.call('state');
    expect(s.shifts[0]).toMatchObject({
      status: 'SUBMITTED',
      expectedCash: 1850000,
      expectedMeter: 25225000,
    });
    await expect(d.call('verify_shift', { id: 'demo-shift' })).rejects.toThrow('OWNER_REQUIRED');
    d.role = 'OWNER';
    await d.call('verify_shift', { id: 'demo-shift' });
    await d.call('entry', { kind: 'DAY_CLOSE' });
    await expect(d.call('sale', cash)).rejects.toThrow('DAY_CLOSED');
    await d.call('entry', { kind: 'DISPUTE', label: 'Review D2 discrepancy' });
  });

  test('opening a shift, recording attendance and verifying a balanced drawer', async () => {
    const d = station();
    await d.call('entry', { kind: 'CHECK_IN' });
    await expect(d.call('entry', { kind: 'CHECK_IN' })).rejects.toThrow('ATTENDANCE_ORDER');
    const { id } = await d.call('open_shift', { nozzle: 'P1', opening: 0, float: 10000 });
    await d.call('sale', cash);
    await d.call('entry', { kind: 'EXPENSE', label: 'Cleaning', amount: 1000 });
    await d.call('close_shift', { id, cash: 115000, closing: 10000 });
    await d.call('entry', { kind: 'CHECK_OUT' });
    d.role = 'MANAGER';
    await d.call('verify_shift', { id });
    expect((await d.call('state')).shifts[0].status).toBe('CLOSED');
  });

  test('station settings, driver limits and supplier balances follow role permissions', async () => {
    const d = station();
    const account = (await d.call('state')).customers[0];
    await d.call('policy', { limit: 10000 });
    await d.call('terms', {
      customerId: account.id,
      limit: 2000000,
      rateBps: 500,
      dueDays: 15,
      graceDays: 2,
    });
    d.role = 'CUSTOMER';
    await expect(d.call('decide', { ...initial, approve: true })).rejects.toThrow('INSUFFICIENT_CREDIT');
    const { id } = await d.call('driver', {
      customerId: account.id,
      name: 'Demo Driver',
      phone: '+12025550175',
    });
    await d.call('toggle_driver', { id, active: false });
    d.role = 'MANAGER';
    await expect(d.call('customer', { name: 'Sample', phone: '+12025550176', limit: 20000 })).rejects.toThrow(
      'MANAGER_LIMIT',
    );
    await d.call('customer', { name: 'Sample', phone: '+12025550176', limit: 10000 });
    await d.call('link', { role: 'CUSTOMER', phone: '+12025550176' });
    await expect(d.call('link', { role: 'CUSTOMER', phone: '+12025550176' })).rejects.toThrow(
      'EXISTING_MEMBERSHIP',
    );
    await d.call('entry', {
      kind: 'PURCHASE',
      label: 'Depot',
      productId: 'P2',
      volume: 200000,
      amount: 1500000,
    });
    await d.call('entry', { kind: 'SUPPLIER_PAYMENT', label: 'depot', amount: 1100000 });
    await expect(
      d.call('entry', { kind: 'SUPPLIER_PAYMENT', label: 'Depot', amount: 400001 }),
    ).rejects.toThrow('SUPPLIER_OVERPAYMENT');
    const state = await d.call('state');
    expect(state.suppliers?.find((x) => x.name.toLowerCase() === 'depot')?.due).toBe(400000);
    expect(state.products[1].stock).toBe(3600000);
    expect(state.drivers.find((x) => x.id === id)?.active).toBe(false);
  });
});
