import { useState, type FormEvent } from 'react';
import {
  BadgeCheck,
  BookOpen,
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
  formatDate,
  dateKey,
  ref,
  initials,
  Help,
} from './kit';
import { Requests } from './sale';
import { StatementPanel } from './statement';

export function Accounts() {
  const { s, t, go, route, admin } = useApp(),
    [term, search] = useState('');
  const list = s.customers.filter((c) =>
    [c.name, c.phone, c.address].filter(Boolean).join(' ').toLowerCase().includes(term.trim().toLowerCase()),
  );
  const collect = route.extra === 'collect';
  return (
    <>
      <PageTitle title={collect ? t('Collect payment', 'చెల్లింపు నమోదు') : t('Credit accounts', 'అరువు ఖాతాలు')}>
        {admin && !collect && (
          <button onClick={() => go('creditBooks')}>
            <BookOpen />
            {t('Import old customer accounts', 'పాత కస్టమర్ ఖాతాలు దిగుమతి చేయండి')}
          </button>
        )}
        <button onClick={() => go('payments')}>{t('Collections', 'వసూళ్లు')}</button>
        <button className="primary" onClick={() => go('form', 'customer')}>
          <Plus />
          {t('Add customer', 'ఖాతాదారుని జోడించు')}
        </button>
      </PageTitle>
      <div className="panel stack">
        <input
          type="search"
          placeholder={t('Search by name, phone or address', 'పేరు, ఫోన్ లేదా చిరునామాతో వెతకండి')}
          value={term}
          onChange={(e) => search(e.target.value)}
        />
        {list.map((c) => (
          <button className="record" key={c.id} onClick={() => go(collect ? 'repay' : 'account', c.id)}>
            <span className="avatar">{initials(c.name)}</span>
            <div>
              <b>{c.name}</b>
              <small>{[c.phone, c.address].filter(Boolean).join(' · ')}</small>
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
  const [statement, showStatement] = useState(false);
  if (!c) return <Empty />;
  const due = c.principal + c.interest;
  const bills = s.bills.filter((b) => b.customerId === c.id),
    drivers = s.drivers.filter((v) => v.customerId === c.id);
  const adjustments = s.adjustments?.filter((v) => v.customerId === c.id) || [];
  const latest = bills[0],
    p = s.products.find((p) => p.id === latest?.productId);
  const rows = [...bills, ...s.entries.filter((v) => v.kind === 'REPAYMENT' && v.customerId === c.id)]
    .sort((a, b) => Date.parse(b.at) - Date.parse(a.at))
    .filter((v) => !filter || ('kind' in v ? filter === 2 : filter === 1));
  const pending = s.requests.filter((q) => q.status === 'PENDING');
  return (
    <>
      <PageTitle title={c.name}>
        <button aria-expanded={statement} onClick={() => showStatement(!statement)}>
          <Download />
          {t('Statement', 'స్టేట్‌మెంట్')}
        </button>
        {admin ? (
          <button className="primary" onClick={() => go('repay', c.id)}>
            <Plus />
            {t('Record payment', 'చెల్లింపు నమోదు')}
          </button>
        ) : (
          <>
            <button onClick={() => go('qr')}>
              <QrCode />
              {t('My QR', 'నా QR')}
            </button>
            {s.role === 'CUSTOMER' && (
              <button className="primary" onClick={() => go('advance')}>
                <ShieldCheck />
                {t('Approve in advance', 'ముందే అనుమతించండి')}
              </button>
            )}
          </>
        )}
      </PageTitle>
      {admin && c.address && (
        <p style={{ overflowWrap: 'anywhere' }}>
          {t('Address', 'చిరునామా')} · {c.address}
        </p>
      )}
      {statement && <StatementPanel key={[s.stationId, s.userId, c.id].join('/')} customer={c} />}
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
                'Open Statement for a monthly summary or the full ledger, including interest and corrections.',
                'నెలవారీ వివరాలు లేదా వడ్డీ, సవరణలతో పూర్తి ఖాతా కోసం స్టేట్‌మెంట్ తెరవండి.',
              )}
            </small>
          </section>
          <div className="stack">
            <section className="panel stack">
              <h2>{t('Payment terms', 'చెల్లింపు నియమాలు')}</h2>
              <Pairs
                rows={[
                  [t('Due after (days)', 'గడువు రోజులు'), c.dueDays],
                  [t('Overdue days', 'గడువు దాటిన రోజులు'), c.daysLate ?? 0],
                  [
                    t('Pause credit', 'అరువు నిలిపివేత'),
                    c.blockAfterDays == null
                      ? t('Off', 'ఆఫ్')
                      : c.blockAfterDays === 0
                        ? t('First overdue day', 'గడువు దాటిన మొదటి రోజు')
                        : t(
                            `After ${c.blockAfterDays} overdue days`,
                            `గడువు దాటి ${c.blockAfterDays} రోజుల తర్వాత`,
                          ),
                  ],
                  [
                    t('Overdue reminders', 'బకాయి గుర్తుచూపులు'),
                    c.overdueReminders === false ? t('Off', 'ఆఫ్') : t('With consent', 'అనుమతితో'),
                  ],
                  [t('Grace days', 'మినహాయింపు రోజులు'), c.graceDays],
                  [t('Annual interest', 'వార్షిక వడ్డీ'), decimal(c.rateBps) + '%'],
                  [t('Reserved for fuel', 'ఇంధనానికి రిజర్వు'), money(c.limit - c.available - c.principal)],
                ]}
              />
              {c.blockAfterDays != null && (c.daysLate ?? 0) > c.blockAfterDays && (
                <p className="danger" role="status">
                  {t(
                    'Credit paused until the overdue principal is cleared.',
                    'గడువు దాటిన అసలు బకాయి చెల్లించే వరకు అరువు ఆగింది.',
                  )}
                </p>
              )}
              {admin && c.loginLinked === false && (owner || c.phone) && (
                <>
                  <small>
                    {t(
                      'Ask the customer to register and verify this mobile number before linking.',
                      'జత చేసే ముందు కస్టమర్ ఈ నంబర్ నమోదు చేసి ధృవీకరించాలి.',
                    )}
                  </small>
                  <button
                    disabled={busy}
                    onClick={async () => {
                      const phone =
                        c.phone ||
                        stationPhone(
                          prompt(t('Verified customer phone number', 'ధృవీకరించిన ఖాతాదారు ఫోన్ నంబర్')) || '',
                        );
                      if (!phone) return;
                      if (
                        confirm(
                          [t('Link verified customer?', 'ధృవీకరించిన ఖాతాదారుని జత చేయాలా?'), c.name, phone].join('\n'),
                        )
                      ) {
                        await run(c.phone ? 'link' : 'link_paper_phone', {
                          role: 'CUSTOMER',
                          phone,
                          customerId: c.id,
                        });
                      }
                    }}
                  >
                    {t('Link verified customer', 'ధృవీకరించిన ఖాతాదారుని జత చేయండి')}
                  </button>
                </>
              )}
              {owner && (
                <button onClick={() => go('form', 'adjust_principal', c.id)}>
                  {t('Adjust outstanding principal', 'బకాయి అసలు సరిచేయండి')}
                </button>
              )}
            </section>
            {adjustments.length > 0 && (
              <section className="panel stack">
                <h2>{t('Principal adjustments', 'అసలు సవరణలు')}</h2>
                {adjustments.map((item) => (
                  <div className="inset" key={item.id}>
                    <b>
                      {item.delta > 0 ? '+' : ''}
                      {money(item.delta)}
                    </b>
                    <small>{formatDate(item.at, lang, s.timeZone)}</small>
                    <p>{item.reason}</p>
                  </div>
                ))}
              </section>
            )}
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
                <div key={d.id} className="driver-row">
                  <h3>
                    <Truck />
                    {d.name}
                  </h3>
                  <small>
                    {t('Per fill', 'ఒక్కసారి')} ·{' '}
                    {d.transactionLimit == null ? t('No cap', 'పరిమితి లేదు') : money(d.transactionLimit)}
                    {' · '}
                    {t('Daily', 'రోజుకు')} ·{' '}
                    {d.dailyLimit == null ? t('No cap', 'పరిమితి లేదు') : money(d.dailyLimit)}
                  </small>
                  <div className="inline">
                    <button onClick={() => go('form', 'driver_limits', d.id)}>
                      {t('Edit limits', 'పరిమితులు మార్చండి')}
                    </button>
                    <button
                      disabled={busy}
                      onClick={async () => {
                        if (
                          confirm(
                            d.active
                              ? t(
                                  'Disable this driver, revoke their QR and cancel unused approvals?',
                                  'డ్రైవర్‌ను నిలిపి QR, వాడని అనుమతులు రద్దు చేయాలా?',
                                )
                              : t('Reactivate driver?', 'డ్రైవర్‌ను ప్రారంభించాలా?'),
                          )
                        )
                          await run('toggle_driver', {
                            id: d.id,
                            active: !d.active,
                          });
                      }}
                    >
                      {d.active ? t('Disable', 'నిలిపివేయి') : t('Enable', 'ప్రారంభించు')}
                    </button>
                  </div>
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

function CreditLimit({ account }: { account: Customer }) {
  const { t } = useApp();
  const [edit, change] = useState({
    target: false,
    text: decimal(account.limit),
  });
  const used = account.limit - account.available;
  const value = scaled(edit.text);
  const limit = value == null ? null : edit.target ? used + value : value;
  const valid = limit != null && limit >= used && limit <= 100_000_000_000;
  return (
    <>
      <label>
        {t('Credit limit (₹)', 'పరిమితి (₹)')}
        <input
          name="limit"
          required
          data-scale="2"
          inputMode="decimal"
          maxLength={14}
          value={edit.target ? (limit == null ? '' : decimal(limit)) : edit.text}
          onChange={(e) => change({ target: false, text: e.target.value })}
        />
      </label>
      <label>
        {t('Available credit (₹)', 'అందుబాటులో ఉండాల్సిన మొత్తం (₹)')}
        <input
          name={edit.target ? 'targetAvailable' : undefined}
          required
          inputMode="decimal"
          data-scale="2"
          maxLength={14}
          value={edit.target ? edit.text : limit == null || limit < used ? '' : decimal(limit - used)}
          onChange={(e) => change({ target: true, text: e.target.value })}
        />
      </label>
      {!valid && (
        <p className="danger" role="alert">
          {t(
            'Set the limit between ' + money(used) + ' and ' + money(100_000_000_000) + '.',
            'పరిమితి ' + money(used) + ' నుంచి ' + money(100_000_000_000) + ' వరకు ఉండాలి.',
          )}
        </p>
      )}
      <Help>
        {t(
          'Edit either amount. The limit includes ' +
            money(used) +
            ' in principal and reserved fuel. Use Record payment to reduce actual debt.',
          'ఏ మొత్తాన్నైనా మార్చవచ్చు. పరిమితిలో అసలు, రిజర్వు మొత్తం ' + money(used) + ' ఉన్నాయి. బకాయి తగ్గించడానికి చెల్లింపు నమోదు చేయండి.',
        )}
      </Help>
    </>
  );
}

function Adjustment({ account }: { account: Customer }) {
  const { t, run, back, busy } = useApp();
  const [amount, setAmount] = useState(decimal(account.principal));
  const [reason, setReason] = useState('');
  const principal = scaled(amount);
  const max = account.principal + account.available;
  const delta = principal == null ? 0 : principal - account.principal;
  const valid = principal !== null && principal <= max && delta !== 0 && reason.trim().length >= 5;
  async function save(e: FormEvent) {
    e.preventDefault();
    if (!valid || busy || principal == null) return;
    if (
      !confirm(
        [
          account.name,
          t('New principal', 'కొత్త అసలు') + ' ' + money(principal),
          t('Change', 'మార్పు') + ' ' + (delta > 0 ? '+' : '') + money(delta),
          reason.trim(),
          t('Adjust without recording any payment?', 'చెల్లింపు నమోదు చేయకుండా సవరించాలా?'),
        ].join('\n'),
      )
    )
      return;
    if (
      await run('adjust_principal', {
        customerId: account.id,
        expectedPrincipal: account.principal,
        principal,
        reason: reason.trim(),
      })
    )
      back();
  }
  return (
    <div className="narrow">
      <PageTitle title={t('Adjust outstanding principal', 'బకాయి అసలు సరిచేయండి')} />
      <form className="panel stack" onSubmit={save}>
        <h2>{account.name}</h2>
        <Help>
          {t(
            'Use only for a balance correction. Adjustments are recorded in history and do not count as collections. Record any payment separately.',
            'బకాయి సవరణ కోసం మాత్రమే. సవరణ చరిత్రలో కనిపిస్తుంది. ఇది వసూలుగా లెక్కించబడదు. చెల్లింపును వేరుగా నమోదు చేయండి.',
          )}
        </Help>
        <Pairs
          rows={[
            [t('Current principal', 'ప్రస్తుత అసలు'), money(account.principal)],
            [t('Interest due', 'వడ్డీ బకాయి'), money(account.interest)],
          ]}
        />
        <label>
          {t('New principal (₹)', 'కొత్త అసలు (₹)')}
          <input
            required
            maxLength={14}
            inputMode="decimal"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
        </label>
        {(principal === null || principal > max) && (
          <p role="alert" className="danger">
            {t(
              'Enter an amount between ₹0 and ' + money(max) + '.',
              '₹0 నుంచి ' + money(max) + ' వరకు నమోదు చేయండి.',
            )}
          </p>
        )}
        {principal !== null && principal <= max && (
          <Pairs
            rows={[
              [t('Change', 'మార్పు'), (delta > 0 ? '+' : '') + money(delta)],
              [t('New total due', 'కొత్త మొత్తం బకాయి'), money(principal + account.interest)],
              [t('New available credit', 'కొత్త అందుబాటు పరిమితి'), money(max - principal)],
            ]}
          />
        )}
        <label>
          {t('Reason (5–160 characters)', 'కారణం (5–160 అక్షరాలు)')}
          <input
            required
            minLength={5}
            maxLength={160}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
        </label>
        <button className="primary" disabled={!valid || busy}>
          {t('Review adjustment', 'సవరణ తనిఖీ చేయండి')}
        </button>
      </form>
    </div>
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
  const driver = s.drivers.find((d) => d.id === id);
  const [paid, setPaid] = useState({
    principal: '',
    interest: '0',
    amount: '',
    label: id ?? '',
  });
  if (action === 'adjust_principal') return c && owner ? <Adjustment account={c} /> : <Empty />;
  if (action === 'terms' && (!c || !owner)) return <Empty />;
  if (action === 'driver_limits' && !driver) return <Empty />;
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
    driver_limits: t('Edit driver limits', 'డ్రైవర్ పరిమితులు మార్చండి'),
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
    if (action === 'terms' && c) {
      payload.blockAfterDays ??= null;
      payload.overdueReminders = payload.overdueReminders === 'yes';
      if (
        Number(payload.limit) < c.limit - c.available ||
        Number(payload.limit) > 100_000_000_000 ||
        Number(payload.rateBps) > 10000 ||
        Number(payload.dueDays) > 3650 ||
        Number(payload.graceDays) > 3650 ||
        Number(payload.blockAfterDays) > 3650
      ) {
        toast(
          t(
            'Cover outstanding principal and reservations. Use 0–100% and 0–3,650 days.',
            'బకాయి అసలు, రిజర్వులకు పరిమితి సరిపోవాలి. 0–100%, 0–3,650 రోజులు నమోదు చేయండి.',
          ),
          true,
        );
        return;
      }
    }
    if (action === 'driver' || action === 'driver_limits') {
      if (action === 'driver_limits') payload.id = id;
      for (const key of ['transactionLimit', 'dailyLimit']) {
        if (Number(payload[key]) > 100_000_000_000) {
          toast(t('Maximum limit is ' + money(100_000_000_000), 'గరిష్ఠ పరిమితి ' + money(100_000_000_000)), true);
          return;
        }
        if (action === 'driver_limits') payload[key] ??= null;
      }
    }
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
        {['customer', 'policy'].includes(action) && limit}
        {action === 'terms' && c && <CreditLimit account={c} />}
        {['driver', 'driver_limits'].includes(action) && (
          <>
            {driver && <h2>{driver.name}</h2>}
            {input(
              'transactionLimit',
              t('Per fill limit (₹)', 'ఒక్కసారి పరిమితి (₹)'),
              2,
              driver?.transactionLimit ?? undefined,
              true,
            )}
            {input(
              'dailyLimit',
              t('Daily limit (₹)', 'రోజువారీ పరిమితి (₹)'),
              2,
              driver?.dailyLimit ?? undefined,
              true,
            )}
            <Help>
              {t(
                'Leave a limit blank for no cap. ₹0 blocks spending. Customer approval is always required.',
                'పరిమితి వద్దంటే ఖాళీగా ఉంచండి. ₹0 వాడకాన్ని ఆపుతుంది. ఖాతాదారు అనుమతి తప్పనిసరి.',
              )}
            </Help>
          </>
        )}
        {action === 'terms' && (
          <>
            {input('rateBps', t('Annual interest (%)', 'వార్షిక వడ్డీ (%)'), 2, c?.rateBps)}
            {input('dueDays', t('Due after (days)', 'గడువు రోజులు'), 0, c?.dueDays)}
            {input('graceDays', t('Grace days', 'మినహాయింపు రోజులు'), 0, c?.graceDays)}
            {input(
              'blockAfterDays',
              t('Pause credit after overdue days', 'గడువు దాటిన ఎన్ని రోజులకు అరువు ఆపాలి'),
              0,
              c?.blockAfterDays ?? undefined,
              true,
            )}
            <small>
              {t(
                'Leave blank to keep credit open. Enter 0 to pause it on the first overdue day. Repayments stay open.',
                'ఆపకూడదంటే ఖాళీగా వదిలేయండి. గడువు దాటిన మొదటి రోజే ఆపాలంటే 0 ఇవ్వండి. చెల్లింపులు ఎప్పుడైనా చేయవచ్చు.',
              )}
            </small>
            <label>
              {t('Overdue reminders', 'బకాయి గుర్తుచూపులు')}
              <select name="overdueReminders" defaultValue={c?.overdueReminders === false ? 'no' : 'yes'}>
                <option value="yes">{t('Weekly with customer consent', 'ఖాతాదారు అనుమతితో వారానికోసారి')}</option>
                <option value="no">{t('Off', 'ఆఫ్')}</option>
              </select>
            </label>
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
