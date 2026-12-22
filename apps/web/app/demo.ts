import type {
  AccessMember,
  Bill,
  Customer,
  Driver,
  Entry,
  Method,
  Payload,
  Product,
  RequestRow,
  Role,
  Shift,
  State,
} from './data';
import { approvalDeadline, stationPhone, vehicleNumber } from './data';

// Disposable, per-tab training data. This model has no network or persistence.
// The Supabase RPC, never this class, authorizes live operations.
const users = {
  OWNER: 'Yash Reddy',
  MANAGER: 'Deepa Rao',
  ATTENDANT: 'Ravi Sharma',
  CUSTOMER: 'Kiran Logistics',
  DRIVER: 'Arjun Rao',
};
const station = { id: 'demo-station', name: 'Lakshmi Fuels' };
const accountId = 'demo-kiran',
  driverId = 'demo-arjun',
  vehicle = 'AP 16 AB 2486';
const india = 330 * 60_000,
  dayMs = 86400_000;
const stamp = (ms: number) => new Date(ms).toISOString();
const day = (ms: number | string) =>
  stamp((typeof ms === 'number' ? ms : Date.parse(ms)) + india).slice(0, 10);
const id = () => crypto.randomUUID();
const field = (v: unknown) => (typeof v === 'string' ? v.trim() : '');
const upper = (v: unknown) => field(v).toUpperCase();
type Approval = RequestRow & { actor: Role; shiftId: string | null; driverId: string | null };
type DriverInfo = Driver & { phone: string; transactionLimit: number | null; dailyLimit: number | null };
type SaleProduct = Omit<Product, 'stock'> & { stock: number };
function check(condition: unknown, message = 'FORBIDDEN'): asserts condition {
  if (!condition) throw new Error('BUNK_' + message);
}
function amount(v: unknown, message: string, min = 0, max = 100_000_000_000) {
  check(typeof v === 'number' && Number.isSafeInteger(v) && v >= min && v <= max, message);
  return v;
}
function phone(v: unknown) {
  const normalized = stationPhone(field(v));
  check(normalized, 'INVALID_PHONE');
  return normalized;
}
function driverLimits(p: Payload) {
  return {
    transactionLimit: p.transactionLimit == null ? null : amount(p.transactionLimit, 'INVALID_LIMIT'),
    dailyLimit: p.dailyLimit == null ? null : amount(p.dailyLimit, 'INVALID_LIMIT'),
  };
}
function name(v: unknown) {
  const label = field(v);
  check(label && label.length <= 100, 'INVALID_NAME');
  return label;
}
function methodOf(v: unknown): Method {
  check(v === 'CREDIT' || v === 'UPI' || v === 'CARD' || v === 'BANK' || v === 'CASH', 'PAYMENT_METHOD');
  return v;
}
function nearer(a: number, b: number, divisor: number) {
  return Number((BigInt(a) * BigInt(b) + BigInt(Math.floor(divisor / 2))) / BigInt(divisor));
}
function sum<T>(rows: T[], value: (row: T) => number) {
  return rows.reduce((total, row) => total + value(row), 0);
}
function customer(id: string, name: string, phone: string, limit: number, principal = 0): Customer {
  return {
    id,
    name,
    phone,
    limit,
    principal,
    interest: 0,
    available: limit - principal,
    rateBps: 0,
    dueDays: 30,
    graceDays: 0,
  };
}
function shift(
  id: string,
  nozzle: string,
  staff: string,
  at: string,
  opening: number,
  starting: number,
): Shift {
  return {
    id,
    nozzle,
    staff,
    at,
    opening,
    float: starting,
    mine: false,
    status: 'OPEN',
    cash: null,
    closing: null,
    expectedCash: null,
    expectedMeter: null,
  };
}
const blank = {
  method: null,
  volume: null,
  productId: null,
  customerId: null,
  shiftId: null,
  transactionId: null,
  principal: null,
  interest: null,
  reference: null,
  reversed: false,
};
const customers = [
  'Veda Transport',
  'Srinivas Roadlines',
  'Ananya Travels',
  'River Cargo',
  'Sri Sai Traders',
  'Vijaya Cabs',
  'Varun Farms',
  'Surya Freight',
  'Lotus Transport',
  'Radha Dairy',
  'Coastal Travels',
  'Mango Logistics',
  'Krishna Carriers',
  'Navya Textiles',
  'Green Valley Farms',
  'Metro Cabs',
  'Bhavani Travels',
  'Satya Rice Mill',
  'Gopi Dairy',
  'Delta Transport',
  'Akshara Traders',
  'Vaibhav Carriers',
  'Charan Freight',
  'Royal Roadways',
  'Gowri Foods',
  'Jaya Steel',
  'Nitya Logistics',
  'Mandara Farms',
  'Prasad Travels',
  'Swarna Express',
  'Disha Cargo',
  'Lalitha Transport',
  'Neelam Traders',
  'Sai Farms',
  'Teja Freight',
  'Anil Travels',
  'Vardhan Cement',
];

