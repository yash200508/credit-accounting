import { useState, type FormEvent } from 'react';
import {
  BadgeCheck,
  ChevronRight,
  Download,
  Wallet,
  Plus,
  Truck,
  QrCode,
  ArrowDownLeft,
  Fuel,
  ShieldCheck,
  Users,
} from 'lucide-react';
import { type Customer, type Payload, decimal, scaled, litres, money, stationPhone } from './data';
import {
  useApp,
  PageTitle,
  Link,
  Empty,
  More,
  Pump,
  Pairs,
  label,
  download,
  formatDate,
  dateKey,
  ref,
  initials,
  Help,
} from './kit';
import { Requests } from './sale';

export function Accounts() {
  const { s, t, go, route } = useApp(),
    [term, search] = useState('');
  const list = s.customers.filter((c) =>
    (c.name + ' ' + c.phone).toLowerCase().includes(term.trim().toLowerCase()),
  );
  const collect = route.extra === 'collect';
  return (
    <>
      <PageTitle title={collect ? t('Collect payment', 'చెల్లింపు నమోదు') : t('Credit accounts', 'అరువు ఖాతాలు')}>
        <button onClick={() => go('payments')}>{t('Collections', 'వసూళ్లు')}</button>
        <button className="primary" onClick={() => go('form', 'customer')}>
          <Plus />
          {t('Add customer', 'ఖాతాదారుని జోడించు')}
        </button>
      </PageTitle>
      <div className="panel stack">
        <input
          type="search"
          placeholder={t('Search by name or phone', 'పేరు లేదా నంబర్ వెతకండి')}
          value={term}
          onChange={(e) => search(e.target.value)}
        />
        {list.map((c) => (
          <button className="record" key={c.id} onClick={() => go(collect ? 'repay' : 'account', c.id)}>
            <span className="avatar">{initials(c.name)}</span>
            <div>
              <b>{c.name}</b>
              <small>{c.phone}</small>
            </div>
            <div>
              {money(c.principal + c.interest)}
              <small>
                {t('Available', 'అందుబాటులో')} {money(c.available)}
              </small>
            </div>
            <ChevronRight />
          </button>
        ))}
        {!list.length && <Empty />}
      </div>
    </>
  );
}
export function Payments() {
  const { s, t, go, lang } = useApp();
  const payments = s.entries.filter((e) => e.kind === 'REPAYMENT');
  return (
    <>
      <PageTitle title={t('Collections', 'వసూళ్లు')}>
        <button className="primary" onClick={() => go('accounts', undefined, 'collect')}>
          {t('Record payment', 'చెల్లింపు నమోదు')}
        </button>
      </PageTitle>
      <div className="panel stack">
        {payments.map((e) => (
          <button className="record" key={e.id} onClick={() => go('receipt', e.id)}>
            <div>
              {e.label}
              <small>{formatDate(e.at, lang, s.timeZone)}</small>
            </div>
            <div>
              {money(e.amount)}
              <small>{e.reversed ? t('Reversed', 'రద్దు') : label(t, e.method)}</small>
            </div>
            <ChevronRight />
          </button>
        ))}
        {!payments.length && <Empty />}
        <More kind="entries" />
      </div>
    </>
  );
}
export function Account() {
  const { s, t, go, route, owner, admin, lang, busy, run } = useApp();
  const c = admin ? s.customers.find((v) => v.id === route.id) : s.customers[0];
  const [filter, tab] = useState(0);
  if (!c) return <Empty />;
  const due = c.principal + c.interest;
  const bills = s.bills.filter((b) => b.customerId === c.id),
    drivers = s.drivers.filter((v) => v.customerId === c.id);
  const latest = bills[0],
    p = s.products.find((p) => p.id === latest?.productId);
  const rows = [...bills, ...s.entries.filter((v) => v.kind === 'REPAYMENT' && v.customerId === c.id)]
    .sort((a, b) => Date.parse(b.at) - Date.parse(a.at))
    .filter((v) => !filter || ('kind' in v ? filter === 2 : filter === 1));
  const statement = () =>
    download('account-' + c.id, [
      ['Station', 'Account', 'Account ID', 'Outstanding INR', 'Available INR'],
      [s.station, c.name, c.id, decimal(due), decimal(c.available)],
      [],
      ['ID', 'Date', 'Vehicle', 'Method', 'Charge INR', 'Payment INR', 'Reversed'],
      ...rows.map((v) => [
        v.id,
        v.at,
        'vehicle' in v ? v.vehicle : '',
        v.method,
        'kind' in v ? '' : decimal(v.amount),
        'kind' in v ? decimal(v.amount) : '',
        v.reversed,
      ]),
    ]);
  const pending = s.requests.filter((q) => q.status === 'PENDING');
  return (
    <>
      <PageTitle title={c.name}>
        <button onClick={statement}>
          <Download />
          {t('Statement', 'స్టేట్‌మెంట్')}
        </button>
        {admin ? (
          <button className="primary" onClick={() => go('repay', c.id)}>
            <Plus />
            {t('Record payment', 'చెల్లింపు నమోదు')}
          </button>
        ) : (
          <button className="primary" onClick={() => go('qr')}>
            <QrCode />
            {t('My QR', 'నా QR')}
          </button>
        )}
      </PageTitle>
      {!admin &&
        pending.map((q) => (
          <button key={q.id} className="record alertRecord" onClick={() => go('request', q.id)}>
            <div>
              {t('Review fuel request', 'ఇంధన అభ్యర్థన చూడండి')}
              <small>
                {q.vehicle} · {q.driver || c.name}
              </small>
            </div>
            {money(q.amount)}
            <ChevronRight />
          </button>
        ))}
      <div className="stack">
        <div className="accountTop">
          <section className="panel hero">
            <h3>
              <i>
                <Wallet />
              </i>
              {t('Total due', 'మొత్తం బకాయి')}
            </h3>
            <strong>{money(due)}</strong>
            <div>
              {money(c.principal)} {t('principal', 'అసలు')} · {money(c.interest)} {t('interest', 'వడ్డీ')}
            </div>
          </section>
          <section className="panel balance">
            <div className="between">
              <h3>
                <i className="tile">
                  <Wallet />
                </i>
                {t('Available credit', 'మిగిలిన పరిమితి')}
              </h3>
              <span>{t('Credit limit', 'అరువు పరిమితి')}</span>
            </div>
            <div className="between">
              <strong>{money(c.available)}</strong>
              <h2>{money(c.limit)}</h2>
            </div>
            <progress max={Math.max(1, c.limit)} value={Math.max(0, c.limit - c.available)} />
            <small>
              {t('Used or reserved', 'వాడిన లేదా రిజర్వు చేసిన మొత్తం')} · {money(c.limit - c.available)}
            </small>
          </section>
        </div>
        <div className="accountGrid">
          <section className="panel stack">
            <div className="between">
              <h2>{t('Account history', 'ఖాతా చరిత్ర')}</h2>
              {owner && (
                <button onClick={() => go('form', 'terms', c.id)}>{t('Credit terms', 'ఖాతా నియమాలు')}</button>
              )}
            </div>
            <div className="segments">
              {[t('All activity', 'అన్నీ'), t('Fuel bills', 'బిల్లులు'), t('Repayments', 'చెల్లింపులు')].map(
                (n, i) => (
                  <button key={n} aria-pressed={i === filter} onClick={() => tab(i)}>
                    {n}
                  </button>
                ),
              )}
            </div>
            {!rows.length && <Empty />}
            {rows.map((v) => {
              const e = 'kind' in v;
              return (
                <button className="record" key={v.id} onClick={() => go('receipt', v.id)}>
                  <i className={'tile ' + (e ? 'CASH' : '')}>{e ? <ArrowDownLeft /> : <Fuel />}</i>
                  <div>
                    {e
                      ? t('Payment received', 'చెల్లింపు')
                      : label(t, s.products.find((p) => p.id === v.productId)?.name) +
                        ' · ' +
                        litres(v.volume)}
                    <small>
                      {formatDate(v.at, lang, s.timeZone)} · {e ? label(t, v.method) : v.vehicle}
                    </small>
                  </div>
                  <b className={e ? 'green' : ''}>
                    {v.reversed ? t('Reversed', 'రద్దు') : (e ? '− ' : '') + money(v.amount)}
                  </b>
                  <ChevronRight />
                </button>
              );
            })}
            <More kind="bills" />
            <More kind="entries" />
            <small>
              {t(
                'Statement exports the displayed fuel bills and payments. Interest is included in the total due.',
                'చూపిన బిల్లులు, చెల్లింపులు మాత్రమే ఎగుమతి అవుతాయి. మొత్తం బకాయిలో వడ్డీ ఉంటుంది.',
              )}
            </small>
          </section>
          <div className="stack">
            {latest && p && (
              <section className="panel stack">
                <div className="between">
                  <h2>{t('Latest bill', 'చివరి బిల్లు')}</h2>
                  <Link onClick={() => go('receipt', latest.id)}>{t('View receipt', 'రసీదు')}</Link>
                </div>
                <div className="inset between">
                  <Pump p={p} />
                  <div>
                    <b>
                      {label(t, p.name)} · {litres(latest.volume)}
                    </b>
                    <small>{ref(latest.id)}</small>
                  </div>
                  <h3>{money(latest.amount)}</h3>
                </div>
                {latest.approvedAmount && (
                  <Pairs
                    rows={[
                      [t('Approved maximum', 'అనుమతించిన మొత్తం'), money(latest.approvedAmount)],
                      [t('Billed', 'బిల్లు'), money(latest.amount)],
                      [t('Unused limit released', 'మిగిలిన మొత్తం'), money(latest.approvedAmount - latest.amount)],
                    ]}
                  />
                )}
              </section>
            )}
            <section className="panel stack">
              <div className="between">
                <h2>{t('Linked drivers', 'డ్రైవర్లు')}</h2>
                <button onClick={() => go('form', 'driver', c.id)}>
                  <Plus />
                  {t('Add', 'జోడించు')}
                </button>
              </div>
              {drivers.map((d) => (
                <div key={d.id} className="between">
                  <b>{d.name}</b>
                  <button
                    disabled={busy}
                    onClick={async () => {
                      if (
                        confirm(
                          d.active
                            ? t('Disable driver and revoke their QR?', 'డ్రైవర్, QR రద్దు చేయాలా?')
                            : t('Reactivate driver?', 'డ్రైవర్‌ను ప్రారంభించాలా?'),
                        )
                      )
                        await run('toggle_driver', { id: d.id, active: !d.active });
                    }}
                  >
                    {d.active ? t('Disable', 'నిలిపివేయి') : t('Enable', 'ప్రారంభించు')}
                  </button>
                </div>
              ))}
              <p className="note">
                <ShieldCheck />
                {t('Customer approval required for every fill.', 'ప్రతి కొనుగోలుకు ఖాతాదారు అనుమతి అవసరం.')}
              </p>
            </section>
            {!admin && (
              <>
                <Requests compact />
                <button onClick={() => go('form', 'DISPUTE')}>{t('Report a problem', 'ఫిర్యాదు చేయండి')}</button>
              </>
            )}
          </div>
        </div>
      </div>
    </>
  );
}

