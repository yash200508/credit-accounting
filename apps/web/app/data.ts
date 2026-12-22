/** The authenticated bunk RPC uses paise and millilitres, never decimal floats. */
export type Role = 'OWNER' | 'MANAGER' | 'ATTENDANT' | 'CUSTOMER' | 'DRIVER';
export type AccessMember = {
  id: string;
  name: string;
  role: Exclude<Role, 'OWNER'>;
  phoneLast4?: string | null;
  active: boolean;
};
export function stationPhone(value: string): string | null {
  const digits = value.trim().replace(/[ ()-]/g, '');
  if (/^\d{10}$/.test(digits)) return '+91' + digits;
  return /^\+[1-9]\d{7,14}$/.test(digits) ? digits : null;
}
export type Payload = Record<string, unknown>;
export type Method = 'CASH' | 'UPI' | 'BANK' | 'CARD' | 'CREDIT';
export type Product = {
  id: string;
  name: string;
  nozzle: string;
  rate: number;
  stock: number | null;
  capacity?: number | null;
};
export type Customer = {
  id: string;
  name: string;
  phone: string;
  address?: string;
  limit: number;
  principal: number;
  interest: number;
  available: number;
  dueDays: number;
  graceDays: number;
  rateBps: number;
  loginLinked?: boolean;
  paperHistory?: boolean;
  daysLate?: number;
  blockAfterDays?: number | null;
  overdueReminders?: boolean;
};
export type Driver = {
  id: string;
  name: string;
  customerId: string;
  active: boolean;
  transactionLimit?: number | null;
  dailyLimit?: number | null;
};
type Dated = { id: string; at: string };
export type RequestRow = Dated & {
  advance?: boolean;
  driverId?: string | null;
  customerId: string;
  customer: string;
  driver: string | null;
  vehicle: string;
  productId: string;
  amount: number;
  rate: number;
  expires: string;
  mine: boolean;
  status: 'PENDING' | 'APPROVED' | 'DISPENSING' | 'CANCELLED' | 'REJECTED' | 'COMPLETED' | 'EXPIRED';
};

// A fill that already started remains authorized until it is posted or cancelled.
export function approvalDeadline(row: Pick<RequestRow, 'status' | 'expires'>) {
  if (row.status !== 'PENDING' && row.status !== 'APPROVED') return Infinity;
  return Date.parse(row.expires) || 0;
}

// Project only the status locally. Balances must come from a fresh station snapshot.
export function expireRequests(state: State, now = Date.now()): State {
  if (!state.requests.some((row) => approvalDeadline(row) <= now)) return state;
  return {
    ...state,
    requests: state.requests.map((row) =>
      approvalDeadline(row) <= now ? { ...row, status: 'EXPIRED' } : row,
    ),
  };
}

// Syntax only. Preserve the original separators so the bill matches its approval.
// null means invalid and '' means an omitted optional walk-in plate.
export function vehicleNumber(value: unknown, required = true): string | null {
  if (value == null) return required ? null : '';
  if (typeof value !== 'string') return null;
  const display = value.replace(/^ +| +$/g, '');
  if (!display && !required) return '';
  if (display.length > 32 || !/^[a-zA-Z0-9]+(?:[ -]+[a-zA-Z0-9]+)*$/.test(display)) return null;
  const plate = display.toUpperCase();
  return /^(?:[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$/.test(
    plate.replace(/[ -]/g, ''),
  )
    ? plate
    : null;
}

type Recorded = Dated & {
  shiftId: string | null;
  customerId: string | null;
  amount: number;
  reference: string | null;
  staff: string;
  transactionId: string | null;
  reversed: boolean;
};
export type Bill = Recorded & {
  requestId?: string | null;
  approvedAmount?: number | null;
  productId: string;
  rate: number;
  nozzle: string;
  driverId: string | null;
  customer: string | null;
  vehicle: string | null;
  volume: number;
  method: Method;
};
export type Entry = Recorded & {
  mine?: boolean;
  kind:
    | 'CHECK_IN'
    | 'CHECK_OUT'
    | 'DISPUTE'
    | 'DAY_CLOSE'
    | 'EXPENSE'
    | 'SUPPLIER_PAYMENT'
    | 'PURCHASE'
    | 'REPAYMENT';
  label: string;
  method: Exclude<Method, 'CREDIT'> | null;
  productId: string | null;
  volume: number | null;
  principal: number | null;
  interest: number | null;
};
export type Shift = Dated & {
  staff: string;
  nozzle: string;
  opening: number;
  float: number;
  status: 'OPEN' | 'SUBMITTED' | 'CLOSED';
  mine: boolean;
  closing: number | null;
  cash: number | null;
  expectedCash: number | null;
  expectedMeter: number | null;
};
export type State = {
  adjustments?: { id: string; customerId: string; at: string; delta: number; reason: string }[];
  accessMembers?: AccessMember[];
  bookOpening?: {day: string; cash: number; bank:number; stockCost:number; due:number; principal:number; interest:number; accounts:number; count:number; bookRef:string};
  team?: { id: string; name: string; role: 'OWNER' | 'MANAGER' | 'ATTENDANT' }[];
  timeZone?: string;
  daily?: {
    day: string;
    sales: number;
    volume: number;
    bills: number;
    collections: number;
    repayments: number;
  }[];
  suppliers?: { name: string; due: number }[];
  role: Role;
  userId: string;
  name: string;
  station: string;
  stationId: string;
  stations: { id: string; name: string }[];
  managerLimit: number | null;
  products: Product[];
  customers: Customer[];
  drivers: Driver[];
  requests: RequestRow[];
  bills: Bill[];
  entries: Entry[];
  shifts: Shift[];
};
export type BunkState = State;

// Parse human input as decimal text. Exponents, rounding away extra decimal
// places and unsafe integers would all allow a charge the user didn't enter.
export function scaled(text: string, digits = 2): number | null {
  const raw = text.trim();
  if (!Number.isInteger(digits) || digits < 0 || digits > 12 || !/^\d+(?:\.\d+)?$/.test(raw)) return null;
  const [whole, fraction = ''] = raw.split('.');
  if (fraction.length > digits) return null;
  const value = Number(whole + fraction.padEnd(digits, '0'));
  return Number.isSafeInteger(value) ? value : null;
}

export function decimal(value: number, digits = 2): string {
  if (!Number.isSafeInteger(value)) throw new RangeError('Expected integer paise or millilitres');
  const raw = String(Math.abs(value)).padStart(digits + 1, '0');
  return (value < 0 ? '-' : '') + (digits ? raw.slice(0, -digits) + '.' + raw.slice(-digits) : raw);
}

const grouped = new Intl.NumberFormat('en-IN', { maximumFractionDigits: 0 });
function formatted(value: number, digits: number, trim: boolean): string {
  const [whole, fraction] = decimal(Math.abs(value), digits).split('.');
  const part = trim ? fraction.replace(/0+$/, '') : fraction;
  return grouped.format(Number(whole)) + (part ? '.' + part : '');
}
export function money(value: number | undefined | null): string {
  if (value == null || !Number.isSafeInteger(value)) return '—';
  return (value < 0 ? '−' : '') + '₹' + formatted(value, 2, value % 100 === 0);
}
export function litres(ml: number | undefined | null): string {
  if (ml == null || !Number.isSafeInteger(ml)) return '—';
  return (ml < 0 ? '−' : '') + formatted(ml, 3, true) + ' L';
}