export class Demo {
  role: Role;
  private clock: () => number;
  private managerLimit = 2_500_000;
  private collection?: { account: string; token: string; expires: number; shift: string };
  private customers = [
    customer(accountId, users.CUSTOMER, '+12025550100', 5_000_000, 1_680_000),
    ...customers.map((n, i) =>
      customer(
        'company-' + i,
        n,
        '+120255501' + String(i + 1).padStart(2, '0'),
        5_000_000,
        i === 0 ? 1_570_000 : (11_000 + (((i - 1) % 9) - 4) * 900) * 100,
      ),
    ),
  ];
  private products: SaleProduct[] = ['P1', 'P2', 'D1', 'D2'].map((nozzle, i) => ({
    id: nozzle,
    nozzle,
    name: i < 2 ? 'Petrol' : 'Diesel',
    rate: i < 2 ? 10600 : 9600,
    stock: i < 2 ? 3_400_000 : 2_100_000,
    capacity: i < 2 ? 5_000_000 : 7_500_000,
  }));
  private drivers: DriverInfo[] = [
    {
      id: driverId,
      customerId: accountId,
      name: users.DRIVER,
      active: true,
      phone: '+12025550170',
      transactionLimit: 1_000_000,
      dailyLimit: 2_500_000,
    },
  ];
  private credentials = { CUSTOMER: 'demo-customer', DRIVER: 'demo-driver' };
  // Disposable training codes stay out of snapshots, lists and retry responses.
  private pickupCodes = new Map<string, string>();
  private keys = new Map<string, { hash: string; result: Payload }>();
  private members = new Set([this.customers[0].phone, this.drivers[0].phone]);
  private team: NonNullable<State['team']> = [
    { id: 'demo-MANAGER', name: users.MANAGER, role: 'MANAGER' },
    { id: 'demo-ATTENDANT', name: users.ATTENDANT, role: 'ATTENDANT' },
    ...['Anil', 'Meena', 'Ram'].map((name) => ({ id: 'staff-' + name, name, role: 'ATTENDANT' as const })),
  ];
  private access: AccessMember[] = [
    ...this.team.map((p) => ({ ...p, role: p.role as 'MANAGER' | 'ATTENDANT', active: true })),
    { id: 'demo-CUSTOMER', role: 'CUSTOMER', name: users.CUSTOMER, active: true, phoneLast4: '0100' },
    { id: 'demo-DRIVER', role: 'DRIVER', name: users.DRIVER, active: true, phoneLast4: '0170' },
  ];
  private bills: Bill[] = [];
  private entries: Entry[] = [];
  private adjustments: NonNullable<State['adjustments']> = [];
  private requests: Approval[] = [];
  private shifts: Shift[] = [];
  get driverToken() {
    return this.credentials.DRIVER;
  }
  get customerToken() {
    return this.credentials.CUSTOMER;
  }
  private openingBalances = new Map<string, { since: string; amount: number }>();
  constructor(role: Role = 'OWNER', clock: () => number = Date.now) {
    this.role = role;
    this.clock = clock;
    this.seed(clock());
    const since = stamp(clock());
    this.customers.forEach((c) => this.openingBalances.set(c.id, { since, amount: c.principal }));
  }

