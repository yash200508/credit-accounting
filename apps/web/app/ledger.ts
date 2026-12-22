import { decimal, type Customer, type State } from './data';
import type { T } from './kit';

export type Line = {
  id: string;
  date: string;
  kind: string;
  p: number;
  i: number;
  receipt?: string;
  vehicle?: string;
  method?: string;
  reason?: string;
  original?: string;
};
export type Statement = {
  userId: string;
  stationId: string;
  accountId: string;
  month: string;
  currentMonth: string;
  version: number;
  count: number;
  openingP: number;
  openingI: number;
  closingP: number;
  closingI: number;
  rows: Line[];
};
type Scope = Pick<State, 'userId' | 'stationId'> & { accountId: string };
function check(ok: boolean) {
  if (!ok) throw Error('Incomplete or changed statement');
}

// Split by server page, never by the dashboard's loaded bill count. The first
// page pins the month at midnight. Discard the whole export on a racing post.
export async function readStatement(
  scope: Scope,
  month: string,
  fetchPage: (period: string, offset: number) => Promise<Statement>,
): Promise<Statement> {
  let result: Statement | undefined;
  const ids = new Set<string>();
  const lines: Line[] = [];
  do {
    const page: Statement = await fetchPage(result?.month ?? month, lines.length);
    check(
      page.userId === scope.userId &&
        page.stationId === scope.stationId &&
        page.accountId === scope.accountId,
    );
    check(page.month === (month === 'current' ? page.currentMonth : month));
    check(
      [page.version, page.count, page.openingP, page.openingI, page.closingP, page.closingI].every(
        Number.isSafeInteger,
      ),
    );
    check(page.count >= 0 && page.version >= page.count && (page.count === 0 || page.rows.length > 0));
    if (result)
      check(result.version === page.version && result.count === page.count && result.month === page.month);
    result ??= page;
    for (const row of page.rows) {
      check(
        !!row.id &&
          !ids.has(row.id) &&
          [row.p, row.i].every(Number.isSafeInteger) &&
          (page.month === 'all' || page.month === 'paper' || row.date.slice(0, 7) === page.month),
      );
      ids.add(row.id);
      lines.push(row);
    }
  } while (lines.length < result.count);
  let p = result.openingP,
    i = result.openingI;
  for (const r of lines) {
    p += r.p;
    i += r.i;
    check([p, i, p + i].every(Number.isSafeInteger));
  }
  check(lines.length === result.count && p === result.closingP && i === result.closingI);
  return { ...result, rows: lines };
}

// Sample data has a pre-existing balance and no server postings. This adapter is
// used only by the explicitly enabled offline demo, never on a failed RPC.
export function sampleStatement(s: State, c: Customer, period: string): Statement {
  const day = (stamp: string | number) =>
    new Date(stamp).toLocaleDateString('sv-SE', {
      timeZone: s.timeZone ?? 'Asia/Kolkata',
    });
  const currentMonth = day(Date.now()).slice(0, 7);
  const month = period === 'current' ? currentMonth : period;
  const rows: Line[] = [];
  for (const b of s.bills)
    if (b.customerId === c.id && b.method === 'CREDIT' && !b.reversed)
      rows.push({
        id: b.id,
        date: day(b.at),
        kind: 'FUEL_CREDIT',
        p: b.amount,
        i: 0,
        vehicle: b.vehicle ?? '',
        method: b.method,
      });
  for (const e of s.entries)
    if (e.customerId === c.id && e.kind === 'REPAYMENT' && !e.reversed)
      rows.push({
        id: e.id,
        date: day(e.at),
        kind: 'CUSTOMER_REPAYMENT',
        p: -(e.principal ?? e.amount - (e.interest ?? 0)),
        i: -(e.interest ?? 0),
        method: e.method ?? '',
      });
  for (const a of s.adjustments ?? [])
    if (a.customerId === c.id)
      rows.push({
        id: a.id,
        date: day(a.at),
        kind: a.delta > 0 ? 'PRINCIPAL_INCREASE' : 'PRINCIPAL_DECREASE',
        p: a.delta,
        i: 0,
        reason: a.reason,
      });
  rows.sort((a, b) => a.date.localeCompare(b.date));
  let openingP = c.principal,
    openingI = c.interest,
    closingP = c.principal,
    closingI = c.interest;
  for (const row of rows) {
    const m = row.date.slice(0, 7);
    if (month === 'all' || m >= month) {
      openingP -= row.p;
      openingI -= row.i;
    }
    if (month !== 'all' && m > month) {
      closingP -= row.p;
      closingI -= row.i;
    }
  }
  const selected = rows.filter((r) => month === 'all' || r.date.slice(0, 7) === month);
  return {
    stationId: s.stationId,
    userId: s.userId,
    accountId: c.id,
    month,
    currentMonth,
    version: rows.length,
    count: selected.length,
    openingP,
    openingI,
    closingP,
    closingI,
    rows: selected,
  };
}

