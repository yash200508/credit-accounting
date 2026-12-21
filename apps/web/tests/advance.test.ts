import { expect, test } from 'bun:test';
import { Demo } from '../app/demo';

const start = Date.parse('2026-12-18T17:45:00+05:30');
const customerId = 'demo-kiran';
const driverId = 'demo-arjun';
const vehicle = 'AP 16 AB 5487';
const advance = { driverId, vehicle, productId: 'D2', minutes: 60, amount: 50000 };
const phone = '+12025550100';
const diesel = { method: 'CREDIT', productId: 'D2', nozzle: 'D2', vehicle, volume: 5000, amount: 48000 };

test('owners, managers and the account customer can create drivers and independently change limits', async () => {
  const demo = new Demo('OWNER', () => start);
  for (const [n, role] of (['OWNER', 'MANAGER', 'CUSTOMER'] as const).entries()) {
    demo.role = role;
    const { id } = await demo.call('driver', { customerId, name: 'Driver ' + n, phone: '+1202555018' + n });
    await demo.call('driver_limits', { id, transactionLimit: 0, dailyLimit: 50000 });
    const driver = (await demo.call('state')).drivers.find((d) => d.id === id);
    expect(driver).toMatchObject({ transactionLimit: 0, dailyLimit: 50000 });
    expect(driver).not.toHaveProperty('phone');
    await demo.call('driver_limits', { id, transactionLimit: 70000, dailyLimit: null });
    await expect(demo.call('driver_limits', { id, transactionLimit: 0, dailyLimit: -1 })).rejects.toThrow(
      'INVALID_LIMIT',
    );
    expect((await demo.call('state')).drivers.find((d) => d.id === id)).toMatchObject({
      transactionLimit: 70000,
      dailyLimit: null,
    });
  }
  demo.role = 'MANAGER';
  const { id } = await demo.call('driver', { customerId: 'company-1', name: 'Other', phone: '+12025550189' });
  for (const role of ['CUSTOMER', 'ATTENDANT', 'DRIVER'] as const) {
    demo.role = role;
    await expect(
      demo.call('driver_limits', { id, transactionLimit: null, dailyLimit: null }),
    ).rejects.toThrow('DRIVER_UNAVAILABLE');
  }
  demo.role = 'CUSTOMER';
  await expect(demo.call('preapprove', { ...advance, driverId: id })).rejects.toThrow('DRIVER_UNAVAILABLE');
});

test('only the customer can grant credit and driver QR rotation keeps their advance usable once', async () => {
  const demo = new Demo('OWNER', () => start);
  for (const role of ['OWNER', 'MANAGER', 'ATTENDANT', 'DRIVER'] as const) {
    demo.role = role;
    await expect(demo.call('preapprove', advance)).rejects.toThrow('FORBIDDEN');
    await expect(demo.call('decide', { id: 'demo-request', approve: true })).rejects.toThrow('FORBIDDEN');
  }
  demo.role = 'CUSTOMER';
  const request = { ...advance, key: 'reserve' };
  const { id, code } = await demo.call('preapprove', request);
  expect(code).toMatch(/^[A-F0-9]{16}$/);
  expect(await demo.call('preapprove', request)).toEqual({ id });
  const state = await demo.call('state');
  expect(state.customers[0]).toMatchObject({ principal: 1680000, available: 3270000 });
  expect(state.requests[0]).toMatchObject({ id, advance: true, driverId, status: 'APPROVED' });
  expect(JSON.stringify(state)).not.toContain(String(code));
  demo.role = 'DRIVER';
  const old = demo.driverToken;
  const { token } = await demo.call('issue_qr');
  demo.role = 'ATTENDANT';
  await expect(demo.call('lookup', { token: old })).rejects.toThrow('QR_INVALID');
  expect((await demo.call('lookup', { token: demo.customerToken })).advances).toEqual([]);
  const { advances } = await demo.call('lookup', { token });
  expect(advances).toMatchObject([{ id, driverId, vehicle, status: 'APPROVED' }]);
  await expect(demo.call('start_fill', { id })).rejects.toThrow();
  await expect(demo.call('redeem', { id, vehicle, token: demo.customerToken })).rejects.toThrow(
    'ADVANCE_UNAVAILABLE',
  );
  await expect(demo.call('redeem', { id, vehicle: 'AP16AB9999', token })).rejects.toThrow('VEHICLE_MISMATCH');
  const pickup = { id, vehicle, token, key: 'use-once' };
  expect(await demo.call('redeem', pickup)).toEqual({ id });
  expect(await demo.call('redeem', pickup)).toEqual({ id });
  await expect(demo.call('redeem', { id, phone, code, vehicle })).rejects.toThrow('ADVANCE_UNAVAILABLE');
  await expect(demo.call('sale', { ...diesel, amount: 57600, volume: 6000, requestId: id })).rejects.toThrow(
    'APPROVAL_REQUIRED',
  );
  await demo.call('sale', { ...diesel, requestId: id });
  await expect(demo.call('sale', { ...diesel, requestId: id })).rejects.toThrow('APPROVAL_REQUIRED');
  demo.role = 'CUSTOMER';
  const posted = await demo.call('state');
  expect(posted.customers[0]).toMatchObject({ principal: 1728000, available: 3272000 });
  expect(posted.requests[0].status).toBe('COMPLETED');
  expect(posted.bills[0]).toMatchObject({ requestId: id, amount: 48000, driverId, shiftId: 'demo-shift' });
});