  /** Derive the dashboard cards from the same transactions shown in reports. */
  private seed(now: number) {
    const start = Date.parse(day(now) + 'T00:00:00+05:30');
    const scale = Math.min(1, (now - start) / (17.75 * 3600_000));
    const at = (minutes: number) => stamp(start + Math.floor(scale * minutes * 60_000));
    const cashShift = shift('demo-shift', 'D2', users.ATTENDANT, at(600), 24_650_000, 200_000);
    this.shifts.push(cashShift);
    const staff = ['Anil', 'Meena', 'Ram', users.ATTENDANT];
    let serial = 0;
    function split(total: number, count: number, i: number) {
      // 5 ml increments produce integral paise at both example prices.
      return 5 * (Math.floor((total * (i + 1)) / (count * 5)) - Math.floor((total * i) / (count * 5)));
    }
    const record = (i: number, volume: number, method: Method, minute: number, index?: number) => {
      const prod = this.products[i];
      const a = method === 'CREDIT' ? this.customers[index ?? (serial % 36) + 2] : null;
      const own = a?.id === accountId;
      const n = String(++serial).padStart(4, '0');
      const charged = nearer(volume, prod.rate, 1000);
      this.bills.push({
        id: n,
        productId: prod.id,
        nozzle: prod.nozzle,
        rate: prod.rate,
        amount: charged,
        method,
        volume,
        at: at(minute),
        staff: staff[i],
        customer: a?.name ?? null,
        customerId: a?.id ?? null,
        shiftId: i === 3 ? cashShift.id : null,
        driverId: own ? driverId : null,
        vehicle: own ? vehicle : null,
        reference: ['CASH', 'CREDIT'].includes(method) ? null : 'PAY-' + n,
        transactionId: a ? 'tx-' + n : null,
        reversed: false,
        requestId: a ? 'req-' + n : null,
        approvedAmount: own ? 500000 : a ? charged : null,
      });
    };
    // 162 sales, 1,894.700 litres, ₹1,86,420. D2 has 54 bills and 575 litres.
    let local = 0,
      other = 0;
    for (let n = 0; n < 158; n++) {
      const minute = 605 + n * 2.8;
      if (n % 3 === 0) {
        const j = local++;
        record(
          3,
          j < 27 ? split(140625, 27, j) : split(384375, 26, j - 27),
          j < 27 ? 'CASH' : j < 43 ? 'UPI' : j < 45 ? 'CARD' : 'CREDIT',
          minute,
        );
      } else {
        const j = other++,
          m = (j * 17) % 105;
        record(
          j < 48 ? j % 2 : 2,
          j < 48 ? split(211440, 24, Math.floor(j / 2)) : split(854320, 57, j - 48),
          m < 24 ? 'CASH' : m < 75 ? 'UPI' : m < 84 ? 'CARD' : 'CREDIT',
          minute,
        );
      }
    }
    record(1, 20000, 'CREDIT', 1050, 1);
    record(2, 12500, 'CASH', 1056);
    record(0, 10000, 'UPI', 1058);
    record(3, 50000, 'CREDIT', 1062, 0);
    this.requests.push({
      id: 'req-0162',
      at: at(1059),
      expires: at(1064),
      driver: users.DRIVER,
      customer: users.CUSTOMER,
      customerId: accountId,
      driverId,
      actor: 'ATTENDANT',
      vehicle,
      productId: 'D2',
      rate: 9600,
      amount: 500000,
      status: 'COMPLETED',
      mine: false,
      shiftId: cashShift.id,
    });
    this.requests.unshift({
      ...this.requests[0],
      id: 'demo-request',
      at: stamp(now - 28000),
      expires: stamp(now + 272000),
      status: 'PENDING',
    });

    this.entries.push({
      ...blank,
      id: 'present',
      kind: 'CHECK_IN',
      at: at(598),
      label: 'CHECK_IN',
      amount: 0,
      staff: users.ATTENDANT,
    });
    for (let i = 0; i < 12; i++) {
      const a = this.customers[i + 1],
        principal = i === 11 ? 300000 : i === 10 ? 180000 : 300000;
      this.entries.push({
        ...blank,
        id: 'collection-' + i,
        kind: 'REPAYMENT',
        label: a.name,
        at: at(620 + i * 33),
        amount: principal,
        principal,
        customerId: a.id,
        staff: i === 11 ? users.ATTENDANT : users.MANAGER,
        shiftId: i === 11 ? cashShift.id : null,
        transactionId: 'settled-' + i,
        method: i === 11 ? 'CASH' : 'UPI',
        reference: i === 11 ? null : 'UPI-' + i,
      });
    }
    this.entries.push(
      {
        ...blank,
        kind: 'PURCHASE',
        label: 'Krishna Supply',
        at: at(490),
        id: 'stock',
        staff: users.MANAGER,
        productId: 'D2',
        volume: 2_000_000,
        amount: 16_000_000,
      },
      {
        ...blank,
        kind: 'SUPPLIER_PAYMENT',
        label: 'Krishna Supply',
        at: at(650),
        id: 'supplier',
        staff: users.MANAGER,
        method: 'BANK',
        amount: 12_000_000,
      },
      {
        ...blank,
        kind: 'EXPENSE',
        label: 'Maintenance',
        at: at(805),
        id: 'expense',
        staff: users.MANAGER,
        method: 'CASH',
        amount: 55_000,
      },
      {
        ...blank,
        kind: 'REPAYMENT',
        label: users.CUSTOMER,
        at: stamp(start - dayMs / 2),
        id: 'R-0094',
        staff: users.MANAGER,
        customerId: accountId,
        amount: 300000,
        principal: 300000,
        method: 'UPI',
        reference: 'R-0094',
        transactionId: 'previous-repayment',
      },
    );

    // Compact history keeps two weeks of chart data within one 300-row page.
    [
      68000, 93000, 79000, 123000, 115000, 132000, 135000, 102000, 144000, 123000, 169000, 142000, 161000,
    ].forEach((total, k) => {
      const days = 13 - k,
        transport = days === 6 ? 240000 : days === 3 ? 360000 : 0;
      const base = start - days * dayMs;
      const repayment =
        [14500, 16500, 12600, 17400, 9900, 12700, 18900, 14200, 21900, 26200, 20700, 24300, 28200][k] * 100;
      const fleet = this.customers[k + 2];
      this.entries.push({
        ...blank,
        id: 'previous-' + days,
        at: stamp(base + 48000000),
        kind: 'REPAYMENT',
        amount: repayment,
        principal: repayment,
        method: 'UPI',
        staff: users.MANAGER,
        customerId: fleet.id,
        label: fleet.name,
        reference: 'DEMO-' + days,
        transactionId: 'historic-' + days,
      });
      let rest = total * 100;
      for (let j = 0; j < 8; j++) {
        const credit = transport > 0 && j === 0,
          charge = credit ? transport : Math.floor(rest / (8 - j));
        rest -= charge;
        const n = credit ? 'bill-' + (days === 3 ? '0097' : '0112') : 'D' + days + '-' + j;
        this.bills.push({
          ...blank,
          id: n,
          at: stamp(base + (j + 8) * 3600_000),
          productId: 'D2',
          nozzle: 'D2',
          rate: 9600,
          amount: charge,
          method: credit ? 'CREDIT' : 'CASH',
          volume: nearer(charge, 1000, 9600),
          staff: users.ATTENDANT,
          customer: credit ? users.CUSTOMER : null,
          customerId: credit ? accountId : null,
          vehicle: credit ? vehicle : null,
          driverId: credit ? driverId : null,
          transactionId: credit ? 'tx-' + n : null,
          approvedAmount: credit ? charge : null,
        });
      }
    });
    const latest = (a: { at: string }, b: { at: string }) => b.at.localeCompare(a.at);
    this.bills.sort(latest);
    this.entries.sort(latest);
  }
  private get admin() {
    return this.role === 'OWNER' || this.role === 'MANAGER';
  }
  private get staff() {
    return this.admin || this.role === 'ATTENDANT';
  }
  private get actor() {
    return users[this.role];
  }
  private get activeShift() {
    return this.shifts.find((s) => s.staff === this.actor && s.status === 'OPEN');
  }
  private get suppliers() {
    const byName = new Map<string, { name: string; due: number }>();
    for (const row of this.entries) {
      if (row.kind !== 'PURCHASE' && row.kind !== 'SUPPLIER_PAYMENT') continue;
      const key = row.label.toLowerCase();
      const supplier = byName.get(key) ?? { name: row.label, due: 0 };
      supplier.due += row.kind === 'PURCHASE' ? row.amount : -row.amount;
      byName.set(key, supplier);
    }
    return [...byName.values()];
  }
  private daily(now: number) {
    const days = Array.from({ length: 14 }, (_, i) => ({
      day: day(now - (13 - i) * dayMs),
      sales: 0,
      volume: 0,
      bills: 0,
      collections: 0,
      repayments: 0,
    }));
    const byDate = new Map(days.map((x) => [x.day, x]));
    for (const sale of this.bills) {
      const t = byDate.get(day(sale.at));
      if (t && !sale.reversed) {
        t.sales += sale.amount;
        t.volume += sale.volume;
        t.bills++;
      }
    }
    for (const entry of this.entries) {
      const t = byDate.get(day(entry.at));
      if (t && entry.kind === 'REPAYMENT' && !entry.reversed) {
        t.collections += entry.amount;
        t.repayments++;
      }
    }
    return days;
  }
  private available(c: Customer, exclude?: string) {
    return (
      c.limit -
      c.principal -
      sum(this.requests, (r) => (r.customerId === c.id && r.id !== exclude && reserved(r) ? r.amount : 0))
    );
  }
  private requestRow({ actor, shiftId, ...row }: Approval): RequestRow {
    return { advance: false, ...row, mine: actor === this.role };
  }
  private state(now: number, p: Payload): State {
    const before = p.before ? Date.parse(String(p.before)) : Infinity;
    const local = (person: string) => this.admin || person === this.actor;
    const mine = (a: string | null) => this.role === 'CUSTOMER' && a === accountId;
    const ownDriver = (d: string | null) => this.role === 'DRIVER' && d === driverId;
    const page = <T extends { at: string }>(rows: T[]) =>
      rows.filter((x) => Date.parse(x.at) < before).slice(0, 300);
    const customers = this.customers
      .filter((c) => this.admin || mine(c.id))
      .map((c) => ({ ...c, available: this.available(c), daysLate: this.daysLate(c, now) }));
    return structuredClone({
      role: this.role,
      userId: 'demo-' + this.role,
      name: this.actor,
      station: station.name,
      stationId: station.id,
      stations: [station],
      managerLimit: this.admin ? this.managerLimit : null,
      timeZone: 'Asia/Kolkata',
      ...(this.admin
        ? {
            daily: this.daily(now),
            suppliers: this.suppliers,
            team: this.team.filter((p) => this.access.some((a) => a.id === p.id && a.active)),
          }
        : {}),
      ...(this.role === 'OWNER' ? { accessMembers: this.access } : {}),
      customers,
      ...(this.admin || this.role === 'CUSTOMER'
        ? { adjustments: page(this.adjustments.filter((row) => this.admin || mine(row.customerId))) }
        : {}),
      products: this.products.map((p) => (this.staff ? p : { ...p, stock: null, capacity: null })),
      drivers: this.drivers
        .filter((d) => this.admin || mine(d.customerId) || ownDriver(d.id))
        .map(({ phone, ...driver }) => driver),
      bills: page(
        this.bills.filter((b) => local(b.staff) || mine(b.customerId) || ownDriver(b.driverId)),
      ).map((b) => ({ ...b, reference: this.staff ? b.reference : null })),
      entries: page(this.entries.filter((e) => local(e.staff) || mine(e.customerId))).map((e) => ({
        ...e,
        mine: e.staff === this.actor,
        reference: this.staff ? e.reference : null,
      })),
      requests: page(
        this.requests.filter(
          (r) => this.admin || r.actor === this.role || mine(r.customerId) || ownDriver(r.driverId),
        ),
      ).map((r) => this.requestRow(r)),
      shifts: page(this.shifts.filter((s) => local(s.staff))).map((s) => ({
        ...s,
        mine: s.staff === this.actor,
      })),
    });
  }

