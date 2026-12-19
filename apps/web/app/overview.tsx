import { useState } from 'react';
import {
  ArrowDownLeft,
  ArrowUpRight,
  CalendarDays,
  IndianRupee,
  Plus,
  ScanLine,
  Wallet,
  ChevronDown,
  Clock3,
  Fuel,
  RefreshCw,
  QrCode,
} from 'lucide-react';
import { useApp, Link, Empty, Pump, Bills, label, formatDate, Spark, line, Pairs, dateKey } from './kit';
import { money, litres } from './data';
import { Account } from './accounts';
import { Requests } from './sale';

export function Trend() {
  const { s, t, lang } = useApp();
  const [index, set] = useState(6);
  const days = s.daily || [],
    current = days.slice(-7),
    prev = days.slice(-14, -7);
  let peak = Math.max(100, ...days.map((d) => d.sales));
  const unit = 10 ** Math.floor(Math.log10(peak / 4));
  peak = Math.ceil(peak / (4 * unit)) * unit * 4;
  const curve = (arr: typeof days) => line(arr.map((v, i) => [68 + i * 82, 156 - (v.sales / peak) * 124]));
  const d = curve(current),
    x = 68 + 82 * index,
    y = 156 - ((current[index]?.sales || 0) / peak) * 124;
  return (
    <section className="panel trends">
      <div className="between">
        <h2>{t('Sales trend', 'అమ్మకాల ధోరణి')}</h2>
        <span className="inline">
          <CalendarDays size={16} />
          {t('Last 7 days', 'గత 7 రోజులు')}
        </span>
      </div>
      {current.length !== 7 ? (
        <Empty />
      ) : (
        <>
          <div className="legend">
            <i />
            {t('This week', 'ఈ వారం')}
            <i />
            {t('Previous week', 'గత వారం')}
          </div>
          <svg viewBox="0 0 580 190" role="img" aria-label={t('Daily sales', 'రోజువారీ అమ్మకాలు')}>
            <defs>
              <linearGradient id="area" x2="0" y2="1">
                <stop stopColor="#5c88ff" stopOpacity=".3" />
                <stop offset="100%" stopColor="#769fff" stopOpacity="0" />
              </linearGradient>
            </defs>
            {[0, 1, 2, 3, 4].map((i) => {
              const v = (peak * (4 - i)) / 400;
              return (
                <g key={i}>
                  <text x="0" y={37 + i * 31}>
                    {'₹' + (v >= 1e5 ? v / 1e5 + 'L' : v >= 1e3 ? v / 1e3 + 'K' : v)}
                  </text>
                  <path d={'M58 ' + (32 + i * 31) + 'H572'} stroke="var(--line)" strokeDasharray="4 5" />
                </g>
              );
            })}
            <path d={d + 'V156H68Z'} fill="url(#area)" />
            <path d={curve(prev)} stroke="var(--old)" strokeWidth="2.3" strokeDasharray="5 6" fill="none" />
            <path d={d} stroke="var(--tone)" strokeWidth="3.4" fill="none" />
            <circle cx={x} cy={y} r="9" fill="var(--sky)" />
            <circle cx={x} cy={y} r="5" stroke="var(--paper)" strokeWidth="2" fill="var(--tone)" />
            <g
              transform={'translate(' + Math.min(450, Math.max(55, x - 60)) + ' ' + Math.max(0, y - 41) + ')'}
            >
              <rect width="115" height="28" rx="7" fill="var(--ink)" />
              <text className="value" x="57" y="19" textAnchor="middle">
                {money(current[index].sales)}
              </text>
            </g>
            {current.map((v, i) => (
              <g
                key={i}
                onPointerEnter={() => set(i)}
                onFocus={() => set(i)}
                tabIndex={0}
                aria-label={v.day + ' ' + money(v.sales)}
              >
                <text textAnchor="middle" x={68 + i * 82} y="183">
                  {new Date(v.day + 'T12:00').toLocaleDateString(lang === 'te' ? 'te-IN' : 'en-IN', {
                    weekday: 'short',
                  })}
                </text>
                <rect x={35 + i * 82} width="68" height="190" fill="transparent" />
              </g>
            ))}
          </svg>
        </>
      )}
    </section>
  );
}
export function Gauges() {
  const { s, t } = useApp();
  const fuels = new Map<string, { stock: number; capacity: number | null }>();
  for (const p of s.products) {
    const a = fuels.get(p.name) || { stock: 0, capacity: 0 };
    a.stock += p.stock || 0;
    a.capacity = p.capacity && a.capacity != null ? a.capacity + p.capacity : null;
    fuels.set(p.name, a);
  }
  return (
    <div className="gauges">
      {Array.from(fuels.entries()).map(([n, f]) => {
        const percent = f.capacity ? Math.round((100 * f.stock) / f.capacity) : null,
          low = percent != null && percent < 30;
        return (
          <div key={n} className={'gauge ' + (low ? 'low' : '')}>
            <svg viewBox="-90 -88 180 137" aria-hidden>
              {Array.from({ length: 45 }, (_, i) => (
                <path
                  key={i}
                  transform={'rotate(' + (140 + (260 * i) / 44) + ')'}
                  stroke={percent != null && (i + 0.5) / 45 < percent / 100 ? 'currentColor' : 'var(--track)'}
                  d={'M' + (i % 4 === 0 ? 67 : 72) + ' 0H84'}
                  strokeWidth="4.8"
                />
              ))}
              <circle
                r="60"
                stroke="var(--track)"
                fill="none"
                strokeDasharray="272 180"
                transform="rotate(140)"
              />
              <text x="0" y="10" textAnchor="middle">
                {percent == null ? '—' : percent + '%'}
              </text>
            </svg>
            <span>{label(t, n)}</span>
            <strong>{litres(f.stock)}</strong>
            <small>
              {low
                ? t('Reorder soon', 'త్వరగా ఆర్డర్ చేయండి')
                : f.capacity
                  ? t('of ', 'మొత్తం ') + litres(f.capacity)
                  : t('In stock', 'నిల్వ')}
            </small>
          </div>
        );
      })}
      {!fuels.size && <Empty />}
    </div>
  );
}
export function Overview() {
  const { s, lang, t, go, admin, staff, refresh } = useApp();
  if (!staff && s.role === 'CUSTOMER') return <Account />;
  const shift = s.shifts.find((v) => v.mine && v.status === 'OPEN');
  const pending = s.requests.filter((q) => ['PENDING', 'APPROVED', 'DISPENSING'].includes(q.status));
  const today = dateKey(Date.now(), s.timeZone),
    daily = s.daily || [],
    totals = daily.at(-1);
  const bills = s.bills.filter((b) => !b.reversed && dateKey(b.at, s.timeZone) === today);
  const sales = totals?.sales ?? bills.reduce((n, b) => n + b.amount, 0);
  const volume = totals?.volume ?? bills.reduce((n, b) => n + b.volume, 0);
  const title = (
    <div className="title station">
      <div>
        <button className="text eyebrow" onClick={() => (staff ? go('shifts') : go('settings'))}>
          <i />
          {staff
            ? shift
              ? shift.nozzle + '  /  ' + t('Shift open', 'షిఫ్ట్ నడుస్తోంది')
              : t('Station overview', 'స్టేషన్ వివరాలు')
            : s.name}
        </button>
        <h1>{s.station}</h1>
      </div>
      <div className="inline mainActions">
        <button onClick={refresh}>
          <CalendarDays />
          {formatDate(new Date().toISOString(), lang, s.timeZone, false)}
        </button>
        {staff ? (
          <>
            <button onClick={() => go('scan')}>
              <ScanLine />
              {t('Scan QR', 'QR స్కాన్')}
            </button>
            <button className="primary" onClick={() => go('sale')}>
              <Plus />
              {t('New sale', 'కొత్త బిల్లు')}
            </button>
          </>
        ) : (
          <button className="primary" onClick={() => go('qr')}>
            <QrCode />
            {t('My QR', 'నా QR')}
          </button>
        )}
      </div>
    </div>
  );
  if (!admin)
    return (
      <>
        {title}
        <div className="columns">
          <div className="stack">
            <section className="panel hero">
              <h3>{staff ? t('My sales today', 'నా అమ్మకాలు') : t('My fuel today', 'నా ఇంధనం')}</h3>
              <strong>{money(sales)}</strong>
              <div>
                {bills.length} {t('bills', 'బిల్లులు')} &nbsp; • &nbsp; {litres(volume)}
              </div>
            </section>
            {staff ? (
              <section className="panel stack">
                <h2>{t('My shift', 'నా షిఫ్ట్')}</h2>
                {shift && (
                  <Pairs
                    rows={[
                      [t('Nozzle', 'నాజిల్'), shift.nozzle],
                      [t('Opening meter', 'ప్రారంభ రీడింగ్'), litres(shift.opening)],
                    ]}
                  />
                )}
                <button onClick={() => go('shifts')}>
                  <Clock3 />
                  {shift ? t('Shift handover', 'షిఫ్ట్ అప్పగింత') : t('Open shift', 'షిఫ్ట్ ప్రారంభం')}
                </button>
                <button onClick={() => go('scan', undefined, 'repay')}>
                  <Wallet />
                  {t('Collect payment', 'చెల్లింపు స్వీకరణ')}
                </button>
              </section>
            ) : (
              <button onClick={() => go('qr')}>
                <QrCode />
                {t('Show driver QR', 'డ్రైవర్ QR చూపండి')}
              </button>
            )}
          </div>
          <Requests compact />
        </div>
        <section className="panel recent">
          <div className="between">
            <h2>{t('Recent bills', 'ఇటీవలి బిల్లులు')}</h2>
            <Link onClick={() => go('sales')}>{t('View all', 'అన్నీ')}</Link>
          </div>
          <Bills items={s.bills.slice(0, 4)} />
        </section>
      </>
    );
  const due = s.customers.reduce((sum, c) => sum + c.principal + c.interest, 0);
  return (
    <>
      {title}
      <div className="overview">
        <div className="metrics">
          <section className="panel hero">
            <h3>
              <i>
                <IndianRupee />
              </i>
              {t('Sales today', 'నేటి అమ్మకాలు')}
            </h3>
            <strong>{money(sales)}</strong>
            <div>
              {totals?.bills ?? bills.length} {t('bills', 'బిల్లులు')} &nbsp; • &nbsp; {litres(volume)}{' '}
              {t('sold', 'అమ్మకం')}
            </div>
          </section>
          <button className="panel metric" onClick={() => go('payments')}>
            <h3>
              <i>
                <ArrowDownLeft />
              </i>
              {t('Collections', 'వసూళ్లు')}
              <ArrowUpRight />
            </h3>
            <strong>{money(totals?.collections || 0)}</strong>
            <div>
              {totals?.repayments || 0} {t('repayments', 'చెల్లింపులు')}
              <Spark values={daily.map((d) => d.collections)} />
            </div>
          </button>
          <button className="panel metric debt" onClick={() => go('accounts')}>
            <h3>
              <i>
                <Wallet />
              </i>
              {t('Outstanding credit', 'మొత్తం బకాయి')}
              <ArrowUpRight />
            </h3>
            <strong>{money(due)}</strong>
            <div>
              {s.customers.length} {t('accounts', 'ఖాతాలు')}
            </div>
          </button>
        </div>
        <div className="operations">
          <section className="panel nozzles">
            <div className="between">
              <h2>{t('Nozzle activity', 'నాజిల్ వివరాలు')}</h2>
              <small>{t('Last sale per nozzle', 'ప్రతి నాజిల్ చివరి అమ్మకం')}</small>
            </div>
            <div className="pumps">
              {s.products.map((p) => {
                const b = s.bills.find((v) => v.productId === p.id && !v.reversed);
                return (
                  <button
                    key={p.id}
                    onClick={() => (b ? go('receipt', b.id) : go('stock'))}
                    className="nozzle"
                  >
                    <div className="between">
                      <span>{label(t, p.name)}</span>
                      {b?.staff.split(' ')[0]}
                    </div>
                    <div className="dots">
                      <Pump p={p} />
                    </div>
                    <div className="between">
                      <strong>{money(b?.amount)}</strong>
                      <small>{litres(b?.volume)}</small>
                    </div>
                  </button>
                );
              })}
            </div>
            {!s.products.length && (
              <button onClick={() => go('stock')}>
                <Fuel />
                {t('Configure fuel stock', 'నిల్వను అమర్చండి')}
              </button>
            )}
          </section>
          <section className="panel tanks">
            <div className="between">
              <h2>{t('Fuel stock', 'ఇంధన నిల్వ')}</h2>
              <button className="text" aria-label={t('Stock', 'నిల్వ')} onClick={() => go('stock')}>
                <ArrowUpRight />
              </button>
              <Link onClick={() => go('stock')}>
                {s.products.length} {t('nozzles', 'నాజిళ్లు')}
              </Link>
            </div>
            <Gauges />
          </section>
        </div>
        <div className="mobile inline quick">
          <button onClick={() => go('accounts', undefined, 'collect')}>
            <Wallet />
            {t('Collect', 'వసూలు')}
          </button>
          <button className="primary" onClick={() => go('sale')}>
            <Plus />
            {t('New sale', 'కొత్త బిల్లు')}
          </button>
        </div>
        <div className="analytics">
          <Trend />
          <section className="panel recent">
            <div className="between">
              <h2>{t('Recent bills', 'ఇటీవలి బిల్లులు')}</h2>
              <Link onClick={() => go('sales')}>{t('View all', 'అన్నీ')}</Link>
            </div>
            <Bills short items={s.bills.slice(0, 3)} />
          </section>
        </div>
      </div>
    </>
  );
}