test('phone-free pickup requires the exact customer phone and one-time code, including for unlinked drivers', async () => {
  const demo = new Demo('CUSTOMER', () => start);
  const driver = await demo.call('driver', { customerId, name: 'New driver', phone: '+12025550188' });
  const { id, code } = await demo.call('preapprove', { ...advance, driverId: driver.id });
  const formatted = String(code)
    .toLowerCase()
    .replace(/(.{4})/g, '$1-')
    .slice(0, -1);
  const query = { phone: '+1 (202) 555-0100', code: formatted };
  await expect(demo.call('find_advance', query)).rejects.toThrow('FORBIDDEN');
  demo.role = 'ATTENDANT';
  for (const input of [{ phone }, { phone: '+12025550101', code }, { phone, code: 'bad' }]) {
    await expect(demo.call('find_advance', input)).rejects.toThrow('ADVANCE_UNAVAILABLE');
    await expect(demo.call('redeem', { ...input, id, vehicle })).rejects.toThrow('ADVANCE_UNAVAILABLE');
  }
  const lookup = await demo.call('find_advance', query);
  expect(Object.keys(lookup)).toEqual(['advances']);
  expect(lookup.advances).toMatchObject([{ id, driverId: driver.id, driver: 'New driver' }]);
  expect(JSON.stringify(lookup)).not.toContain(String(code));
  await expect(demo.call('redeem', { id, vehicle, token: demo.driverToken })).rejects.toThrow(
    'ADVANCE_UNAVAILABLE',
  );
  await demo.call('redeem', { ...query, id, vehicle });
  await expect(demo.call('find_advance', query)).rejects.toThrow('ADVANCE_UNAVAILABLE');
  demo.role = 'OWNER';
  await expect(demo.call('sale', { ...diesel, requestId: id })).rejects.toThrow();
  demo.role = 'ATTENDANT';
  await demo.call('sale', { ...diesel, requestId: id });
  expect((await demo.call('state')).bills[0].driverId).toBe(String(driver.id));
});

test('self pickup releases unused credit on cancellation or expiry and cannot bypass a nozzle mismatch', async () => {
  let now = start;
  const demo = new Demo('CUSTOMER', () => now);
  const input = { ...advance, driverId: null, productId: 'P1', minutes: 15 };
  for (const minutes of [14, 1441, 15.5]) {
    await expect(demo.call('preapprove', { ...input, minutes })).rejects.toThrow('INVALID_MINUTES');
  }
  await expect(demo.call('preapprove', { ...input, vehicle: 'X' })).rejects.toThrow('VEHICLE_INVALID');
  const first = await demo.call('preapprove', input);
  const second = await demo.call('preapprove', input);
  await demo.call('cancel_advance', { id: first.id });
  expect((await demo.call('state')).customers[0].available).toBe(3270000);
  demo.role = 'ATTENDANT';
  await expect(demo.call('find_advance', { phone, code: first.code })).rejects.toThrow('ADVANCE_UNAVAILABLE');
  const token = demo.customerToken;
  expect((await demo.call('lookup', { token })).advances).toMatchObject([{ id: second.id, driverId: null }]);
  await expect(demo.call('redeem', { token, id: second.id, vehicle })).rejects.toThrow('PRODUCT_UNAVAILABLE');
  now += 15 * 60000;
  expect((await demo.call('lookup', { token })).advances).toEqual([]);
  await expect(demo.call('find_advance', { phone, code: second.code })).rejects.toThrow(
    'ADVANCE_UNAVAILABLE',
  );
  demo.role = 'CUSTOMER';
  expect((await demo.call('state')).customers[0].available).toBe(3320000);
});