  async call(action: 'state', payload?: Payload): Promise<State>;
  async call(action: string, payload?: Payload): Promise<Payload>;
  async call(action: string, p: Payload = {}): Promise<Payload | State> {
    check(!p.stationId || p.stationId === station.id, 'NO_ACCESS');
    check(!this.access.some((a) => a.id === 'demo-' + this.role && !a.active), 'NO_ACCESS');
    check(this.role !== 'DRIVER' || this.drivers[0].active, 'NO_ACCESS');
    const now = this.clock();
    for (const request of this.requests) {
      if (approvalDeadline(request) <= now) request.status = 'EXPIRED';
      if (request.advance && request.status !== 'APPROVED') this.pickupCodes.delete(request.id);
    }
    if (action === 'state') return this.state(now, p);
    const key = field(p.key);
    // Optional keys let the training UI use the same retry behaviour as the RPC.
    const hash = JSON.stringify([
      this.role,
      action,
      Object.entries(p).sort(([a], [b]) => a.localeCompare(b)),
    ]);
    const command = action !== 'lookup' && action !== 'find_advance';
    const replay = key && command ? this.keys.get(key) : undefined;
    if (replay) {
      check(hash === replay.hash, 'KEY_CONFLICT');
      check(action !== 'issue_qr', 'ROTATE_QR');
      return { ...replay.result };
    }
    if (
      [
        'request',
        'sale',
        'repay',
        'open_shift',
        'decide',
        'start_fill',
        'entry',
        'preapprove',
        'redeem',
        'adjust_principal',
      ].includes(action) &&
      !(action === 'entry' && p.kind === 'DISPUTE')
    ) {
      check(!this.entries.some((e) => e.kind === 'DAY_CLOSE' && day(e.at) === day(now)), 'DAY_CLOSED');
    }
    if (
      this.role === 'ATTENDANT' &&
      ['request', 'start_fill', 'find_advance', 'redeem', 'sale', 'repay'].includes(action)
    )
      check(this.activeShift, 'SHIFT_REQUIRED');
    const result = this.execute(action, p, now);
    if (key && command) this.keys.set(key, { hash, result: result.id ? { id: result.id } : {} });
    return result;
  }