const kinds: Record<string, [string, string]> = {
  CREDIT: ['Credit purchase', 'అరువు కొనుగోలు'],
  PAYMENT: ['Principal payment', 'అసలు చెల్లింపు'],
  INTEREST: ['Interest charged', 'వడ్డీ విధింపు'],
  INTEREST_PAYMENT: ['Interest payment', 'వడ్డీ చెల్లింపు'],
  WAIVER: ['Interest waived', 'వడ్డీ మాఫీ'],
  RATE: ['Rate change', 'వడ్డీ రేటు మార్పు'],
  OPENING_PRINCIPAL: ['Opening principal', 'ప్రారంభ అసలు'],
  OPENING_INTEREST: ['Opening interest', 'ప్రారంభ వడ్డీ'],
  PRINCIPAL_INCREASE: ['Principal increase', 'అసలు పెంపు'],
  PRINCIPAL_DECREASE: ['Principal decrease', 'అసలు తగ్గింపు'],
  CUSTOMER_REPAYMENT: ['Payment received', 'చెల్లింపు'],
  INTEREST_CHARGE: ['Interest charged', 'వడ్డీ విధింపు'],
  FINANCIAL_REVERSAL: ['Reversal', 'రివర్సల్'],
  FUEL_CREDIT: ['Fuel purchase', 'ఇంధన కొనుగోలు'],
};
export const lineLabel = (t: T, kind: string) => (kinds[kind] ? t(...kinds[kind]) : kind);

export function ledgerRows(t: T, station: string, customer: string, statement: Statement): unknown[][] {
  const v = statement;
  const paper = v.month === 'paper';
  let running = v.openingP + v.openingI;
  // Debit and credit columns are positive, so signed payments remain numeric
  // without weakening CSV formula protection for names and adjustment reasons.
  const amount = (n: number) => (n ? decimal(n) : '');
  return [
    [t('Station', 'స్టేషన్'), station, t('Account', 'ఖాతా'), customer, v.accountId],
    [
      t('Period', 'కాలం'),
      paper
        ? t('Paper register', 'పాత ఖాతా పుస్తకం')
        : v.month === 'all'
          ? t('Full ledger', 'పూర్తి ఖాతా పుస్తకం')
          : v.month,
      t('Transactions', 'లావాదేవీలు'),
      v.count,
    ],
    ['', t('Principal INR', 'అసలు INR'), t('Interest INR', 'వడ్డీ INR'), t('Total INR', 'మొత్తం INR')],
    // Brought-forward amounts are dated rows in the archive. Its running
    // balance starts at zero and the closing amount is frozen at transfer.
    ...(paper
      ? []
      : [[t('Opening balance', 'ప్రారంభ బకాయి'), decimal(v.openingP), decimal(v.openingI), decimal(running)]]),
    [
      paper ? t('Balance at transfer', 'బదిలీ సమయానికి బకాయి') : t('Closing balance', 'ముగింపు బకాయి'),
      decimal(v.closingP),
      decimal(v.closingI),
      decimal(v.closingP + v.closingI),
    ],
    [],
    [
      t('Business date', 'వ్యాపార తేదీ'),
      t('Transaction', 'లావాదేవీ'),
      t('Principal debit', 'అసలు డెబిట్'),
      t('Principal credit', 'అసలు క్రెడిట్'),
      t('Interest debit', 'వడ్డీ డెబిట్'),
      t('Interest credit', 'వడ్డీ క్రెడిట్'),
      t('Balance INR', 'బకాయి INR'),
      t('Method', 'పద్ధతి'),
      t('Vehicle', 'వాహనం'),
      t('Receipt ID', 'రసీదు ID'),
      paper ? t('Entry number', 'నమోదు సంఖ్య') : t('Transaction ID', 'లావాదేవీ ID'),
      t('Reverses ID', 'రివర్సల్ ID'),
      paper ? t('Reference', 'వివరం') : t('Reason', 'కారణం'),
    ],
    ...v.rows.map((r) => [
      r.date,
      lineLabel(t, r.kind),
      amount(Math.max(r.p, 0)),
      amount(Math.max(-r.p, 0)),
      amount(Math.max(r.i, 0)),
      amount(Math.max(-r.i, 0)),
      decimal((running += r.p + r.i)),
      r.method,
      r.vehicle,
      r.receipt,
      r.id,
      r.original,
      r.reason,
    ]),
  ];
}
