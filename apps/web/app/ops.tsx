import { useRef, useState } from 'react';
import {
  BadgeCheck,
  ClipboardCheck,
  Download,
  LockKeyhole,
  Pencil,
  Plus,
  TriangleAlert,
  UserRoundPlus,
} from 'lucide-react';
import { decimal, litres, money, type AccessMember, type Entry, type Shift } from './data';
import {
  dateKey,
  download,
  Empty,
  formatDate,
  Help,
  label,
  Link,
  More,
  PageTitle,
  Pairs,
  Pump,
  useApp,
} from './kit';
import { Alerts } from './push';
import { Proof } from './proof';

function Activity({ items }: { items: Entry[] }) {
  const { t, s, lang } = useApp();
  return (
    <>
      {items.length === 0 ? (
        <Empty />
      ) : (
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>{t('Date', 'తేదీ')}</th>
                <th>{t('Activity', 'కార్యకలాపం')}</th>
                <th>{t('Recorded by', 'నమోదు చేసినవారు')}</th>
                <th>{t('Amount', 'మొత్తం')}</th>
              </tr>
            </thead>
            <tbody>
              {items.map((e) => (
                <tr key={e.id}>
                  <td>{formatDate(e.at, lang, s.timeZone)}</td>
                  <td>
                    <b>{label(t, e.kind)}</b>
                    {e.label !== e.kind && <small>{e.label}</small>}
                    {(e.kind === 'PURCHASE' || e.kind === 'EXPENSE') && <Proof id={e.id} />}
                    {e.productId && (
                      <small>
                        {s.products.find((x) => x.id === e.productId)?.nozzle} · {litres(e.volume)}
                      </small>
                    )}
                  </td>
                  <td>{e.staff}</td>
                  <td>
                    {e.amount ? money(e.amount) : '—'}
                    {e.method && <small>{label(t, e.method)}</small>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <More kind="entries" />
    </>
  );
}

export function Stock() {
  const { s, t, go, owner, admin, staff } = useApp();
  if (!staff) return <Empty />;
  return (
    <div className="stack">
      <PageTitle title={t('Fuel stock', 'ఇంధన నిల్వ')}>
        {owner && (
          <button className="primary" onClick={() => go('form', 'product')}>
            <Plus />
            {t('Add nozzle', 'నాజిల్ జోడించండి')}
          </button>
        )}
      </PageTitle>
      {!s.products.length && <Empty />}
      <div className="columns">
        {s.products.map((p) => {
          const pct = p.capacity && p.stock !== null ? Math.min(100, (p.stock * 100) / p.capacity) : null;
          return (
            <section key={p.id} className="panel stack">
              <div className="between">
                <div className="inline">
                  <Pump p={p} />
                  <div>
                    <h2>
                      {p.nozzle} · {label(t, p.name)}
                    </h2>
                    <p>
                      {money(p.rate)} {t('per litre', 'లీటరుకు')}
                    </p>
                  </div>
                </div>
                {owner && (
                  <button onClick={() => go('form', 'price', p.id)}>
                    <Pencil />
                    {t('Price', 'ధర')}
                  </button>
                )}
              </div>
              <div className="between">
                <b>{litres(p.stock)}</b>
                {pct !== null && (
                  <span>
                    {Math.floor(pct)}% · {litres(p.capacity)}
                  </span>
                )}
              </div>
              {pct !== null && (
                <progress
                  style={{ width: '100%', accentColor: pct < 30 ? '#f69242' : 'var(--tone)' }}
                  aria-label={p.nozzle}
                  value={pct}
                  max={100}
                />
              )}
              {((pct !== null && pct < 30) || p.stock === 0) && (
                <span className="warning">
                  <TriangleAlert />
                  {t('Reorder soon', 'త్వరలో ఆర్డర్ చేయండి')}
                </span>
              )}
              {admin && (
                <button onClick={() => go('form', 'PURCHASE', p.id)}>
                  <Plus />
                  {t('Record delivery', 'సరుకు రాక నమోదు')}
                </button>
              )}
            </section>
          );
        })}
      </div>
      {admin && (
        <section className="panel stack">
          <div className="between">
            <h2>{t('Recent purchases', 'ఇటీవలి కొనుగోళ్లు')}</h2>
            <Link onClick={() => go('expenses')}>{t('Suppliers', 'సరఫరాదారులు')}</Link>
          </div>
          <Activity items={s.entries.filter((e) => e.kind === 'PURCHASE')} />
        </section>
      )}
    </div>
  );
}

export function Expenses() {
  const { s, t, go, admin } = useApp();
  const [kind, select] = useState('ALL');
  if (!admin) return <Empty />;
  const kinds = ['EXPENSE', 'PURCHASE', 'SUPPLIER_PAYMENT'];
  const filters = s.entries.filter((e) => kinds.includes(e.kind) && (kind === 'ALL' || kind === e.kind));
  return (
    <div className="stack">
      <PageTitle title={t('Expenses & suppliers', 'ఖర్చులు, సరఫరాదారులు')}>
        <button onClick={() => go('form', 'PURCHASE')}>
          <Plus />
          {t('Purchase', 'కొనుగోలు')}
        </button>
        <button className="primary" onClick={() => go('form', 'EXPENSE')}>
          <Plus />
          {t('Expense', 'ఖర్చు')}
        </button>
      </PageTitle>
      <section className="panel stack">
        <div className="between">
          <h2>{t('Supplier balances', 'సరఫరాదారుల బకాయిలు')}</h2>
          {s.suppliers && <b>{money(s.suppliers.reduce((total, row) => total + row.due, 0))}</b>}
        </div>
        {s.suppliers?.length ? (
          s.suppliers.map((supplier) => (
            <div key={supplier.name} className="between">
              <b>{supplier.name}</b>
              <div className="inline">
                {money(supplier.due)}
                {supplier.due > 0 && (
                  <button onClick={() => go('form', 'SUPPLIER_PAYMENT', supplier.name)}>
                    {t('Record payment', 'చెల్లింపు నమోదు')}
                  </button>
                )}
              </div>
            </div>
          ))
        ) : (
          <Empty />
        )}
        <Help>
          {t(
            'Record deliveries under the same supplier name. Record a payment after settling it externally.',
            'అదే సరఫరాదారు పేరుతో సరుకు రాకను నమోదు చేయండి. చెల్లించిన తర్వాత ఇక్కడ నమోదు చేయండి.',
          )}
        </Help>
      </section>
      <section className="panel stack">
        <div className="between">
          <h2>{t('Recent activity', 'ఇటీవలి లావాదేవీలు')}</h2>
          <select
            aria-label={t('Filter by type', 'రకం ఎంచుకోండి')}
            value={kind}
            onChange={(e) => select(e.target.value)}
          >
            <option value="ALL">{t('All types', 'అన్ని రకాలు')}</option>
            {kinds.map((k) => (
              <option key={k} value={k}>
                {label(t, k)}
              </option>
            ))}
          </select>
        </div>
        <Activity items={filters} />
      </section>
    </div>
  );
}

function Attendance() {
  const { t, s, lang, run, busy } = useApp();
  const last = s.entries.find((e) => e.mine && (e.kind === 'CHECK_IN' || e.kind === 'CHECK_OUT'));
  const kind = last?.kind === 'CHECK_IN' ? 'CHECK_OUT' : 'CHECK_IN';
  return (
    <div className="between">
      <div>
        <b>{t('My attendance', 'నా హాజరు')}</b>
        {last && (
          <small>
            {label(t, last.kind)} · {formatDate(last.at, lang, s.timeZone)}
          </small>
        )}
      </div>
      <button disabled={busy} onClick={() => void run('entry', { kind })}>
        <ClipboardCheck />
        {label(t, kind)}
      </button>
    </div>
  );
}
function Handover({ shift }: { shift: Shift }) {
  const { s, t, lang, admin, owner, go, run, busy } = useApp();
  const product = s.products.find((p) => p.nozzle === shift.nozzle);
  const cash = shift.expectedCash !== null && shift.cash !== null ? shift.cash - shift.expectedCash : null;
  const meter =
    shift.expectedMeter !== null && shift.closing !== null ? shift.closing - shift.expectedMeter : null;
  const variance = cash !== 0 || meter !== 0;
  const complete = shift.status !== 'OPEN';
  const submitted = shift.status === 'SUBMITTED';
  const verify = () => {
    const msg = variance
      ? t(
          'Accept this cash or meter difference and close the shift?',
          'ఈ నగదు లేదా మీటర్ తేడాను అంగీకరించి షిఫ్ట్ ముగించాలా?',
        )
      : t('Verify the counts and close the shift?', 'లెక్కలు ధృవీకరించి షిఫ్ట్ ముగించాలా?');
    if (window.confirm(msg)) void run('verify_shift', { id: shift.id });
  };
  return (
    <section className="panel stack">
      <div className="between">
        <div>
          <h2>{shift.staff}</h2>
          <small>
            {shift.nozzle} · {label(t, product?.name)} · {formatDate(shift.at, lang, s.timeZone)}
          </small>
        </div>
        <span className="pill">{label(t, shift.status)}</span>
      </div>
      {!complete ? (
        <>
          <Pairs
            rows={[
              [t('Opening meter', 'ప్రారంభ మీటర్'), litres(shift.opening)],
              [t('Opening cash', 'ప్రారంభ నగదు'), money(shift.float)],
            ]}
          />
          {shift.mine && (
            <button className="primary" onClick={() => go('form', 'close_shift', shift.id)}>
              {t('Submit handover', 'షిఫ్ట్ లెక్కలు సమర్పించండి')}
            </button>
          )}
        </>
      ) : (
        <>
          <Pairs
            rows={[
              [t('Opening meter', 'ప్రారంభ మీటర్'), litres(shift.opening)],
              [t('Closing meter', 'ముగింపు మీటర్'), litres(shift.closing)],
              [
                t('Billed volume', 'బిల్లు పరిమాణం'),
                shift.expectedMeter !== null ? litres(shift.expectedMeter - shift.opening) : '—',
              ],
              [t('Meter difference', 'మీటర్ తేడా'), litres(meter)],
              [t('Expected cash', 'ఉండాల్సిన నగదు'), money(shift.expectedCash)],
              [t('Counted cash', 'లెక్కించిన నగదు'), money(shift.cash)],
              [
                cash !== null && cash < 0 ? t('Cash shortage', 'నగదు కొరత') : t('Cash surplus', 'అదనపు నగదు'),
                cash === null ? '—' : money(Math.abs(cash)),
              ],
            ]}
          />
          {variance ? (
            <div className="warning inline">
              <TriangleAlert />
              {submitted
                ? t('Owner review required', 'యజమాని సమీక్ష అవసరం')
                : t('Difference accepted by owner', 'తేడాను యజమాని అంగీకరించారు')}
            </div>
          ) : (
            <div className="inline">
              <BadgeCheck />
              {t('Cash and meter match', 'నగదు, మీటర్ సరిపోలాయి')}
            </div>
          )}
          {submitted && admin && (!variance || owner) && (
            <button className="primary" disabled={busy} onClick={verify}>
              {variance
                ? t('Accept difference & close', 'తేడా అంగీకరించి ముగించండి')
                : t('Verify & close', 'ధృవీకరించి ముగించండి')}
            </button>
          )}
        </>
      )}
    </section>
  );
}
export function Shifts() {
  const { s, t, admin, staff, go } = useApp();
  const [past, showPast] = useState(false);
  if (!staff) return <Empty />;
  const rows = s.shifts.filter((row) => (row.status === 'CLOSED') === past);
  return (
    <div className="stack">
      <PageTitle title={t('Shift handover', 'షిఫ్ట్ అప్పగింత')}>
        {admin && <button onClick={() => go('team')}>{t('Team', 'సిబ్బంది')}</button>}
        {!s.shifts.some((x) => x.mine && x.status === 'OPEN') && (
          <button className="primary" onClick={() => go('form', 'open_shift')}>
            <Plus />
            {t('Start shift', 'షిఫ్ట్ ప్రారంభించండి')}
          </button>
        )}
      </PageTitle>
      <section className="panel">
        <Attendance />
      </section>
      <div className="inline">
        <button aria-pressed={!past} className={!past ? 'primary' : ''} onClick={() => showPast(false)}>
          {t('Open & under review', 'సమీక్షలో ఉన్నవి')}
        </button>
        <button aria-pressed={past} className={past ? 'primary' : ''} onClick={() => showPast(true)}>
          {t('Closed', 'ముగిసినవి')}
        </button>
      </div>
      {rows.length ? (
        <div className="columns">
          {rows.map((row) => (
            <Handover key={row.id} shift={row} />
          ))}
        </div>
      ) : (
        <Empty />
      )}
      <More kind="shifts" />
      {!admin && (
        <section className="panel stack">
          <h2>{t('My attendance log', 'నా హాజరు వివరాలు')}</h2>
          <Activity items={s.entries.filter((e) => e.kind === 'CHECK_IN' || e.kind === 'CHECK_OUT')} />
        </section>
      )}
    </div>
  );
}

function StationAccess({ members }: { members: AccessMember[] }) {
  const { s, t, owner, run, busy } = useApp();
  const [query, search] = useState('');
  const [person, select] = useState<AccessMember | null>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  if (!owner) return null;
  const actionText = (p: AccessMember) =>
    p.active ? t('Pause access', 'అనుమతి నిలిపివేయండి') : t('Restore access', 'అనుమతి పునరుద్ధరించండి');
  const describe = (p: AccessMember) =>
    [label(t, p.role), p.phoneLast4 ? '•••• ' + p.phoneLast4 : null].filter(Boolean).join(' · ');
  const matches = members.filter((p) =>
    (p.name + ' ' + describe(p)).toLowerCase().includes(query.trim().toLowerCase()),
  );
  return (
    <section className="panel stack">
      <div className="between">
        <h2>{t('Station access', 'స్టేషన్ అనుమతులు')}</h2>
        <input
          type="search"
          aria-label={t('Find a member', 'సభ్యులను వెతకండి')}
          placeholder={t('Name, role or last 4 digits', 'పేరు, పాత్ర లేదా చివరి 4 అంకెలు')}
          value={query}
          onChange={(e) => search(e.target.value)}
        />
      </div>
      <Help>
        {t(
          'Manage sign-in at this station. Pausing access keeps past bills and balances intact.',
          'ఈ స్టేషన్ లాగిన్ అనుమతులు మార్చండి. అనుమతి నిలిపినా పాత బిల్లులు, బకాయిలు మారవు.',
        )}
      </Help>
      {matches.length === 0 && <Empty />}
      <ul className="member-list">
        {matches.map((p) => (
          <li key={p.id}>
            <div>
              <b>{p.name}</b>
              <small>{describe(p)}</small>
            </div>
            <span className={p.active ? 'pill' : 'pill danger'}>
              {p.active ? t('Active', 'యాక్టివ్') : t('Paused', 'నిలిపివేశారు')}
            </span>
            <button
              disabled={busy}
              onClick={() => {
                select(p);
                dialog.current?.showModal();
              }}
            >
              {actionText(p)}
            </button>
          </li>
        ))}
      </ul>
      <dialog
        className="panel access-dialog"
        ref={dialog}
        aria-labelledby="access-question"
        onClose={() => select(null)}
      >
        {person && (
          <div className="stack">
            <h2 id="access-question">{actionText(person)}?</h2>
            <div className="inset">
              <b>{person.name}</b>
              <small>
                {describe(person)} · {s.station}
              </small>
            </div>
            <p>
              {person.active
                ? t(
                    'This stops station access and cancels their unused approvals and requests. They may need a new QR after access is restored.',
                    'స్టేషన్ అనుమతి ఆగిపోతుంది. వాడని ఆమోదాలు, అభ్యర్థనలు రద్దవుతాయి. అనుమతి పునరుద్ధరించాక కొత్త QR అవసరం కావచ్చు.',
                  )
                : t(
                    'They will regain access with the same role. Driver permissions are managed separately.',
                    'అదే పాత్రతో మళ్లీ అనుమతి పొందుతారు. డ్రైవర్ అనుమతులు వేరుగా ఉంటాయి.',
                  )}
            </p>
            <div className="between">
              <button onClick={() => dialog.current?.close()}>{t('Cancel', 'రద్దు')}</button>
              <button
                className="primary"
                disabled={busy}
                onClick={() => {
                  dialog.current?.close();
                  void run('set_access', { id: person.id, active: !person.active });
                }}
              >
                {actionText(person)}
              </button>
            </div>
          </div>
        )}
      </dialog>
    </section>
  );
}

export function Team() {
  const { s, t, go, admin, owner } = useApp();
  const [query, search] = useState('');
  if (!admin) return <Empty />;
  const team = (s.team ?? []).filter((person) =>
    (person.name + ' ' + label(t, person.role)).toLowerCase().includes(query.trim().toLowerCase()),
  );
  return (
    <div className="stack">
      <PageTitle title={t('Team & access', 'సిబ్బంది, అనుమతులు')}>
        <button className="primary" onClick={() => go('form', 'link')}>
          <UserRoundPlus />
          {t('Link verified phone', 'ధృవీకరించిన ఫోన్ జత చేయండి')}
        </button>
      </PageTitle>
      <div className="columns">
        <section className="panel stack">
          <h2>{t('Staff', 'సిబ్బంది')}</h2>
          <Attendance />
          <Link onClick={() => go('shifts')}>{t('Review shifts', 'షిఫ్టులు సమీక్షించండి')}</Link>
        </section>
        <section className="panel stack">
          <h2>{t('Account permissions', 'ఖాతా అనుమతులు')}</h2>
          <div className="between">
            <span>{t('Manager credit ceiling', 'మేనేజర్ అరువు పరిమితి')}</span>
            <b>{money(s.managerLimit)}</b>
          </div>
          <Help>
            {t(
              'This limits the credit a manager can assign when opening an account. Only the owner can link new employees.',
              'కొత్త ఖాతాపై మేనేజర్ ఇవ్వగల గరిష్ఠ అరువు ఇది. యజమాని మాత్రమే కొత్త ఉద్యోగులను జత చేయగలరు.',
            )}
          </Help>
          {owner && (
            <button onClick={() => go('form', 'policy')}>
              <Pencil />
              {t('Edit ceiling', 'పరిమితి మార్చండి')}
            </button>
          )}
        </section>
      </div>
      {owner && s.accessMembers && <StationAccess members={s.accessMembers} />}
      <section className="panel stack">
        <div className="between">
          <h2>{t('Station team', 'స్టేషన్ సిబ్బంది')}</h2>
          <input
            type="search"
            aria-label={t('Find employee', 'సిబ్బందిని వెతకండి')}
            placeholder={t('Name or role', 'పేరు లేదా పాత్ర')}
            value={query}
            onChange={(event) => search(event.target.value)}
          />
        </div>
        {team.map((person) => (
          <div className="between" key={person.id}>
            <b>{person.name}</b>
            <span className="pill">{label(t, person.role)}</span>
          </div>
        ))}
        {!team.length && <Empty />}
      </section>
      <section className="panel stack">
        <h2>{t('Recent attendance', 'ఇటీవలి హాజరు')}</h2>
        <Activity items={s.entries.filter((e) => e.kind === 'CHECK_IN' || e.kind === 'CHECK_OUT')} />
      </section>
    </div>
  );
}
function CloseDay() {
  const { s, t, go, run, busy } = useApp();
  const stamp = dateKey(Date.now(), s.timeZone);
  const closed = s.entries.some((e) => e.kind === 'DAY_CLOSE' && dateKey(e.at, s.timeZone) === stamp);
  const shifts = s.shifts.filter((x) => x.status !== 'CLOSED').length;
  const active = s.requests.filter(
    (x) =>
      x.status === 'DISPENSING' ||
      (!x.advance && ['APPROVED', 'PENDING'].includes(x.status) && Date.parse(x.expires) > Date.now()),
  ).length;
  const post = () => {
    if (
      window.confirm(
        t(
          'Close today? This stops new sales, collections and shift starts until station midnight.',
          'ఈ రోజు లెక్కలు ముగించాలా? స్టేషన్‌లో అర్ధరాత్రి వరకు కొత్త అమ్మకాలు, వసూళ్లు, షిఫ్ట్ ప్రారంభాలు ఆగుతాయి.',
        ),
      )
    )
      void run('entry', { kind: 'DAY_CLOSE' });
  };
  return (
    <section className="panel stack">
      <h2>
        {t('End of day', 'రోజు ముగింపు')} · {stamp}
      </h2>
      {closed ? (
        <span className="inline">
          <LockKeyhole />
          {t('Day closed', 'ఈ రోజు ముగిసింది')}
        </span>
      ) : (
        <>
          {(shifts > 0 || active > 0) && (
            <Help>
              {t(
                'Finish pending fills and verify all shifts before closing.',
                'ముందు ఇంధన అభ్యర్థనలు పూర్తి చేసి షిఫ్టులు ధృవీకరించండి.',
              )}
            </Help>
          )}
          <div className="inline">
            <button onClick={() => go('shifts')}>
              {t('Open shifts', 'పూర్తి కాని షిఫ్టులు')} · {shifts}
            </button>
            <button onClick={() => go('requests')}>
              {t('Pending fills', 'పెండింగ్ అభ్యర్థనలు')} · {active}
            </button>
            <button className="primary" disabled={busy || shifts > 0 || active > 0} onClick={post}>
              <LockKeyhole />
              {t('Close today', 'రోజు ముగించండి')}
            </button>
          </div>
        </>
      )}
    </section>
  );
}

export function Reports() {
  const { s, t, go, admin, lang, hasMore } = useApp();
  const [selected, select] = useState('');
  if (!admin) return <Empty />;
  const days = s.daily ?? [];
  const stamp = selected || days.at(-1)?.day || dateKey(Date.now(), s.timeZone);
  const sameDate = (e: { at: string; reversed: boolean }) =>
    !e.reversed && dateKey(e.at, s.timeZone) === stamp;
  const bills = s.bills.filter(sameDate),
    entries = s.entries.filter(sameDate);
  const totals = days.find((row) => row.day === stamp);
  const sales = bills.reduce((n, b) => n + b.amount, 0);
  const collection = entries.filter((e) => e.kind === 'REPAYMENT');
  const paid = collection.reduce((n, e) => n + e.amount, 0);
  const reached = (k: 'entries' | 'bills') => {
    const last = s[k].at(-1);
    return !hasMore(k) || (!!last && dateKey(last.at, s.timeZone) < stamp);
  };
  const loaded = reached('bills') && reached('entries');
  // A 300-row snapshot may not contain all transactions for a reporting day.
  // Never present those subtotals as reconciled station totals.
  const matches =
    totals &&
    bills.length === totals.bills &&
    collection.length === totals.repayments &&
    sales === totals.sales &&
    paid === totals.collections;
  const headers = [
    t('Day', 'రోజు'),
    t('Bills', 'బిల్లులు'),
    t('Sales (₹)', 'అమ్మకాలు (₹)'),
    t('Volume (L)', 'పరిమాణం (లీ)'),
    t('Repayments', 'చెల్లింపులు'),
    t('Collections (₹)', 'వసూళ్లు (₹)'),
  ];
  const csv = () =>
    download('bunkwise-' + s.stationId + '-' + days.at(-1)?.day, [
      headers,
      ...days.map((d) => [
        d.day,
        d.bills,
        decimal(d.sales),
        decimal(d.volume, 3),
        d.repayments,
        decimal(d.collections),
      ]),
    ]);
  const dateName = (day: string) =>
    new Date(day + 'T12:00:00Z').toLocaleDateString(lang === 'te' ? 'te-IN' : 'en-IN', {
      timeZone: 'UTC',
      day: 'numeric',
      month: 'short',
      year: 'numeric',
    });
  const entriesSum = (kind: string) =>
    entries.filter((e) => e.kind === kind).reduce((n, e) => n + e.amount, 0);
  return (
    <div className="stack">
      <PageTitle title={t('Station reports', 'స్టేషన్ నివేదికలు')}>
        {days.length > 0 && (
          <button onClick={csv}>
            <Download />
            {t('Daily totals CSV', 'రోజువారీ మొత్తం CSV')}
          </button>
        )}
        <button onClick={() => go('expenses')}>{t('Expenses & suppliers', 'ఖర్చులు, సరఫరాదారులు')}</button>
      </PageTitle>
      <div className="columns">
        <section className="panel stack">
          <div className="between">
            <h2>{t('Daily totals', 'రోజువారీ మొత్తం')}</h2>
            {!!days.length && (
              <select
                aria-label={t('Report day', 'నివేదిక తేదీ')}
                value={stamp}
                onChange={(e) => select(e.target.value)}
              >
                {[...days].reverse().map((d) => (
                  <option key={d.day} value={d.day}>
                    {dateName(d.day)}
                  </option>
                ))}
              </select>
            )}
          </div>
          {totals ? (
            <Pairs
              rows={[
                [t('Sales', 'అమ్మకాలు'), money(totals.sales)],
                [t('Bills', 'బిల్లులు'), totals.bills],
                [t('Fuel sold', 'ఇంధన అమ్మకం'), litres(totals.volume)],
                [t('Collections', 'వసూళ్లు'), money(totals.collections)],
                [t('Repayments', 'చెల్లింపులు'), totals.repayments],
              ]}
            />
          ) : (
            <Empty />
          )}
          <Link onClick={() => go('payments')}>{t('View payments', 'చెల్లింపులు చూడండి')}</Link>
        </section>
        <section className="panel stack">
          <h2>{t('Sales by payment method', 'చెల్లింపు రకం ప్రకారం అమ్మకాలు')}</h2>
          {loaded && matches ? (
            <>
              <Pairs
                rows={['CASH', 'UPI', 'CARD', 'BANK', 'CREDIT'].map((m) => [
                  label(t, m),
                  money(bills.filter((b) => b.method === m).reduce((n, b) => n + b.amount, 0)),
                ])}
              />
              <span className="inline">
                <BadgeCheck />
                {t('Bills and collections match station totals', 'బిల్లులు, వసూళ్లు స్టేషన్ మొత్తాలతో సరిపోలాయి')}
              </span>
            </>
          ) : (
            <>
              <Help>
                {t(
                  'Load earlier bills and entries or refresh to match the daily totals.',
                  'రోజు మొత్తాలు సరిపోల్చేందుకు పాత బిల్లులు, నమోదులు లోడ్ చేయండి లేదా మళ్ళీ తెరవండి.',
                )}
              </Help>
              {!reached('bills') && (
                <>
                  <small>{t('Bills', 'బిల్లులు')}</small>
                  <More kind="bills" />
                </>
              )}
              {!reached('entries') && (
                <>
                  <small>{t('Entries', 'నమోదులు')}</small>
                  <More kind="entries" />
                </>
              )}
            </>
          )}
        </section>
        {loaded && matches && (
          <section className="panel stack">
            <h2>{t('Purchases & payments', 'కొనుగోళ్లు, చెల్లింపులు')}</h2>
            <Pairs
              rows={['EXPENSE', 'PURCHASE', 'SUPPLIER_PAYMENT'].map((k) => [
                label(t, k),
                money(entriesSum(k)),
              ])}
            />
          </section>
        )}
        <section className="panel stack">
          <h2>{t('Current balances', 'ప్రస్తుత బకాయిలు')}</h2>
          <Pairs
            rows={[
              [t('Principal', 'అసలు'), money(s.customers.reduce((n, c) => n + c.principal, 0))],
              [t('Interest', 'వడ్డీ'), money(s.customers.reduce((n, c) => n + c.interest, 0))],
              [t('Supplier dues', 'సరఫరాదారుల బకాయిలు'), money(s.suppliers?.reduce((n, c) => n + c.due, 0))],
            ]}
          />
        </section>
      </div>
      <CloseDay />
      <section className="panel stack">
        <h2>{t('Recent disputes', 'ఇటీవలి ఫిర్యాదులు')}</h2>
        <Activity items={s.entries.filter((e) => e.kind === 'DISPUTE')} />
      </section>
    </div>
  );
}

export function Settings() {
  const { s, t, mode, setMode, lang, toggleLang, logout, client, go } = useApp();
  const choices = [
    ['system', t('System', 'పరికరం ప్రకారం')],
    ['light', t('Light', 'లైట్')],
    ['dark', t('Dark', 'డార్క్')],
  ] as const;
  return (
    <div className="stack">
      <PageTitle title={t('Settings & alerts', 'సెట్టింగ్‌లు, హెచ్చరికలు')} />
      <div className="columns">
        <section className="panel stack">
          <h2>{s.name}</h2>
          <span>
            {label(t, s.role)} · {s.station}
          </span>
          <b>{t('Theme', 'థీమ్')}</b>
          <div className="inline">
            {choices.map(([id, n]) => (
              <button
                key={id}
                className={mode === id ? 'primary' : ''}
                aria-pressed={mode === id}
                onClick={() => setMode(id)}
              >
                {n}
              </button>
            ))}
          </div>
          <label>
            {t('App language', 'యాప్ భాష')}
            <select value={lang} onChange={toggleLang}>
              <option value="en">English</option>
              <option value="te">తెలుగు</option>
            </select>
          </label>
          <button onClick={() => go('form', 'DISPUTE')}>{t('Report an issue', 'ఫిర్యాదు నమోదు చేయండి')}</button>
          {client && <button onClick={logout}>{t('Sign out', 'లాగ్ అవుట్')}</button>}
        </section>
        <Alerts />
      </div>
    </div>
  );
}