  private execute(action: string, p: Payload, now: number): Payload {
    const shiftId = this.activeShift?.id ?? null;
    switch (action) {
      case 'product':
      case 'price':
      case 'policy':
      case 'terms':
      case 'customer':
      case 'driver':
      case 'driver_limits':
      case 'toggle_driver':
      case 'set_access':
      case 'link':
        return this.manage(action, p);
      case 'revoke_qr':
      case 'issue_qr': {
        check(this.role === 'CUSTOMER' || this.role === 'DRIVER');
        const key = this.role === 'DRIVER' ? driverId : null;
        for (const r of this.requests) {
          if (!r.advance && r.customerId === accountId && r.driverId === key && waiting(r))
            r.status = 'CANCELLED';
        }
        const token = action === 'issue_qr' ? (id() + id()).replaceAll('-', '') : '';
        this.credentials[this.role] = token;
        return token ? { id: id(), token } : {};
      }
      case 'preapprove':
        return this.preapprove(p, now);
      case 'adjust_principal': {
        check(this.role === 'OWNER');
        const c = this.customers.find((c) => c.id === p.customerId);
        check(c, 'ACCOUNT_UNAVAILABLE');
        check(p.expectedPrincipal === c.principal, 'BALANCE_CHANGED');
        const reason = field(p.reason);
        const principal = amount(p.principal, 'INVALID_ADJUSTMENT', 0, c.principal + this.available(c));
        const delta = principal - c.principal;
        check(
          delta !== 0 && reason.length >= 5 && reason.length <= 160 && !/\p{Cc}/u.test(reason),
          'INVALID_ADJUSTMENT',
        );
        const row = { id: id(), at: stamp(now), customerId: c.id, delta, reason };
        this.adjustments.unshift(row);
        c.principal = principal;
        return { id: row.id };
      }
      case 'cancel_advance': {
        check(this.role === 'CUSTOMER');
        const r = this.requests.find((r) => r.id === p.id);
        check(r?.advance && r.customerId === accountId && r.status === 'APPROVED', 'ADVANCE_UNAVAILABLE');
        r.status = 'CANCELLED';
        this.pickupCodes.delete(r.id);
        return { id: r.id };
      }
      case 'find_advance': {
        check(this.staff);
        check(p.token == null, 'ADVANCE_UNAVAILABLE');
        const r = this.findByCode(p);
        return { advances: [this.requestRow(r)] };
      }
      case 'redeem': {
        check(this.staff);
        const token = field(p.token);
        const r = token ? this.forToken(token).find((r) => r.id === p.id) : this.findByCode(p);
        check(r && r.id === p.id, 'ADVANCE_UNAVAILABLE');
        check(vehicleNumber(p.vehicle) === r.vehicle, 'VEHICLE_MISMATCH');
        const prod = this.product(r.productId);
        check(
          (!this.activeShift || this.activeShift.nozzle === prod.nozzle) &&
            !this.shifts.some((s) => s.nozzle === prod.nozzle && s.status === 'OPEN' && s.id !== shiftId),
          'PRODUCT_UNAVAILABLE',
        );
        this.checkSpend(r, now);
        r.actor = this.role;
        r.shiftId = shiftId;
        r.status = 'DISPENSING';
        this.pickupCodes.delete(r.id);
        return { id: r.id };
      }
      case 'lookup':
      case 'request': {
        check(this.staff);
        const token = field(p.token);
        const isDriver = token === this.driverToken && this.drivers[0].active;
        check(token && (isDriver || token === this.customerToken), 'QR_INVALID');
        check(!this.access.some((a) => a.id === 'demo-CUSTOMER' && !a.active), 'QR_INVALID');
        const c = this.customers[0];
        const driver = isDriver ? users.DRIVER : null;
        if (action === 'lookup') {
          if (!this.admin && this.activeShift)
            this.collection = { account: c.id, token, expires: now + 300000, shift: this.activeShift.id };
          return {
            id: c.id,
            name: c.name,
            available: this.available(c),
            principal: c.principal,
            interest: c.interest,
            driver,
            advances: this.forToken(token).map((r) => this.requestRow(r)),
          };
        }
        const prod = this.product(p.productId);
        check(!this.activeShift || this.activeShift.nozzle === prod.nozzle, 'PRODUCT_UNAVAILABLE');
        const vehicle = vehicleNumber(p.vehicle);
        check(vehicle, 'VEHICLE_INVALID');
        const request: Approval = {
          id: id(),
          customerId: c.id,
          customer: c.name,
          driver,
          driverId: isDriver ? driverId : null,
          actor: this.role,
          mine: true,
          shiftId,
          vehicle,
          productId: prod.id,
          rate: prod.rate,
          amount: amount(p.amount, 'INSUFFICIENT_CREDIT', 1),
          at: stamp(now),
          expires: stamp(now + 300_000),
          status: 'PENDING',
        };
        this.checkSpend(request, now);
        this.requests.unshift(request);
        return { id: request.id };
      }
      case 'decide':
      case 'start_fill':
      case 'cancel_fill': {
        const r = this.requests.find((r) => r.id === p.id);
        check(r, 'REQUEST_UNAVAILABLE');
        if (action === 'cancel_fill') {
          check(this.admin);
          check(waiting(r) || r.status === 'DISPENSING', 'REQUEST_UNAVAILABLE');
          check(field(p.label).length >= 5 && field(p.label).length <= 200, 'REASON_REQUIRED');
          r.status = 'CANCELLED';
        } else {
          const approve = action === 'decide';
          check(
            approve
              ? this.role === 'CUSTOMER' && r.customerId === accountId
              : this.staff && r.actor === this.role && r.shiftId === shiftId,
          );
          check(!r.advance, 'ADVANCE_UNAVAILABLE');
          check(r.status !== 'EXPIRED', 'REQUEST_EXPIRED');
          check(r.status === (approve ? 'PENDING' : 'APPROVED'), 'REQUEST_UNAVAILABLE');
          check(!approve || typeof p.approve === 'boolean', 'DECISION_REQUIRED');
          if (!approve || p.approve) this.checkSpend(r, now);
          r.status = approve ? (p.approve ? 'APPROVED' : 'REJECTED') : 'DISPENSING';
        }
        return { id: r.id };
      }
      case 'sale':
      case 'repay':
        return this.post(action, p, now);
      case 'open_shift':
      case 'close_shift':
      case 'verify_shift':
        return this.handover(action, p, now);
      case 'entry':
        return this.entry(p, now);
      default:
        throw new Error('BUNK_FORBIDDEN');
    }
  }

