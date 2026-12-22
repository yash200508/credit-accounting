import { useEffect, useState, type FormEvent } from 'react';
import { Printer, ShieldCheck } from 'lucide-react';
import { approvalDeadline, money, scaled, stationPhone, vehicleNumber, type RequestRow } from './data';
import { useApp, PageTitle, Pairs, Help, label, formatDate } from './kit';

function ApprovalDetails({ row }: { row: RequestRow }) {
  const { s, t, lang } = useApp();
  const product = s.products.find((p) => p.id === row.productId);
  return (
    <Pairs
      rows={[
        [t('Account', 'ఖాతా'), row.customer],
        [t('For', 'ఎవరికి'), row.driver || t('Account holder', 'ఖాతాదారు')],
        [t('Vehicle', 'వాహనం'), row.vehicle],
        [t('Fuel', 'ఇంధనం'), product ? product.nozzle + ' · ' + label(t, product.name) : '—'],
        [t('Maximum charge', 'గరిష్ఠ మొత్తం'), money(row.amount)],
        [t('Use by', 'గడువు'), formatDate(row.expires, lang, s.timeZone)],
      ]}
    />
  );
}

export function Preapprove() {
  const { s, t, go, run, busy } = useApp();
  const [driverId, setDriver] = useState('');
  const [productId, setProduct] = useState(s.products[0]?.id ?? '');
  const [amount, setAmount] = useState('');
  const [plate, setPlate] = useState('');
  const [duration, setDuration] = useState('60');
  const [issued, setIssued] = useState<{ id: string; code?: string }>();
  const account = s.customers[0];
  if (s.role !== 'CUSTOMER' || !account) return null;
  if (issued) {
    const row = s.requests.find((q) => q.id === issued.id);
    const unused = !row || (row.status === 'APPROVED' && approvalDeadline(row) > Date.now());
    return (
      <div className="narrow stack">
        <PageTitle title={t('Advance approval', 'ముందస్తు అనుమతి')} />
        <section className="panel stack">
          <h2>{s.station}</h2>
          {row && <ApprovalDetails row={row} />}
          <small>
            {t('Customer phone number', 'ఖాతాదారు ఫోన్ నంబర్')} · {account.phone}
          </small>
          {unused && issued.code ? (
            <>
              <div className="inset center">
                <small>{t('One-time fuel code', 'ఒక్కసారి వాడే ఇంధన కోడ్')}</small>
                <code className="fuel-code">{issued.code.match(/.{1,4}/g)?.join(' ')}</code>
              </div>
              <Help>
                {t(
                  'This code appears only once. The person collecting fuel can show their QR or use this code with the account phone number. Keep it private.',
                  'ఈ కోడ్ ఒక్కసారే కనిపిస్తుంది. ఇంధనం తీసుకునేవారు వారి QR లేదా ఖాతా ఫోన్ నంబర్‌తో ఈ కోడ్ వాడవచ్చు. కోడ్‌ను జాగ్రత్తగా ఉంచండి.',
                )}
              </Help>
              <button onClick={() => window.print()}>
                <Printer />
                {t('Print fuel code', 'కోడ్ ముద్రించండి')}
              </button>
            </>
          ) : (
            <Help>
              {t(
                'The code is no longer available. Check the approval before creating another.',
                'కోడ్ అందుబాటులో లేదు. మరొక అనుమతి ఇచ్చే ముందు పాతది తనిఖీ చేయండి.',
              )}
            </Help>
          )}
          <button className="primary" onClick={() => go('home')}>
            {t('Done', 'పూర్తయింది')}
          </button>
        </section>
      </div>
    );
  }
  const drivers = s.drivers.filter((d) => d.active && d.customerId === account.id);
  const driver = drivers.find((d) => d.id === driverId);
  const product = s.products.find((p) => p.id === productId);
  const who = driver?.name || t('Myself', 'నా కోసం');
  const vehicle = vehicleNumber(plate);
  const paise = scaled(amount);
  const minutes = scaled(duration, 0);
  const validDuration = minutes !== null && minutes >= 15 && minutes <= 1440;
  const max = Math.min(
    account.available,
    driver?.transactionLimit ?? Infinity,
    driver?.dailyLimit ?? Infinity,
  );
  const valid = vehicle && validDuration && product && (!driverId || driver) && paise && paise <= max;
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!valid || !product || !vehicle || !paise || !validDuration || busy) return;
    if (
      !confirm(
        [
          t('Approve one fill', 'ఒకసారి ఇంధనం తీసుకోవడానికి అనుమతించాలా'),
          who,
          vehicle,
          product.nozzle,
          label(t, product.name),
          money(paise),
          minutes + t(' min', ' నిమి'),
        ].join(' · ') + '?',
      )
    )
      return;
    const result = await run('preapprove', {
      driverId: driverId || null,
      productId,
      amount: paise,
      vehicle,
      minutes,
    });
    if (result?.id) {
      setIssued({ id: String(result.id), code: typeof result.code === 'string' ? result.code : undefined });
      window.scrollTo(0, 0);
    }
  }
  return (
    <div className="narrow">
      <PageTitle title={t('Approve in advance', 'ముందే అనుమతించండి')} />
      <form className="panel stack" onSubmit={submit}>
        <div className="between">
          <h2>{account.name}</h2>
          <div>
            {money(account.available)}
            <small>{t('Available credit', 'మిగిలిన పరిమితి')}</small>
          </div>
        </div>
        <label>
          {t('Who will collect fuel?', 'ఎవరు ఇంధనం తీసుకుంటారు?')}
          <select value={driverId} onChange={(e) => setDriver(e.target.value)}>
            <option value="">{t('Myself', 'నా కోసం')}</option>
            {drivers.map((d) => (
              <option key={d.id} value={d.id}>
                {d.name}
              </option>
            ))}
          </select>
        </label>
        {driver && (
          <small>
            {t('Per fill', 'ఒక్కసారి')} ·{' '}
            {driver.transactionLimit == null ? t('No cap', 'పరిమితి లేదు') : money(driver.transactionLimit)}
            {' · '}
            {t('Daily', 'రోజుకు')} ·{' '}
            {driver.dailyLimit == null ? t('No cap', 'పరిమితి లేదు') : money(driver.dailyLimit)}
          </small>
        )}
        <label>
          {t('Vehicle number', 'వాహనం నంబర్')}
          <input
            required
            maxLength={32}
            placeholder="AP 16 AB 2486"
            value={plate}
            onChange={(e) => setPlate(e.target.value.toUpperCase())}
          />
        </label>
        {plate && !vehicle && (
          <small role="alert" className="danger">
            {t('Enter a valid state or BH registration.', 'రాష్ట్రం లేదా BH వాహనం నంబర్ నమోదు చేయండి.')}
          </small>
        )}
        <label>
          {t('Fuel and nozzle', 'ఇంధనం, నాజిల్')}
          <select required value={productId} onChange={(e) => setProduct(e.target.value)}>
            {s.products.map((p) => (
              <option key={p.id} value={p.id}>
                {p.nozzle} · {label(t, p.name)} · {money(p.rate)}/L
              </option>
            ))}
          </select>
        </label>
        <label>
          {t('Maximum amount (₹)', 'గరిష్ఠ మొత్తం (₹)')}
          <input
            required
            inputMode="decimal"
            maxLength={14}
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
        </label>
        {amount && (!paise || paise > max) && (
          <small role="alert" className="danger">
            {t(
              'Enter a positive amount up to ' + money(max) + '.',
              'సున్నా కంటే ఎక్కువ, ' + money(max) + ' వరకు నమోదు చేయండి.',
            )}
          </small>
        )}
        <label>
          {t('Valid for (minutes)', 'గడువు (నిమిషాలు)')}
          <input
            required
            inputMode="numeric"
            maxLength={4}
            value={duration}
            onChange={(e) => setDuration(e.target.value)}
          />
        </label>
        <small className={validDuration ? '' : 'danger'}>
          {t('15 minutes to 24 hours (1,440 minutes).', '15 నిమిషాల నుంచి 24 గంటల వరకు (1,440 నిమిషాలు).')}
        </small>
        <Help>
          {t(
            'Reserves credit for one fill. You can cancel before dispensing. Only the fuel billed is charged.',
            'ఒక్కసారికి ఈ మొత్తం రిజర్వు అవుతుంది. ఇంధనం నింపడం మొదలవకముందు రద్దు చేయవచ్చు. బిల్లు మొత్తమే మీ ఖాతాలో చేరుతుంది.',
          )}
        </Help>
        <button className="primary" disabled={busy || !valid}>
          <ShieldCheck />
          {t('Approve one fill', 'ఒకసారి అనుమతించు')}
        </button>
      </form>
    </div>
  );
}

