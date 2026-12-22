import { createContext, useContext, useId, type ReactNode } from 'react';
import { ChevronLeft, ArrowRight, CircleHelp } from 'lucide-react';
import type { Customer, State, Payload, Product, Role } from './data';
import { money, litres } from './data';
import type { SupabaseClient } from '@supabase/supabase-js';
export type Lang = 'en' | 'te';
export type T = (en: string, te: string) => string;
export const tr =
  (lang: Lang): T =>
  (en, te) =>
    lang === 'te' ? te : en;
export type View =
  | 'home'
  | 'paper'
  | 'creditBooks'
  | 'sales'
  | 'accounts'
  | 'account'
  | 'stock'
  | 'shifts'
  | 'reports'
  | 'sale'
  | 'scan'
  | 'fill'
  | 'advance'
  | 'request'
  | 'requests'
  | 'receipt'
  | 'qr'
  | 'settings'
  | 'form'
  | 'repay'
  | 'expenses'
  | 'team'
  | 'payments';
export type Route = { view: View; id?: string; extra?: string; due?: Pick<Customer, 'principal' | 'interest'> };
export type System = {
  s: State;
  t: T;
  lang: Lang;
  route: Route;
  go: (v: View, id?: string, extra?: string, due?: Route['due']) => void;
  back: () => void;
  run: (a: string, p?: Payload) => Promise<Payload | null>;
  client: SupabaseClient | null;
  busy: boolean;
  refresh: () => void;
  more: (k: 'bills' | 'entries' | 'shifts') => void;
  hasMore: (k: 'bills' | 'entries' | 'shifts') => boolean;
  toast: (msg: string, bad?: boolean) => void;
  demoToken?: string;
  qr: string;
  setQr: (qr: string) => void;
  admin: boolean;
  staff: boolean;
  owner: boolean;
  setMode: (m: Mode) => void;
  mode: Mode;
  toggleLang: () => void;
  logout: () => void;
};
export type Mode = 'light' | 'dark' | 'system';
export const App = createContext<System | null>(null);
export const useApp = () => useContext(App)!;
export const roles: Role[] = ['OWNER', 'MANAGER', 'ATTENDANT', 'CUSTOMER', 'DRIVER'];
const names: Record<string, [string, string]> = {
  OWNER: ['Owner', 'యజమాని'],
  MANAGER: ['Manager', 'మేనేజర్'],
  ATTENDANT: ['Attendant', 'సిబ్బంది'],
  CUSTOMER: ['Customer', 'ఖాతాదారు'],
  DRIVER: ['Driver', 'డ్రైవర్'],
  CREDIT: ['Credit', 'అరువు'],
  CASH: ['Cash', 'నగదు'],
  BANK: ['Bank', 'బ్యాంకు'],
  CARD: ['Card', 'కార్డు'],
  UPI: ['UPI', 'యూపీఐ'],
  PENDING: ['Awaiting approval', 'అనుమతి కోసం'],
  APPROVED: ['Approved', 'అనుమతించారు'],
  DISPENSING: ['Dispensing', 'ఇంధనం ఇస్తున్నారు'],
  EXPIRED: ['Expired', 'గడువు ముగిసింది'],
  CANCELLED: ['Cancelled', 'రద్దయింది'],
  REJECTED: ['Declined', 'తిరస్కరించారు'],
  COMPLETED: ['Billed', 'బిల్లు ఇచ్చారు'],
  OPEN: ['Open', 'తెరిచి ఉంది'],
  SUBMITTED: ['Under review', 'పరిశీలనలో'],
  CLOSED: ['Closed', 'ముగిసింది'],
  REPAYMENT: ['Repayment', 'చెల్లింపు'],
  EXPENSE: ['Expense', 'ఖర్చు'],
  PURCHASE: ['Purchase', 'కొనుగోలు'],
  SUPPLIER_PAYMENT: ['Supplier payment', 'సరఫరాదారుకు చెల్లింపు'],
  DAY_CLOSE: ['Day close', 'రోజు ముగింపు'],
  DISPUTE: ['Dispute', 'ఫిర్యాదు'],
  CHECK_IN: ['Check in', 'హాజరు నమోదు'],
  CHECK_OUT: ['Check out', 'నిష్క్రమణ'],
  Petrol: ['Petrol', 'పెట్రోల్'],
  Diesel: ['Diesel', 'డీజిల్'],
};
export const label = (t: T, n?: string | null) => (n ? (names[n] ? t(...names[n]) : n) : '—');
export const initials = (name: string) =>
  name
    ?.split(' ')
    .slice(0, 2)
    .map((w) => w[0])
    .join('')
    .toUpperCase();
export const ref = (id: string) =>
  '#' + (id.startsWith('bill-') ? id.slice(5) : id.slice(0, 8)).toUpperCase();
export const formatDate = (stamp: string, lang: Lang, zone = 'Asia/Kolkata', time = true) =>
  new Date(stamp).toLocaleString(lang === 'te' ? 'te-IN' : 'en-IN', {
    day: 'numeric',
    month: 'short',
    year: time ? undefined : 'numeric',
    hour: time ? 'numeric' : undefined,
    minute: time ? '2-digit' : undefined,
    timeZone: zone,
  });
export const dateKey = (stamp: string | number, zone = 'Asia/Kolkata') =>
  new Date(stamp).toLocaleDateString('sv-SE', { timeZone: zone });