  private preapprove(p: Payload, now: number) {
    check(this.role === 'CUSTOMER');
    const c = this.customers[0];
    check(p.customerId == null || p.customerId === c.id);
    const d = this.drivers.find((d) => d.id === p.driverId && d.customerId === c.id);
    check(p.driverId == null || d?.active, 'DRIVER_UNAVAILABLE');
    const product = this.product(p.productId);
    const plate = vehicleNumber(p.vehicle);
    check(plate, 'VEHICLE_INVALID');
    const minutes = amount(p.minutes, 'INVALID_MINUTES', 15, 1440);
    const r: Approval = {
      id: id(),
      advance: true,
      actor: this.role,
      mine: true,
      shiftId: null,
      customerId: c.id,
      customer: c.name,
      driverId: d?.id ?? null,
      driver: d?.name ?? null,
      productId: product.id,
      rate: product.rate,
      vehicle: plate,
      amount: amount(p.amount, 'INSUFFICIENT_CREDIT', 1),
      at: stamp(now),
      expires: stamp(now + minutes * 60_000),
      status: 'APPROVED',
    };
    this.checkSpend(r, now);
    const code = Array.from(crypto.getRandomValues(new Uint8Array(8)), (x) => x.toString(16).padStart(2, '0'))
      .join('')
      .toUpperCase();
    this.pickupCodes.set(r.id, code);
    this.requests.unshift(r);
    return { id: r.id, code };
  }
  private forToken(token: string) {
    if (!token || (token !== this.driverToken && token !== this.customerToken)) return [];
    const driver = token === this.driverToken ? driverId : null;
    return this.requests.filter(
      (r) => r.advance && r.status === 'APPROVED' && r.customerId === accountId && r.driverId === driver,
    );
  }
  private findByCode(p: Payload) {
    const code = upper(p.code).replace(/[ -]/g, '');
    const number = stationPhone(field(p.phone));
    const r = this.requests.find(
      (r) => r.advance && r.status === 'APPROVED' && this.pickupCodes.get(r.id) === code,
    );
    check(
      r && this.customers.some((c) => c.id === r.customerId && c.phone === number),
      'ADVANCE_UNAVAILABLE',
    );
    return r;
  }
  private product(v: unknown) {
    const product = this.products.find((x) => x.id === v);
    check(product, 'PRODUCT_UNAVAILABLE');
    return product;
  }
  private daysLate(c: Customer, now: number) {
    // The training station carries a two-week-old sample opening balance.
    const opening = this.openingBalances.get(c.id);
    if (!opening || !c.principal) return 0;
    const paid = this.entries
      .filter((e) => e.kind === 'REPAYMENT' && e.customerId === c.id && e.at >= opening.since)
      .reduce((n, e) => n + (e.principal || 0), 0);
    return paid >= opening.amount
      ? 0
      : Math.max(
          0,
          14 + (Date.parse(day(now)) - Date.parse(day(Date.parse(opening.since)))) / dayMs - c.dueDays,
        );
  }
  private checkSpend(r: Approval, now: number) {
    const c = this.customers.find((c) => c.id === r.customerId);
    check(c, 'ACCOUNT_UNAVAILABLE');
    check(c.blockAfterDays == null || this.daysLate(c, now) <= c.blockAfterDays, 'OVERDUE_BLOCKED');
    check(r.amount <= this.available(c, r.id), 'INSUFFICIENT_CREDIT');
    if (!r.driverId) return;
    const driver = this.drivers.find((d) => d.id === r.driverId && d.customerId === c.id);
    const memberId = r.driverId === driverId ? 'demo-DRIVER' : r.driverId;
    check(driver?.active && !this.access.some((a) => a.id === memberId && !a.active), 'DRIVER_UNAVAILABLE');
    const used =
      sum(this.bills, (b) => (b.driverId === driver.id && day(b.at) === day(now) ? b.amount : 0)) +
      sum(this.requests, (b) => (b.driverId === driver.id && b.id !== r.id && reserved(b) ? b.amount : 0));
    check(
      r.amount <= (driver.transactionLimit ?? Infinity) && used + r.amount <= (driver.dailyLimit ?? Infinity),
      'DRIVER_LIMIT',
    );
  }
  private manage(action: string, p: Payload): Payload {
    const owner = this.role === 'OWNER';
    const account = this.customers.find((c) => c.id === p.customerId);
    switch (action) {
      case 'product': {
        check(owner);
        const nozzle = upper(p.nozzle),
          stock = amount(p.stock, 'INVALID_QUANTITY', 0, 1e10);
        check(
          nozzle && nozzle.length <= 40 && !this.products.some((q) => q.nozzle === nozzle),
          'PRODUCT_UNAVAILABLE',
        );
        const row = {
          id: id(),
          name: name(p.name),
          nozzle,
          stock,
          rate: amount(p.rate, 'PRICE_OR_STOCK', 1, 1e6),
          capacity:
            p.capacity == null ? null : amount(p.capacity, 'INVALID_QUANTITY', Math.max(1, stock), 1e10),
        };
        this.products.push(row);
        return { id: row.id };
      }
      case 'price': {
        check(owner);
        const product = this.product(p.productId);
        product.rate = amount(p.rate, 'PRICE_OR_STOCK', 1, 1e6);
        return { id: product.id };
      }
      case 'policy': {
        check(owner);
        this.managerLimit = amount(p.limit, 'INVALID_LIMIT');
        return { id: 'manager-limit' };
      }
      case 'customer': {
        check(this.admin);
        const row = customer(id(), name(p.name), phone(p.phone), amount(p.limit, 'INVALID_LIMIT'));
        check(!this.customers.some((x) => x.phone === row.phone), 'DUPLICATE_CUSTOMER');
        check(owner || row.limit <= this.managerLimit, 'MANAGER_LIMIT');
        this.customers.push(row);
        return { id: row.id };
      }
      case 'terms': {
        check(owner);
        check(account, 'ACCOUNT_UNAVAILABLE');
        const committed = account.limit - this.available(account);
        if (p.targetAvailable != null) {
          const available = amount(p.targetAvailable, 'INVALID_TERMS');
          check(p.limit === committed + available, 'BALANCE_CHANGED');
        }
        const terms = {
          limit: amount(p.limit, 'INVALID_TERMS', committed),
          rateBps: amount(p.rateBps, 'INVALID_TERMS', 0, 10000),
          dueDays: amount(p.dueDays, 'INVALID_TERMS', 0, 3650),
          graceDays: amount(p.graceDays, 'INVALID_TERMS', 0, 3650),
        };
        if ('blockAfterDays' in p)
          account.blockAfterDays =
            p.blockAfterDays == null ? null : amount(p.blockAfterDays, 'INVALID_TERMS', 0, 3650);
        if (typeof p.overdueReminders === 'boolean') account.overdueReminders = p.overdueReminders;
        Object.assign(account, terms);
        return { id: account.id };
      }
      case 'driver': {
        check(
          account && (this.admin || (this.role === 'CUSTOMER' && account.id === accountId)),
          'ACCOUNT_UNAVAILABLE',
        );
        const row: DriverInfo = {
          id: id(),
          customerId: account.id,
          name: name(p.name),
          phone: phone(p.phone),
          active: true,
          ...driverLimits(p),
        };
        check(!this.drivers.some((d) => d.phone === row.phone), 'DUPLICATE_DRIVER');
        this.drivers.push(row);
        return { id: row.id };
      }
      case 'driver_limits':
      case 'toggle_driver': {
        const driver = this.drivers.find((d) => d.id === p.id);
        check(
          driver && (this.admin || (this.role === 'CUSTOMER' && driver.customerId === accountId)),
          'DRIVER_UNAVAILABLE',
        );
        if (action === 'driver_limits') {
          check('transactionLimit' in p && 'dailyLimit' in p, 'INVALID_LIMIT');
          Object.assign(driver, driverLimits(p));
          return { id: driver.id };
        }
        check(typeof p.active === 'boolean', 'DRIVER_UNAVAILABLE');
        driver.active = p.active;
        if (!driver.active) {
          if (driver.id === driverId) this.credentials.DRIVER = '';
          for (const r of this.requests) if (r.driverId === driver.id && waiting(r)) r.status = 'CANCELLED';
        }
        return { id: driver.id };
      }
      case 'set_access': {
        check(owner);
        const member = this.access.find((a) => a.id === p.id);
        check(member && typeof p.active === 'boolean', 'ACCESS_UNAVAILABLE');
        if (!p.active) {
          const affected = this.requests.filter(
            (r) =>
              member.id === 'demo-' + r.actor ||
              (member.id === 'demo-CUSTOMER' && r.customerId === accountId) ||
              (member.role === 'DRIVER' &&
                r.driverId === (member.id === 'demo-DRIVER' ? driverId : member.id)),
          );
          check(
            !this.shifts.some((sh) => sh.staff === member.name && sh.status === 'OPEN') &&
              !affected.some((r) => r.status === 'DISPENSING'),
            'ACCESS_BUSY',
          );
          for (const r of affected) if (waiting(r)) r.status = 'CANCELLED';
          if (member.id === 'demo-CUSTOMER') this.credentials.CUSTOMER = '';
          if (member.id === 'demo-DRIVER') this.credentials.DRIVER = '';
          this.collection = undefined;
        }
        member.active = p.active;
        return { id: member.id };
      }
      case 'link': {
        check(
          this.admin &&
            (p.role === 'CUSTOMER' ||
              p.role === 'DRIVER' ||
              (owner && (p.role === 'MANAGER' || p.role === 'ATTENDANT'))),
        );
        const number = phone(p.phone);
        check(!this.members.has(number), 'EXISTING_MEMBERSHIP');
        const subject =
          p.role === 'CUSTOMER'
            ? this.customers.find((c) => c.phone === number)
            : p.role === 'DRIVER'
              ? this.drivers.find((d) => d.phone === number && d.active)
              : { id: id() };
        check(subject, 'LINK_UNAVAILABLE');
        const displayName = 'name' in subject ? subject.name : name(p.name);
        if (p.role === 'MANAGER' || p.role === 'ATTENDANT')
          this.team.push({ id: subject.id, role: p.role, name: displayName });
        this.access.push({
          id: subject.id,
          role: p.role,
          name: displayName,
          active: true,
          phoneLast4: number.slice(-4),
        });
        this.members.add(number);
        return { id: subject.id };
      }
      default:
        throw new Error('BUNK_FORBIDDEN');
    }
  }