test('a reservation counts against daily and available credit and pickup rechecks edited caps', async () => {
  const demo = new Demo('CUSTOMER', () => start);
  // The seed already includes a ₹4,800 purchase by this driver today.
  const caps = { id: driverId, transactionLimit: 50000, dailyLimit: 530000 };
  await demo.call('driver_limits', caps);
  const { id, code } = await demo.call('preapprove', advance);
  await expect(demo.call('preapprove', { ...advance, amount: 1 })).rejects.toThrow('DRIVER_LIMIT');
  await expect(demo.call('preapprove', { ...advance, driverId: null, amount: 3270001 })).rejects.toThrow(
    'INSUFFICIENT_CREDIT',
  );
  await demo.call('driver_limits', { ...caps, transactionLimit: 49999 });
  demo.role = 'ATTENDANT';
  await expect(demo.call('redeem', { id, phone, code, vehicle })).rejects.toThrow('DRIVER_LIMIT');
  demo.role = 'MANAGER';
  await demo.call('toggle_driver', { id: driverId, active: false });
  await expect(demo.call('find_advance', { phone, code })).rejects.toThrow('ADVANCE_UNAVAILABLE');
  demo.role = 'CUSTOMER';
  expect((await demo.call('state')).customers[0].available).toBe(3320000);
});

test('pausing a linked driver withdraws their advance even with its original code', async () => {
  const demo = new Demo('CUSTOMER', () => start);
  const { id, code } = await demo.call('preapprove', advance);
  demo.role = 'OWNER';
  await demo.call('set_access', { id: 'demo-DRIVER', active: false });
  demo.role = 'CUSTOMER';
  await expect(demo.call('preapprove', advance)).rejects.toThrow('DRIVER_UNAVAILABLE');
  expect((await demo.call('state')).customers[0].available).toBe(3320000);
  demo.role = 'ATTENDANT';
  await expect(demo.call('redeem', { id, vehicle, phone, code })).rejects.toThrow('ADVANCE_UNAVAILABLE');
});

test('a second pickup cannot win once a shift starts the fill, even at expiration', async () => {
  let now = start;
  const demo = new Demo('CUSTOMER', () => now);
  const { id, code } = await demo.call('preapprove', { ...advance, minutes: 15 });
  demo.role = 'ATTENDANT';
  await demo.call('close_shift', { id: 'demo-shift', cash: 1850000, closing: 25225000 });
  await expect(demo.call('redeem', { id, vehicle, phone, code })).rejects.toThrow('SHIFT_REQUIRED');
  const shift = await demo.call('open_shift', { nozzle: 'D2', opening: 25225000, float: 0 });
  const pickups = await Promise.allSettled([
    demo.call('redeem', { id, vehicle, token: demo.driverToken }),
    demo.call('redeem', { id, vehicle, phone, code }),
  ]);
  expect(pickups.filter((p) => p.status === 'fulfilled')).toHaveLength(1);
  now += 16 * 60000;
  demo.role = 'CUSTOMER';
  await expect(demo.call('cancel_advance', { id })).rejects.toThrow('ADVANCE_UNAVAILABLE');
  expect((await demo.call('state')).customers[0].available).toBe(3270000);
  demo.role = 'ATTENDANT';
  await demo.call('sale', { ...diesel, requestId: id });
  expect((await demo.call('state')).bills[0]).toMatchObject({ requestId: id, shiftId: shift.id });
});