export type AdvanceMatch = {
  rows: RequestRow[];
  proof: { token: string } | { phone: string; code: string };
};

export function FindAdvance({ found }: { found: (match: AdvanceMatch) => void }) {
  const { t, run, busy } = useApp();
  const [phone, setPhone] = useState('');
  const [code, setCode] = useState('');
  const normalized = stationPhone(phone);
  const key = code.toUpperCase().replace(/[ -]/g, '');
  const valid = normalized && /^[A-F0-9]{16}$/.test(key);
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!normalized || !valid || busy) return;
    const proof = { phone: normalized, code: key };
    const result = await run('find_advance', proof);
    if (result) found({ proof, rows: (result.advances as RequestRow[]) || [] });
  }
  return (
    <form onSubmit={submit} autoComplete="off" className="panel stack">
      <Help>
        {t(
          'Use the code saved by the customer before arriving. Without it, scan the approved driver’s QR or ask the customer to sign in on a trusted device.',
          'ఖాతాదారు ముందే భద్రపరిచిన కోడ్ వాడండి. కోడ్ లేకుంటే అనుమతి ఉన్న డ్రైవర్ QR స్కాన్ చేయండి లేదా ఖాతాదారు నమ్మకమైన పరికరంలో లాగిన్ కావాలి.',
        )}
      </Help>
      <label>
        {t('Customer phone number', 'ఖాతాదారు ఫోన్ నంబర్')}
        <input
          type="tel"
          autoComplete="off"
          value={phone}
          maxLength={24}
          onChange={(e) => setPhone(e.target.value)}
          required
        />
      </label>
      <label>
        {t('One-time fuel code', 'ఒక్కసారి వాడే ఇంధన కోడ్')}
        <input
          type="password"
          autoComplete="off"
          value={code}
          maxLength={24}
          onChange={(e) => setCode(e.target.value)}
          required
        />
      </label>
      <small>{t('16 characters, using digits and letters A–F.', '16 అంకెలు లేదా A–F అక్షరాలు.')}</small>
      <button disabled={busy || !valid}>{t('Find approval', 'అనుమతి వెతకండి')}</button>
    </form>
  );
}