  private post(action: string, p: Payload, now: number) {
    check(this.staff);
    const method = methodOf(p.method);
    const reference = method === 'CASH' || method === 'CREDIT' ? null : upper(p.reference);
    if (reference !== null) {
      check(/^[A-Z0-9][A-Z0-9._:/-]{0,99}$/.test(reference), 'REFERENCE_REQUIRED');
      check(
        ![...this.bills, ...this.entries].some((b) => b.method === method && b.reference === reference),
        'DUPLICATE_REFERENCE',
      );
    }
    const shift = this.activeShift;
    const record = {
      id: id(),
      at: stamp(now),
      staff: this.actor,
      reference,
      shiftId: shift?.id ?? null,
      reversed: false,
    };
    if (action === 'repay') {
      check(method !== 'CREDIT', 'PAYMENT_METHOD');
      const c = this.customers.find((c) => c.id === p.customerId);
      check(c, 'INVALID_REPAYMENT');
      if (!this.admin)
        check(
          this.collection?.account === c.id &&
            this.collection.shift === shift?.id &&
            this.collection.expires > now &&
            [this.driverToken, this.customerToken].includes(this.collection.token),
          'QR_INVALID',
        );
      if (p.driverId != null) {
        check(method === 'CASH', 'DIGITAL_CUSTOMER_ONLY');
        check(
          this.drivers.some((d) => d.id === p.driverId && d.active && d.customerId === c.id),
          'DRIVER_UNAVAILABLE',
        );
      }
      const principal = amount(p.principal ?? 0, 'INVALID_REPAYMENT');
      const interest = amount(p.interest ?? 0, 'INVALID_REPAYMENT');
      check(principal + interest > 0, 'INVALID_REPAYMENT');
      check(principal <= c.principal && interest <= c.interest, 'OVERPAYMENT');
      const row: Entry = {
        ...blank,
        ...record,
        transactionId: id(),
        customerId: c.id,
        label: c.name,
        kind: 'REPAYMENT',
        method,
        principal,
        interest,
        amount: principal + interest,
      };
      c.principal -= principal;
      if (!this.admin) this.collection = undefined;
      c.interest -= interest;
      this.entries.unshift(row);
    } else {
      const product = this.product(p.productId);
      const nozzle = upper(p.nozzle),
        plate = vehicleNumber(p.vehicle, method === 'CREDIT');
      check(plate !== null, 'VEHICLE_INVALID');
      const vehicle = plate || null;
      check(
        product.nozzle === nozzle &&
          (!shift || shift.nozzle === nozzle) &&
          !this.shifts.some((s) => s.nozzle === nozzle && s.status === 'OPEN' && s !== shift),
        'PRODUCT_UNAVAILABLE',
      );
      const charge = amount(p.amount, 'PRICE_OR_STOCK', 1),
        volume = amount(p.volume, 'PRICE_OR_STOCK', 1, product.stock);
      const r = this.requests.find((q) => q.id === p.requestId);
      if (method === 'CREDIT') {
        check(
          r?.status === 'DISPENSING' &&
            r.actor === this.role &&
            r.shiftId === record.shiftId &&
            r.productId === product.id &&
            vehicle === r.vehicle &&
            r.amount >= charge,
          'APPROVAL_REQUIRED',
        );
      } else check(p.requestId == null, 'REQUEST_MISMATCH');
      const rate = r?.rate ?? product.rate;
      check(nearer(volume, rate, 1000) === charge || nearer(charge, 1000, rate) === volume, 'PRICE_OR_STOCK');
      const row: Bill = {
        ...record,
        amount: charge,
        volume,
        rate,
        vehicle,
        nozzle,
        method,
        productId: product.id,
        customer: r?.customer ?? null,
        transactionId: r ? id() : null,
        customerId: r?.customerId ?? null,
        driverId: r?.driverId ?? null,
        requestId: r?.id ?? null,
        approvedAmount: r?.amount ?? null,
      };
      if (r) {
        const account = this.customers.find((c) => c.id === r.customerId);
        check(account, 'ACCOUNT_UNAVAILABLE');
        account.principal += charge;
        r.status = 'COMPLETED';
      }
      product.stock -= volume;
      this.bills.unshift(row);
    }
    return { id: record.id };
  }