test('unused advances survive a day close but cannot be dispensed until the next station day', async () => {
  let now = start;
  const demo = new Demo('CUSTOMER', () => now);
  const { id, code } = await demo.call('preapprove', { ...advance, minutes: 1440 });
  demo.role = 'ATTENDANT';
  await demo.call('close_shift', { id: 'demo-shift', cash: 1850000, closing: 25225000 });
  await expect(demo.call('find_advance', { phone, code })).rejects.toThrow('SHIFT_REQUIRED');
  demo.role = 'MANAGER';
  await demo.call('verify_shift', { id: 'demo-shift' });
  await demo.call('entry', { kind: 'DAY_CLOSE' });
  const claim = { id, vehicle, phone, code };
  await expect(demo.call('redeem', claim)).rejects.toThrow('DAY_CLOSED');
  now = Date.parse('2026-12-19T00:01:00+05:30');
  demo.role = 'CUSTOMER';
  expect((await demo.call('state')).customers[0].available).toBe(3270000);
  demo.role = 'MANAGER';
  await demo.call('redeem', claim);
  await expect(demo.call('entry', { kind: 'DAY_CLOSE' })).rejects.toThrow('DAY_PENDING');
  await demo.call('sale', { ...diesel, requestId: id });
  await demo.call('entry', { kind: 'DAY_CLOSE' });
});

test('desired available credit is guarded against stale balances and never edits principal', async () => {
  const demo = new Demo('CUSTOMER', () => start);
  const terms = {
    customerId,
    limit: 2000000,
    targetAvailable: 320000,
    dueDays: 7,
    graceDays: 2,
    rateBps: 1250,
  };
  const { id } = await demo.call('preapprove', advance);
  demo.role = 'OWNER';
  await expect(demo.call('terms', terms)).rejects.toThrow('BALANCE_CHANGED');
  demo.role = 'CUSTOMER';
  await demo.call('cancel_advance', { id });
  demo.role = 'OWNER';
  await demo.call('terms', terms);
  expect((await demo.call('state')).customers[0]).toMatchObject({
    principal: 1680000,
    available: 320000,
    limit: 2000000,
  });
});

test('only an owner may adjust outstanding principal and each change leaves an account-specific record', async () => {
  const demo = new Demo('CUSTOMER', () => start);
  const edit = {
    customerId,
    expectedPrincipal: 1680000,
    principal: 1750000,
    reason: 'Opening balance correction',
    key: 'adjust',
  };
  for (const role of ['MANAGER', 'ATTENDANT', 'DRIVER', 'CUSTOMER'] as const) {
    demo.role = role;
    await expect(demo.call('adjust_principal', edit)).rejects.toThrow('FORBIDDEN');
  }
  const first = await demo.call('preapprove', advance);
  demo.role = 'OWNER';
  await expect(demo.call('adjust_principal', { ...edit, principal: 4950001 })).rejects.toThrow(
    'INVALID_ADJUSTMENT',
  );
  await expect(demo.call('adjust_principal', { ...edit, reason: 'why' })).rejects.toThrow(
    'INVALID_ADJUSTMENT',
  );
  await expect(demo.call('adjust_principal', { ...edit, principal: edit.expectedPrincipal })).rejects.toThrow(
    'INVALID_ADJUSTMENT',
  );
  const opening = await demo.call('state');
  const posted = await demo.call('adjust_principal', edit);
  expect(await demo.call('adjust_principal', edit)).toEqual(posted);
  await expect(demo.call('adjust_principal', { ...edit, key: 'stale' })).rejects.toThrow('BALANCE_CHANGED');
  const after = await demo.call('state');
  expect(after.customers[0]).toMatchObject({ principal: 1750000, available: 3200000 });
  expect(after.daily).toEqual(opening.daily);
  const other = after.customers[1];
  await demo.call('adjust_principal', {
    customerId: other.id,
    expectedPrincipal: other.principal,
    principal: 1000,
    reason: 'Prior opening balance',
  });
  demo.role = 'MANAGER';
  expect((await demo.call('state')).adjustments).toHaveLength(2);
  demo.role = 'CUSTOMER';
  expect((await demo.call('state')).adjustments).toMatchObject([
    { id: posted.id, delta: 70000, customerId, reason: edit.reason },
  ]);
  await demo.call('cancel_advance', first);
  demo.role = 'OWNER';
  await demo.call('adjust_principal', { ...edit, expectedPrincipal: 1750000, principal: 0, key: 'reverse' });
  expect((await demo.call('state')).adjustments?.[0].delta).toBe(-1750000);
  for (const role of ['ATTENDANT', 'DRIVER'] as const) {
    demo.role = role;
    expect((await demo.call('state')).adjustments).toBeUndefined();
  }
});