export function RedeemAdvance({
  match,
  clear,
  request,
}: {
  match: AdvanceMatch;
  clear: () => void;
  request?: () => void;
}) {
  const { t, s, lang, run, busy, go } = useApp();
  const [id, choose] = useState(match.rows.length === 1 ? match.rows[0].id : '');
  const [plate, setPlate] = useState('');
  const [now, tick] = useState(Date.now);
  useEffect(() => {
    const timer = setInterval(() => tick(Date.now()), 1000);
    return () => clearInterval(timer);
  }, []);
  const row = match.rows.find((q) => q.id === id);
  const product = s.products.find((p) => p.id === row?.productId);
  const open = s.shifts.find((sh) => sh.mine && sh.status === 'OPEN');
  const eligible =
    product &&
    (!open || open.nozzle === product.nozzle) &&
    !s.shifts.some((sh) => !sh.mine && sh.nozzle === product.nozzle && sh.status === 'OPEN');
  const expired = row && (row.status !== 'APPROVED' || approvalDeadline(row) <= now);
  const valid = row && eligible && !expired && vehicleNumber(plate) === row.vehicle;
  async function redeem() {
    if (!valid || !row || busy || approvalDeadline(row) <= Date.now()) return;
    const result = await run('redeem', { id, ...match.proof, vehicle: row.vehicle });
    if (result) go('fill', id);
  }
  return (
    <div className="narrow">
      <PageTitle title={t('Advance approval', 'ముందస్తు అనుమతి')} />
      <section className="panel stack">
        {match.rows.length > 1 && (
          <label>
            {t('Choose an approval', 'అనుమతి ఎంచుకోండి')}
            <select
              value={id}
              onChange={(e) => {
                choose(e.target.value);
                setPlate('');
              }}
            >
              <option value="">{t('Select vehicle', 'వాహనం ఎంచుకోండి')}</option>
              {match.rows.map((q) => (
                <option key={q.id} value={q.id}>
                  {q.vehicle} · {s.products.find((p) => p.id === q.productId)?.nozzle} · {money(q.amount)} ·{' '}
                  {formatDate(q.expires, lang, s.timeZone)}
                </option>
              ))}
            </select>
          </label>
        )}
        {!match.rows.length && <p role="alert">{t('No matching approval.', 'సరిపోలే అనుమతి లేదు.')}</p>}
        {row && (
          <>
            <ApprovalDetails row={row} />
            {expired ? (
              <p role="alert" className="danger">
                {t('Approval expired.', 'అనుమతి గడువు ముగిసింది.')}
              </p>
            ) : !eligible ? (
              <p role="alert" className="danger">
                {t('Use the approved nozzle on an available shift.', 'ఖాళీ షిఫ్ట్‌లో అనుమతించిన నాజిల్ వాడండి.')}
              </p>
            ) : (
              <>
                <label>
                  {t('Confirm vehicle number', 'వాహనం నంబర్ నిర్ధారించండి')}
                  <input
                    value={plate}
                    required
                    autoComplete="off"
                    maxLength={32}
                    onChange={(e) => setPlate(e.target.value.toUpperCase())}
                  />
                </label>
                <small className={plate && !valid ? 'danger' : ''}>
                  {t(
                    'Check the vehicle in person and type its approved number, including spaces or hyphens.',
                    'వాహనాన్ని తనిఖీ చేసి అనుమతించిన నంబర్‌ను ఖాళీలు, హైఫన్లతో సహా నమోదు చేయండి.',
                  )}
                </small>
                <button className="primary" disabled={busy || !valid} onClick={redeem}>
                  {t('Use approval and start dispensing', 'అనుమతితో ఇంధనం ఇవ్వడం ప్రారంభించండి')}
                </button>
              </>
            )}
          </>
        )}
        <button disabled={busy} onClick={clear}>
          {t('Check another code', 'మరో కోడ్ తనిఖీ చేయండి')}
        </button>
        {request && (
          <button disabled={busy} onClick={request}>
            {t('Request a different fill', 'మరోసారి అనుమతి కోరండి')}
          </button>
        )}
      </section>
    </div>
  );
}