  private handover(action: string, p: Payload, now: number) {
    check(this.staff);
    if (action === 'open_shift') {
      const nozzle = upper(p.nozzle);
      check(
        this.products.some((p) => p.nozzle === nozzle),
        'PRODUCT_UNAVAILABLE',
      );
      check(
        !this.activeShift && !this.shifts.some((s) => s.status === 'OPEN' && s.nozzle === nozzle),
        'SHIFT_UNAVAILABLE',
      );
      const row = shift(
        id(),
        nozzle,
        this.actor,
        stamp(now),
        amount(p.opening, 'INVALID_QUANTITY'),
        amount(p.float, 'INVALID_ENTRY'),
      );
      this.shifts.unshift(row);
      return { id: row.id };
    }
    if (action === 'close_shift') {
      const current = this.activeShift;
      check(current && current.id === p.id, 'SHIFT_REQUIRED');
      const requests = this.requests.filter((r) => r.shiftId === current.id);
      check(!requests.some((r) => r.status === 'DISPENSING'), 'ACTIVE_FILL');
      const closing = amount(p.closing, 'INVALID_QUANTITY', current.opening),
        cash = amount(p.cash, 'INVALID_ENTRY');
      const bills = this.bills.filter((b) => b.shiftId === current.id);
      const entries = this.entries.filter((e) => e.shiftId === current.id && e.method === 'CASH');
      const expectedCash =
        current.float +
        sum(bills, (b) => (b.method === 'CASH' ? b.amount : 0)) +
        sum(entries, (e) => (e.kind === 'REPAYMENT' ? e.amount : -e.amount));
      const expectedMeter = current.opening + sum(bills, (b) => b.volume);
      for (const r of requests) if (waiting(r)) r.status = 'CANCELLED';
      Object.assign(current, { status: 'SUBMITTED', expectedCash, expectedMeter, cash, closing });
      return { id: current.id };
    }
    const current = this.shifts.find((s) => s.id === p.id);
    check(
      this.admin &&
        current?.status === 'SUBMITTED' &&
        (this.role === 'OWNER' ||
          (current.expectedCash === current.cash && current.expectedMeter === current.closing)),
      'SHIFT_UNAVAILABLE_OR_OWNER_REQUIRED',
    );
    current.status = 'CLOSED';
    return { id: current.id };
  }

  private entry(p: Payload, now: number) {
    const label = field(p.label);
    const row: Entry = {
      ...blank,
      id: id(),
      at: stamp(now),
      staff: this.actor,
      shiftId: this.activeShift?.id ?? null,
      kind: 'DISPUTE',
      label,
      customerId: this.staff ? null : accountId,
      amount: 0,
    };
    check(label.length <= 200, 'INVALID_ENTRY');
    switch (p.kind) {
      case 'DISPUTE':
        check(label, 'REASON_REQUIRED');
        break;
      case 'CHECK_IN':
      case 'CHECK_OUT': {
        check(this.staff);
        const prev = this.entries.find(
          (e) => e.staff === this.actor && (e.kind === 'CHECK_IN' || e.kind === 'CHECK_OUT'),
        );
        check((prev?.kind === 'CHECK_IN') === (p.kind === 'CHECK_OUT'), 'ATTENDANCE_ORDER');
        break;
      }
      case 'DAY_CLOSE': {
        check(this.admin);
        check(
          this.shifts.every((s) => s.status === 'CLOSED') &&
            !this.requests.some((r) => r.status === 'DISPENSING' || (!r.advance && waiting(r))),
          'DAY_PENDING',
        );
        break;
      }
      case 'PURCHASE':
      case 'SUPPLIER_PAYMENT':
      case 'EXPENSE': {
        check(this.admin);
        check(label, 'INVALID_ENTRY');
        row.amount = amount(p.amount, 'INVALID_ENTRY', 1);
        if (p.kind === 'PURCHASE') {
          const prod = this.product(p.productId);
          row.volume = amount(p.volume, 'INVALID_QUANTITY', 1, (prod.capacity ?? 1e10) - prod.stock);
          row.productId = prod.id;
          prod.stock += row.volume;
        } else {
          const method = methodOf(p.method ?? 'CASH');
          check(method !== 'CREDIT', 'PAYMENT_METHOD');
          row.method = method;
          if (p.kind === 'SUPPLIER_PAYMENT') {
            const supplier = this.suppliers.find((s) => s.name.toLowerCase() === label.toLowerCase());
            check(supplier && supplier.due >= row.amount, 'SUPPLIER_OVERPAYMENT');
          }
        }
        break;
      }
      default:
        throw new Error('BUNK_FORBIDDEN');
    }
    row.kind = p.kind;
    row.label = label || row.kind;
    this.entries.unshift(row);
    return { id: row.id };
  }
}

function waiting(r: RequestRow) {
  return r.status === 'PENDING' || r.status === 'APPROVED';
}
function reserved(r: RequestRow) {
  return r.status === 'APPROVED' || r.status === 'DISPENSING';
}