export function download(title: string, rows: unknown[][]) {
  const csv = rows
    .map((row) =>
      row
        .map((item) => {
          let s = String(item ?? '');
          if (typeof item === 'string' && /^[\s]*[=+@-]/.test(s)) s = "'" + s;
          return '"' + s.replaceAll('"', '""') + '"';
        })
        .join(','),
    )
    .join('\r\n');
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob(['\ufeff', csv], { type: 'text/csv;charset=utf-8' }));
  a.download = title + '.csv';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
}
export function Brand() {
  return (
    <span className="brand">
      <svg width="28" height="34" viewBox="0 0 34 41" aria-hidden>
        <path d="M1 19L16 3Q19 0 22 3L31 12 22 21 17 16 10 24Z" fill="var(--tone)" />
        <path d="M1 28L10 20 17 27 29 15Q38 25 27 35Q16 44 6 35Z" fill="#6699ff" />
      </svg>
      Bunkwise
    </span>
  );
}
export function Pump({ p }: { p: Product }) {
  return (
    <div aria-hidden className={'pump ' + (/diesel|డీజిల్/i.test(p.name) ? 'diesel' : '')}>
      <span>{p.nozzle.slice(0, 4)}</span>
    </div>
  );
}
export function PageTitle({ title, children }: { title: string; children?: ReactNode }) {
  const { back, t } = useApp();
  return (
    <div className="title">
      <div className="inline">
        <button className="icon round" onClick={back} aria-label={t('Back', 'వెనక్కి')}>
          <ChevronLeft />
        </button>
        <h1>{title}</h1>
      </div>
      <div className="inline">{children}</div>
    </div>
  );
}
export function Link({ children, onClick }: { children: ReactNode; onClick: () => void }) {
  return (
    <button type="button" className="link" onClick={onClick}>
      {children}
      <ArrowRight size={17} />
    </button>
  );
}
export function Empty() {
  const { t } = useApp();
  return <div className="empty">{t('No records yet', 'ఇంకా వివరాలు లేవు')}</div>;
}
export function Pairs({ rows }: { rows: [string, ReactNode][] }) {
  return (
    <dl>
      {rows.map(([k, v], i) => (
        <div className="between" key={i}>
          <dt>{k}</dt>
          <dd>{v ?? '—'}</dd>
        </div>
      ))}
    </dl>
  );
}
export function More({ kind }: { kind: 'bills' | 'entries' | 'shifts' }) {
  const { hasMore, more, t, busy } = useApp();
  return hasMore(kind) ? (
    <button disabled={busy} onClick={() => more(kind)}>
      {t('Load older records', 'పాత వివరాలు చూడండి')}
    </button>
  ) : null;
}
export function Bills({ items, short = false }: { items: State['bills']; short?: boolean }) {
  const { s, t, lang, go } = useApp();
  return (
    <>
      {!items.length ? (
        <Empty />
      ) : (
        <div className="table-wrap">
          <table className={'bills ' + (short ? 'short' : '')}>
            <thead>
              <tr>
                {[
                  t('Bill no.', 'బిల్లు'),
                  t('Customer', 'ఖాతాదారు'),
                  t('Nozzle', 'నాజిల్'),
                  t('Time', 'సమయం'),
                  t('Payment', 'చెల్లింపు'),
                  t('Amount', 'మొత్తం'),
                ].map((n) => (
                  <th key={n}>{n}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {items.map((b) => (
                <tr key={b.id} onClick={() => go('receipt', b.id)}>
                  <td>
                    <button className="text">{ref(b.id)}</button>
                  </td>
                  <td>
                    {b.customer || t('Walk-in', 'సాధారణ విక్రయం')}
                    {!short && (
                      <small>
                        {b.vehicle} · {litres(b.volume)}
                      </small>
                    )}
                  </td>
                  <td>{b.nozzle}</td>
                  <td>
                    {short
                      ? new Date(b.at).toLocaleTimeString(lang === 'en' ? 'en-IN' : 'te-IN', {
                          hour: 'numeric',
                          minute: '2-digit',
                          timeZone: s.timeZone,
                        })
                      : formatDate(b.at, lang, s.timeZone)}
                  </td>
                  <td>
                    <span className={'pill ' + b.method}>{label(t, b.method)}</span>
                  </td>
                  <td>
                    <b>{money(b.amount)}</b>
                    {b.reversed && <small className="danger">{t('Reversed', 'రద్దు')}</small>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
export function Spark({ values }: { values: number[] }) {
  const id = useId();
  if (values.length < 2) return null;
  const hi = Math.max(...values),
    lo = Math.min(...values);
  const d = line(
    values.map((v, i) => [(i * 119) / (values.length - 1), 34 - (30 * (v - lo)) / (hi - lo || 1)]),
  );
  return (
    <svg className="spark" viewBox="-2 0 124 45" aria-hidden>
      <defs>
        <linearGradient id={id} x2="0" y2="1">
          <stop stopColor="currentColor" stopOpacity=".26" />
          <stop offset="100%" stopColor="currentColor" stopOpacity="0" />
        </linearGradient>
      </defs>
      <path d={d + 'V45H0Z'} fill={'url(#' + id + ')'} />
      <path d={d} stroke="currentColor" strokeWidth="2.3" fill="none" />
    </svg>
  );
}
export function line(points: number[][]) {
  return points.reduce((d, [x, y], i) => {
    if (!i) return 'M' + x + ' ' + y;
    const [a, b] = points[i - 1],
      u = 0.42 * (x - a);
    return d + ' C' + [a + u, b, x - u, y, x, y].join(' ');
  }, '');
}
export function Help({ children }: { children: ReactNode }) {
  return (
    <p className="note">
      <CircleHelp size={18} />
      {children}
    </p>
  );
}