export function BookForm() {
  const { s, route, t, busy, go, run, back, toast, owner } = useApp();
  const pay = route.view === 'repay',
    action = pay ? 'repay' : route.id!,
    id = pay ? route.id : route.extra;
  const entry = action === action.toUpperCase();
  const c = s.customers.find((c) => c.id === id),
    shift = s.shifts.find((v) => v.id === id),
    p = s.products.find((v) => v.id === id);
  const [method, choose] = useState('CASH'),
    [role, pick] = useState('CUSTOMER');
  const due = c ?? route.due;
  const [paid, setPaid] = useState({ principal: '', interest: '0', amount: '', label: id ?? '' });
  function paymentError(values: Payload): string {
    if (action === 'SUPPLIER_PAYMENT') {
      const name = String(values.label || '')
        .trim()
        .toLowerCase();
      const balance = s.suppliers?.find((supplier) => supplier.name.toLowerCase() === name)?.due;
      const amount = Number(values.amount);
      if (balance != null && amount > balance)
        return t(
          `Payment of ${money(amount)} exceeds the supplier balance of ${money(balance)}.`,
          `${money(amount)} చెల్లింపు సరఫరాదారు బకాయి ${money(balance)} కంటే ఎక్కువ.`,
        );
    }
    if (!pay || values.principal == null || values.interest == null) return '';
    const principal = Number(values.principal),
      interest = Number(values.interest);
    const total = principal + interest;
    if (total <= 0) return t('Enter a payment greater than ₹0.', '₹0 కంటే ఎక్కువ చెల్లింపు నమోదు చేయండి.');
    if (!due) return '';
    const outstanding = due.principal + due.interest;
    if (total > outstanding)
      return t(
        `Payment of ${money(total)} exceeds the outstanding balance of ${money(outstanding)}. Reduce the payment by ${money(total - outstanding)}.`,
        `${money(total)} చెల్లింపు మొత్తం బకాయి ${money(outstanding)} కంటే ఎక్కువ. చెల్లింపును ${money(total - outstanding)} తగ్గించండి.`,
      );
    if (principal > due.principal)
      return t(
        `Principal payment of ${money(principal)} exceeds the principal due of ${money(due.principal)}.`,
        `${money(principal)} అసలు చెల్లింపు అసలు బకాయి ${money(due.principal)} కంటే ఎక్కువ.`,
      );
    if (interest > due.interest)
      return t(
        `Interest payment of ${money(interest)} exceeds the interest due of ${money(due.interest)}.`,
        `${money(interest)} వడ్డీ చెల్లింపు వడ్డీ బకాయి ${money(due.interest)} కంటే ఎక్కువ.`,
      );
    return '';
  }
  const problem = paymentError({
    principal: scaled(paid.principal),
    interest: scaled(paid.interest),
    amount: scaled(paid.amount),
    label: paid.label,
  });
  const titles: Record<string, string> = {
    repay: t('Record payment', 'చెల్లింపు నమోదు'),
    customer: t('New customer', 'కొత్త ఖాతాదారు'),
    driver: t('Add driver', 'డ్రైవర్‌ను జోడించు'),
    product: t('Add nozzle', 'నాజిల్ జోడించు'),
    terms: t('Credit terms', 'అరువు నియమాలు'),
    policy: t('Manager ceiling', 'మేనేజర్ పరిమితి'),
    link: t('Link verified phone', 'ఫోన్ జత చేయండి'),
    price: t('Change price', 'ధర మార్చండి'),
    open_shift: t('Open shift', 'షిఫ్ట్ ప్రారంభించు'),
    close_shift: t('Shift handover', 'షిఫ్ట్ అప్పగింత'),
  };
  const title = titles[action] || label(t, action);
  const input = (key: string, n: string, digits?: number, v?: number, optional = false) => (
    <label key={key}>
      {n}
      {optional && t(' (optional)', ' (ఐచ్ఛికం)')}
      <input
        name={key}
        required={!optional}
        maxLength={digits == null ? 100 : 14}
        inputMode={digits == null ? (key === 'phone' ? 'tel' : 'text') : 'decimal'}
        data-scale={digits}
        defaultValue={v == null ? '' : decimal(v, digits)}
        {...((pay && (key === 'principal' || key === 'interest')) ||
        (action === 'SUPPLIER_PAYMENT' && key === 'amount')
          ? {
              'aria-describedby': problem ? 'payment-error' : undefined,
              onChange: (event) => setPaid({ ...paid, [key]: event.target.value }),
            }
          : {})}
      />
    </label>
  );
  const name = input('name', t('Full name', 'పూర్తి పేరు')),
    phone = input('phone', t('Phone number', 'ఫోన్ నంబర్'));
  const limit = input(
    'limit',
    t('Credit limit (₹)', 'పరిమితి (₹)'),
    2,
    action === 'policy' ? (s.managerLimit ?? 0) : c?.limit,
  );
  const payment = (
    <>
      <label>
        {t('Payment method', 'చెల్లింపు పద్ధతి')}
        <select name="method" value={method} onChange={(e) => choose(e.target.value)}>
          {['CASH', 'UPI', 'CARD', 'BANK'].map((n) => (
            <option value={n} key={n}>
              {label(t, n)}
            </option>
          ))}
        </select>
      </label>
      {method !== 'CASH' && pay && input('reference', t('Payment reference', 'చెల్లింపు రిఫరెన్స్'))}
    </>
  );
  async function send(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (busy) return;
    const payload: Payload = {};
    for (const field of Array.from(e.currentTarget.elements)) {
      if (!(field instanceof HTMLInputElement || field instanceof HTMLSelectElement) || !field.name) continue;
      const value = field.value.trim();
      if (!value && field.required) {
        field.focus();
        return;
      }
      if (!value) continue;
      const n = field.dataset.scale;
      const data =
        field.name === 'phone' ? stationPhone(value) : n == null ? value : scaled(value, Number(n));
      if (data == null) {
        field.focus();
        toast(
          field.name === 'phone'
            ? t('Enter 10 digits or include the country code with +.', '10 అంకెలు లేదా +తో దేశం కోడ్ నమోదు చేయండి.')
            : t('Enter a valid amount or quantity.', 'సరైన మొత్తం లేదా పరిమాణం నమోదు చేయండి.'),
          true,
        );
        return;
      }
      payload[field.name] = data;
    }
    if (entry) payload.kind = action;
    const warning = paymentError(payload);
    if (warning) {
      toast(warning, true);
      return;
    }
    if (['driver', 'terms', 'repay'].includes(action)) payload.customerId = id;
    if (action === 'price') payload.productId = id;
    if (action === 'close_shift') payload.id = id;
    if (pay || (entry && action !== 'DISPUTE') || action === 'close_shift' || action === 'link') {
      const amount = pay
        ? Number(payload.principal) + Number(payload.interest)
        : Number(payload.amount ?? payload.cash);
      const details =
        action === 'link'
          ? [s.station, label(t, role), payload.name, payload.phone]
          : action === 'PURCHASE'
            ? [payload.label, litres(Number(payload.volume)), money(amount)]
            : action === 'close_shift'
              ? [shift?.nozzle, litres(Number(payload.closing)), money(amount)]
              : [c?.name || route.extra || payload.label || '', money(amount), label(t, method)];
      if (!confirm([title, ...details].filter(Boolean).join(' · ') + '?')) return;
    }
    const result = await run(entry ? 'entry' : action, payload);
    if (result) {
      if (pay) go('receipt', String(result.id));
      else if (action === 'customer') go('account', String(result.id));
      else back();
    }
  }
  return (
    <div className="narrow">
      <PageTitle title={title} />
      <form className="panel stack" onSubmit={send}>
        {c && (
          <div className="inset">
            <h2>{c.name}</h2>
            <small>{c.phone}</small>
          </div>
        )}
        {pay && (
          <>
            {!c && <h2>{route.extra}</h2>}
            {due && (
              <Pairs
                rows={[
                  [t('Principal due', 'అసలు బకాయి'), money(due.principal)],
                  [t('Interest due', 'వడ్డీ బకాయి'), money(due.interest)],
                  [t('Outstanding balance', 'మొత్తం బకాయి'), money(due.principal + due.interest)],
                ]}
              />
            )}
            {input('principal', t('Principal paid (₹)', 'అసలు చెల్లింపు (₹)'), 2)}
            {input('interest', t('Interest paid (₹)', 'వడ్డీ చెల్లింపు (₹)'), 2, 0)}
            {payment}
            <Help>{t('Record only payments you have received.', 'అందుకున్న చెల్లింపులు మాత్రమే నమోదు చేయండి.')}</Help>
          </>
        )}
        {['customer', 'driver'].includes(action) && (
          <>
            {name}
            {phone}
          </>
        )}
        {['terms', 'customer', 'policy'].includes(action) && limit}
        {action === 'driver' && (
          <>
            {input('transactionLimit', t('Per fill limit (₹)', 'ఒక్కసారి పరిమితి (₹)'), 2, undefined, true)}
            {input('dailyLimit', t('Daily limit (₹)', 'రోజువారీ పరిమితి (₹)'), 2, undefined, true)}
          </>
        )}
        {action === 'terms' && (
          <>
            {input('rateBps', t('Annual interest (%)', 'వార్షిక వడ్డీ (%)'), 2, c?.rateBps)}
            {input('dueDays', t('Due after (days)', 'గడువు రోజులు'), 0, c?.dueDays)}
            {input('graceDays', t('Grace days', 'మినహాయింపు రోజులు'), 0, c?.graceDays)}
            <Help>
              {t('Interest and grace changes apply from tomorrow.', 'వడ్డీ, మినహాయింపు మార్పులు రేపటి నుంచి అమలవుతాయి.')}
            </Help>
          </>
        )}
        {action === 'link' && (
          <>
            <label>
              {t('Role', 'పాత్ర')}
              <select name="role" value={role} onChange={(e) => pick(e.target.value)}>
                {['CUSTOMER', 'DRIVER', ...(owner ? ['MANAGER', 'ATTENDANT'] : [])].map((r) => (
                  <option value={r} key={r}>
                    {label(t, r)}
                  </option>
                ))}
              </select>
            </label>
            {['MANAGER', 'ATTENDANT'].includes(role) && name}
            {phone}
            <Help>
              {t('Use the number verified by the person signing in.', 'లాగిన్ సమయంలో ధృవీకరించిన నంబరు వాడండి.')}
            </Help>
          </>
        )}
        {action === 'product' && (
          <>
            {input('name', t('Fuel name', 'ఇంధనం పేరు'))}
            {input('nozzle', t('Nozzle code', 'నాజిల్ కోడ్'))}
            {input('stock', t('Opening stock (L)', 'ప్రారంభ నిల్వ (లీ)'), 3)}
            {input(
              'capacity',
              t('Stock capacity at this nozzle (L)', 'ఈ నాజిల్ సామర్థ్యం (లీ)'),
              3,
              undefined,
              true,
            )}
          </>
        )}
        {action === 'price' && (
          <h3>
            {p?.nozzle} · {label(t, p?.name)}
          </h3>
        )}
        {['product', 'price'].includes(action) &&
          input('rate', t('Price per litre (₹)', 'లీటర్ ధర (₹)'), 2, p?.rate)}
        {action === 'open_shift' && (
          <>
            <label>
              {t('Nozzle', 'నాజిల్')}
              <select required name="nozzle">
                {s.products
                  .filter((p) => !s.shifts.some((v) => v.status === 'OPEN' && v.nozzle === p.nozzle))
                  .map((p) => (
                    <option key={p.id} value={p.nozzle}>
                      {p.nozzle} · {label(t, p.name)}
                    </option>
                  ))}
              </select>
            </label>
            {input('opening', t('Opening meter (L)', 'ప్రారంభ రీడింగ్ (లీ)'), 3)}
            {input('float', t('Opening cash (₹)', 'ప్రారంభ నగదు (₹)'), 2, 0)}
          </>
        )}
        {action === 'close_shift' && shift && (
          <>
            <h3>
              {shift.staff} · {shift.nozzle}
            </h3>
            <Pairs
              rows={[
                [t('Opening meter', 'ప్రారంభ రీడింగ్'), litres(shift.opening)],
                [t('Opening cash', 'ప్రారంభ నగదు'), money(shift.float)],
              ]}
            />
            {input('closing', t('Closing meter (L)', 'ముగింపు రీడింగ్ (లీ)'), 3)}
            {input('cash', t('Counted cash (₹)', 'లెక్కించిన నగదు (₹)'), 2)}
            <Help>
              {t(
                'Submitting cancels unstarted approvals for this shift. The owner reviews any differences.',
                'ఈ షిఫ్ట్‌లో ప్రారంభం కాని అనుమతులు రద్దవుతాయి. తేడాలు యజమాని తనిఖీ చేస్తారు.',
              )}
            </Help>
          </>
        )}
        {entry && (
          <>
            {action === 'PURCHASE' && (
              <>
                <label>
                  {t('Nozzle', 'నాజిల్')}
                  <select required name="productId" defaultValue={id}>
                    {s.products.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.nozzle} · {label(t, p.name)}
                      </option>
                    ))}
                  </select>
                </label>
                {input('volume', t('Quantity (L)', 'పరిమాణం (లీ)'), 3)}
              </>
            )}
            <label>
              {['PURCHASE', 'SUPPLIER_PAYMENT'].includes(action)
                ? t('Supplier', 'సరఫరాదారు')
                : t('Description', 'వివరణ')}
              <input
                name="label"
                maxLength={200}
                required
                defaultValue={action === 'SUPPLIER_PAYMENT' ? id : ''}
                onChange={
                  action === 'SUPPLIER_PAYMENT'
                    ? (e) => setPaid({ ...paid, label: e.target.value })
                    : undefined
                }
              />
            </label>
            {action !== 'DISPUTE' && input('amount', t('Amount (₹)', 'మొత్తం (₹)'), 2)}
            {['EXPENSE', 'SUPPLIER_PAYMENT'].includes(action) && payment}
          </>
        )}
        {problem && (
          <p id="payment-error" role="alert" className="danger">
            {problem}
          </p>
        )}
        <button className="primary" disabled={busy || !!problem}>
          {busy ? t('Saving…', 'నమోదవుతోంది…') : t('Save', 'సేవ్ చేయండి')}
        </button>
      </form>
    </div>
  );
}
