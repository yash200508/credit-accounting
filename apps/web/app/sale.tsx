import { useEffect, useRef, useState } from 'react';
import {
  BadgeCheck,
  Check,
  ChevronRight,
  Delete,
  Download,
  Printer,
  RefreshCw,
  ScanLine,
  Send,
  ShieldCheck,
  Timer,
  Truck,
  Camera,
  ReceiptText,
} from 'lucide-react';
import { QRCodeSVG } from 'qrcode.react';
import { FindAdvance, RedeemAdvance, type AdvanceMatch } from './advances';
import {
  approvalDeadline,
  vehicleNumber,
  money,
  litres,
  scaled,
  type Method,
  type Payload,
  decimal,
} from './data';
import {
  useApp,
  Link,
  Empty,
  More,
  Pump,
  Bills,
  label,
  formatDate,
  PageTitle,
  Pairs,
  ref,
  download,
  Help,
} from './kit';

export function Sales() {
  const { s, t, go, staff } = useApp();
  const [term, search] = useState('');
  const items = s.bills.filter((b) =>
    [b.id, b.customer, b.vehicle, b.method, b.nozzle, b.staff]
      .join(' ')
      .toLowerCase()
      .includes(term.toLowerCase()),
  );
  return (
    <>
      <PageTitle title={staff ? t('Sales', 'అమ్మకాలు') : t('My bills', 'నా బిల్లులు')}>
        <button onClick={() => go('requests')}>{t('Requests', 'అభ్యర్థనలు')}</button>
        {staff && (
          <button className="primary" onClick={() => go('sale')}>
            {t('New sale', 'కొత్త బిల్లు')}
          </button>
        )}
      </PageTitle>
      <section className="panel stack">
        <div className="between">
          <input
            type="search"
            value={term}
            onChange={(e) => search(e.target.value)}
            placeholder={t('Search loaded bills or vehicles', 'బిల్లులు లేదా వాహనాలు వెతకండి')}
          />
          <button
            onClick={() =>
              download('bills', [
                [
                  'Bill',
                  'Time',
                  'Customer',
                  'Nozzle',
                  'Vehicle',
                  'Method',
                  'Litres',
                  'Amount INR',
                  'Reversed',
                ],
                ...items.map((b) => [
                  b.id,
                  b.at,
                  b.customer,
                  b.nozzle,
                  b.vehicle,
                  b.method,
                  decimal(b.volume, 3),
                  decimal(b.amount),
                  b.reversed,
                ]),
              ])
            }
          >
            <Download />
            CSV
          </button>
        </div>
        <Bills items={items} />
        {!items.length && term && (
          <button onClick={() => search('')}>{t('Reset search', 'అన్నీ చూడండి')}</button>
        )}
        <More kind="bills" />
      </section>
    </>
  );
}
export function MyQR() {
  const { s, t, run, qr, setQr, busy, go } = useApp();
  const driver = s.role === 'DRIVER';
  async function change(revoke = false) {
    if (
      (revoke || qr || s.requests.some((q) => !q.advance && ['APPROVED', 'PENDING'].includes(q.status))) &&
      !confirm(
        t(
          'Cancel the old QR and its open requests? Advance approvals remain active.',
          'పాత QR, దాని పెండింగ్ అభ్యర్థనలను రద్దు చేయాలా? ముందస్తు అనుమతులు కొనసాగుతాయి.',
        ),
      )
    )
      return;
    const res = await run(revoke ? 'revoke_qr' : 'issue_qr');
    if (res) setQr(String(res.token || ''));
  }
  return (
    <div className="narrow">
      <PageTitle title={driver ? t('My driver QR', 'నా డ్రైవర్ QR') : t('My QR', 'నా QR')} />
      <section className="panel hero stack center">
        <h2>{s.station}</h2>
        {qr ? <QRCodeSVG size={222} marginSize={4} value={qr} /> : <ScanLine size={90} />}
        <h2>{s.name}</h2>
      </section>
      <Help>
        {t(
          'Show this code to the attendant. The customer must approve each fill. A new code replaces the previous one.',
          'సిబ్బందికి ఈ కోడ్ చూపండి. ప్రతి కొనుగోలుకు ఖాతాదారు అనుమతి అవసరం. కొత్త కోడ్‌తో పాతది రద్దవుతుంది.',
        )}
      </Help>
      <div className="stack">
        <button className="primary" disabled={busy} onClick={() => change()}>
          {qr ? t('Replace code', 'కోడ్ మార్చండి') : t('Issue new QR', 'కొత్త QR పొందండి')}
        </button>
        <button disabled={busy} onClick={() => change(true)}>
          {t('Revoke QR', 'QR రద్దు చేయండి')}
        </button>
        <button onClick={() => go('requests')}>{t('My requests', 'నా అభ్యర్థనలు')}</button>
      </div>
    </div>
  );
}
function Scanner({ found }: { found: (v: string) => void }) {
  const { t, demoToken } = useApp();
  const [on, toggle] = useState(false),
    [token, setToken] = useState(''),
    [failed, fail] = useState(false);
  const video = useRef<HTMLVideoElement>(null),
    cb = useRef(found);
  cb.current = found;
  useEffect(() => {
    if (!on) return;
    let active = true,
      stop: (() => void) | undefined;
    async function camera() {
      try {
        const { BrowserQRCodeReader } = await import('@zxing/browser');
        if (!video.current || !active) return;
        const control = await new BrowserQRCodeReader().decodeFromConstraints(
          { audio: false, video: { facingMode: { ideal: 'environment' } } },
          video.current,
          (res, _, controller) => {
            if (res && active) {
              active = false;
              controller.stop();
              toggle(false);
              cb.current(res.getText());
            }
          },
        );
        stop = () => control.stop();
        if (!active) stop();
      } catch {
        if (active) {
          fail(true);
          toggle(false);
        }
      }
    }
    void camera();
    return () => {
      active = false;
      stop?.();
    };
  }, [on]);
  return (
    <div className="panel stack">
      <button
        onClick={() => {
          toggle(!on);
          fail(false);
        }}
      >
        <Camera />
        {on ? t('Stop camera', 'కెమెరా ఆపు') : t('Scan QR with camera', 'కెమెరాతో QR స్కాన్ చేయండి')}
      </button>
      {on && <video ref={video} playsInline muted />}
      {failed && (
        <p className="danger">
          {t('Camera unavailable. Paste a code below.', 'కెమెరా అందుబాటులో లేదు. కోడ్ నమోదు చేయండి.')}
        </p>
      )}
      {demoToken && (
        <button className="primary" onClick={() => found(demoToken)}>
          {t('Use demo driver QR', 'డెమో డ్రైవర్ QR వాడండి')}
        </button>
      )}
      <label>
        {t('QR code from scanner', 'స్కానర్ నుంచి QR కోడ్')}
        <input
          type="password"
          autoComplete="off"
          maxLength={128}
          value={token}
          onChange={(e) => setToken(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Enter') found(token);
          }}
        />
      </label>
      <button disabled={!token} onClick={() => found(token)}>
        {t('Look up account', 'ఖాతా చూడండి')}
      </button>
    </div>
  );
}
const nearer = (a: number, b: number, c: number) =>
  Number((BigInt(a) * BigInt(b) + BigInt(Math.floor(c / 2))) / BigInt(c));
export function Sale() {
  const { s, route, go, busy, run, t, toast, admin } = useApp();
  const q = route.view === 'fill' ? s.requests.find((x) => x.id === route.id) : undefined;
  const own = s.shifts.find((sh) => sh.status === 'OPEN' && sh.mine);
  const products = s.products.filter(
    (p) =>
      (!own || own.nozzle === p.nozzle) &&
      !s.shifts.some((sh) => sh.status === 'OPEN' && !sh.mine && sh.nozzle === p.nozzle),
  );
  const [chosen, choose] = useState(q?.productId ?? products[0]?.id);
  const [method, pay] = useState<Method>(route.view === 'sale' ? 'CASH' : 'CREDIT');
  const [vehicle, plate] = useState(q?.vehicle || ''),
    [reference, referenceSet] = useState('');
  const [typing, focus] = useState(false),
    [amount, set] = useState(''),
    [byVolume, unit] = useState(!!q);
  const [customer, lookup] = useState<Payload | null>(null),
    [token, scan] = useState('');
  const [match, showMatch] = useState<AdvanceMatch | null>(null);
  const [phoneSearch, searchByPhone] = useState(false);
  function resetLookup() {
    showMatch(null);
    lookup(null);
    plate('');
    scan('');
    set('');
  }
  const product = products.find((x) => x.id === chosen),
    credit = method === 'CREDIT',
    requesting = credit && !q,
    collect = route.extra === 'repay';
  const price = q?.rate || product?.rate || 1;
  const value = scaled(amount, byVolume ? 3 : 2) || 0;
  const ml = byVolume ? value : nearer(value, 1000, price),
    charge = byVolume ? nearer(value, price, 1000) : value;
  const max = q?.amount ?? Number.POSITIVE_INFINITY;
  const title = collect
    ? t('Collect payment', 'చెల్లింపు స్వీకరణ')
    : credit
      ? t('Credit sale', 'అరువు అమ్మకం')
      : t('New sale', 'కొత్త బిల్లు');
  async function found(raw: string) {
    const result = await run('lookup', { token: raw.trim() });
    if (!result) return;
    if (collect) {
      // Attendants can see this account's balances only after an authorized scan.
      const principal = Number(result.principal),
        interest = Number(result.interest);
      const due =
        Number.isSafeInteger(principal) && Number.isSafeInteger(interest)
          ? { principal, interest }
          : undefined;
      go('repay', String(result.id), String(result.name), due);
      return;
    }
    lookup(result);
    scan(raw.trim());
    if (Array.isArray(result.advances) && result.advances.length) {
      showMatch({ rows: result.advances, proof: { token: raw.trim() } });
      window.scrollTo(0, 0);
    }
  }
  if (route.view === 'fill' && (!q || q.status !== 'DISPENSING' || !q.mine))
    return <PageTitle title={t('Fill unavailable', 'అందుబాటులో లేదు')} />;
  if (!admin && !own)
    return (
      <>
        <PageTitle title={title} />
        <button className="primary" onClick={() => go('shifts')}>
          {t('Open your shift first', 'ముందు షిఫ్ట్ ప్రారంభించండి')}
        </button>
      </>
    );
  if (collect)
    return (
      <div className="narrow">
        <PageTitle title={title} />
        <Scanner found={found} />
      </div>
    );
  if (requesting && match)
    return (
      <RedeemAdvance
        match={match}
        clear={resetLookup}
        request={customer && token ? () => showMatch(null) : undefined}
      />
    );
  if (!product)
    return (
      <>
        <PageTitle title={title} />
        <div className="panel stack">
          {t('No free nozzle available for this shift.', 'ఈ షిఫ్ట్‌కు ఖాళీ నాజిల్ లేదు.')}
          <button onClick={() => go(admin ? 'stock' : 'shifts')}>{t('View details', 'వివరాలు చూడండి')}</button>
        </div>
      </>
    );
  const digital = !['CREDIT', 'CASH'].includes(method);
  function enter(v: string) {
    if (new RegExp('^\\d{0,9}(?:\\.\\d{0,' + (byVolume ? 3 : 2) + '})?$').test(v)) set(v);
  }
  const over = charge > max || (!requesting && ml > (product.stock ?? 0));
  const registration = vehicleNumber(vehicle, credit);
  const invalidPlate = registration === null && vehicle.length > 0;
  async function submit() {
    if (!product || !value || busy || over || registration === null) return;
    if (requesting) {
      const result = await run('request', {
        token,
        vehicle: registration,
        productId: product.id,
        amount: value,
      });
      if (result) go('request', String(result.id));
      return;
    }
    if (
      !confirm(
        (credit
          ? t('Bill this credit account for ', 'ఖాతాకు బిల్లు ')
          : t('Confirm payment received for ', 'చెల్లింపు అందినట్లు నిర్ధారించండి ')) +
          money(charge) +
          ' · ' +
          litres(ml) +
          '?',
      )
    )
      return;
    const result = await run('sale', {
      vehicle: registration || null,
      productId: product.id,
      nozzle: product.nozzle,
      method,
      reference: reference.trim(),
      volume: ml,
      amount: charge,
      ...(q ? { requestId: q.id } : {}),
    });
    if (result) go('receipt', String(result.id));
  }
  const who = q?.customer || String(customer?.name || ''),
    driver = q?.driver || String(customer?.driver || '');
  return (
    <>
      <PageTitle title={title}>
        {!q && (
          <select
            value={method}
            aria-label={t('Payment method', 'చెల్లింపు పద్ధతి')}
            onChange={(e) => {
              pay(e.target.value as Method);
              unit(false);
              searchByPhone(false);
              resetLookup();
            }}
          >
            {['CASH', 'UPI', 'CARD', 'BANK', 'CREDIT'].map((v) => (
              <option key={v} value={v}>
                {label(t, v)}
              </option>
            ))}
          </select>
        )}
        {q && (
          <span className="pill CASH">
            <BadgeCheck />
            {t('Approved', 'అనుమతి ఉంది')}
          </span>
        )}
      </PageTitle>
      <div
        className={
          'columns sale ' +
          (requesting && customer ? 'verified' : '') +
          (products.length === 1 ? ' assigned' : '')
        }
      >
        <section className="panel stack">
          <div className="between">
            <h2>{t('Purchase details', 'కొనుగోలు వివరాలు')}</h2>
            <span className="pill">
              {product.nozzle} · {label(t, product.name)} · {money(price)}/L
            </span>
          </div>
          {q ? (
            <div className="hero between">
              <div>
                <h3>{t('Customer approved up to', 'గరిష్ఠ అనుమతి')}</h3>
                <strong>{money(q.amount)}</strong>
                <small>
                  {product.nozzle} · {label(t, product.name)} · {money(price)}/L
                </small>
              </div>
              <Pump p={product} />
            </div>
          ) : (
            <label>
              {t('Nozzle', 'నాజిల్')}
              <select
                value={product.id}
                onChange={(e) => {
                  choose(e.target.value);
                  set('');
                }}
              >
                {products.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.nozzle} · {label(t, p.name)} · {money(p.rate)}/L
                  </option>
                ))}
              </select>
            </label>
          )}
          {requesting && !customer ? (
            <>
              <div className="segments">
                <button aria-pressed={!phoneSearch} onClick={() => searchByPhone(false)} disabled={busy}>
                  {t('Scan QR', 'QR స్కాన్')}
                </button>
                <button aria-pressed={phoneSearch} onClick={() => searchByPhone(true)} disabled={busy}>
                  {t('No phone? Use code', 'ఫోన్ లేదా? కోడ్ వాడండి')}
                </button>
              </div>
              {phoneSearch ? (
                <FindAdvance
                  found={(result) => {
                    showMatch(result);
                    window.scrollTo(0, 0);
                  }}
                />
              ) : (
                <Scanner found={found} />
              )}
            </>
          ) : (
            <>
              {credit && (
                <div className="between">
                  <div className="inline">
                    <i className="tile">
                      <Truck />
                    </i>
                    <div>
                      <h3>{who}</h3>
                      <small>{driver || t('Account holder', 'ఖాతాదారు')}</small>
                    </div>
                  </div>
                  {requesting ? (
                    <button aria-label="Scan" onClick={resetLookup}>
                      <ScanLine />
                    </button>
                  ) : (
                    <BadgeCheck />
                  )}
                </div>
              )}
              {q ? (
                <Pairs
                  rows={[
                    [t('Vehicle', 'వాహనం'), q.vehicle],
                    [t('Nozzle', 'నాజిల్'), product.nozzle],
                  ]}
                />
              ) : (
                <div>
                  <label>
                    {t('Vehicle number', 'వాహనం నంబర్')}
                    {!credit && t(' (optional)', ' (ఐచ్ఛికం)')}
                    <input
                      required={credit}
                      placeholder="AP 16 AB 2486"
                      value={vehicle}
                      aria-invalid={invalidPlate}
                      aria-describedby="plate-help"
                      onChange={(e) =>
                        plate(e.target.value.replace(/[a-z]/g, (letter) => letter.toUpperCase()))
                      }
                    />
                  </label>
                  <small id="plate-help" className={invalidPlate ? 'danger' : ''} aria-live="polite">
                    {invalidPlate && t('Invalid vehicle number. ', 'వాహనం నంబర్ సరిగా లేదు. ')}
                    {t(
                      'State or BH format, e.g. AP 16 AB 2486 or 24 BH 1234 AA.',
                      'రాష్ట్రం లేదా BH నంబర్. ఉదాహరణకు AP 16 AB 2486 లేదా 24 BH 1234 AA.',
                    )}
                  </small>
                </div>
              )}
              {digital && (
                <label>
                  {t('Payment reference', 'చెల్లింపు రిఫరెన్స్')}
                  <input
                    required
                    maxLength={100}
                    value={reference}
                    onChange={(e) => referenceSet(e.target.value)}
                  />
                </label>
              )}
              {!requesting && (
                <>
                  <Pairs
                    rows={[
                      [t('Fuel dispensed', 'ఇచ్చిన ఇంధనం'), litres(ml) + ' × ' + money(price)],
                      ...(q
                        ? [
                            [
                              t('Unused amount to release', 'మిగిలిన మొత్తం'),
                              money(Math.max(0, q.amount - charge)),
                            ] as [string, string],
                          ]
                        : []),
                    ]}
                  />
                  <div className="inset">
                    <small>{t('Final charge', 'చివరి మొత్తం')}</small>
                    <strong>{money(charge)}</strong>
                  </div>
                </>
              )}
            </>
          )}
        </section>
        {requesting && !customer && phoneSearch ? (
          <section className="panel stack">
            <h2>{t('Phone-free purchase', 'ఫోన్ లేకుండా కొనుగోలు')}</h2>
            <p>
              {t(
                'The customer must approve in advance. A phone number alone cannot authorize fuel.',
                'ఖాతాదారు ముందే అనుమతించాలి. ఫోన్ నంబర్ ఒక్కటే ఇంధనం ఇవ్వడానికి సరిపోదు.',
              )}
            </p>
          </section>
        ) : (
          <section className="panel stack keypad">
            <div className="between">
              <h2>{requesting ? t('Maximum amount', 'గరిష్ఠ మొత్తం') : t('Fuel dispensed', 'ఇచ్చిన ఇంధనం')}</h2>
              {!requesting && (
                <div className="segments">
                  {[true, false].map((v) => (
                    <button
                      key={String(v)}
                      aria-pressed={byVolume === v}
                      onClick={() => {
                        unit(v);
                        set('');
                      }}
                    >
                      {v ? t('Litres', 'లీటర్లు') : t('Amount', 'మొత్తం')}
                    </button>
                  ))}
                </div>
              )}
            </div>
            <div className="center">
              <div
                className="amount"
                style={{ fontSize: amount.length >= 7 ? 'clamp(22px,6.2vw,37px)' : undefined }}
              >
                {!byVolume && '₹'}
                <input
                  aria-label={byVolume ? 'Litres' : 'Amount'}
                  inputMode="decimal"
                  placeholder="0"
                  onFocus={() => focus(true)}
                  onBlur={() => focus(false)}
                  value={
                    !typing && amount && !amount.includes('.')
                      ? Number(amount).toLocaleString('en-IN')
                      : amount
                  }
                  onChange={(e) => enter(e.target.value.replaceAll(',', ''))}
                  style={{
                    width:
                      Math.max(1, amount.length) * 0.63 +
                      (!typing && !amount.includes('.') && amount.length > 3 ? 0.46 : 0) +
                      'em',
                  }}
                />
                {byVolume && ' L'}
              </div>
              {q
                ? t('Maximum ', 'గరిష్ఠం ') + litres(Math.floor((max * 1000) / price))
                : litres(ml) + ' · ' + money(price) + '/L'}
            </div>
            {!byVolume && (
              <div className="presets">
                {[500, 1000, 2000, 5000].map((n) => (
                  <button aria-pressed={value === n * 100} key={n} onClick={() => set('' + n)}>
                    {money(n * 100)}
                  </button>
                ))}
              </div>
            )}
            <div className="keys">
              {'123456789.0x'.split('').map((v) => (
                <button
                  key={v}
                  aria-label={v === 'x' ? t('Delete', 'తొలగించు') : v}
                  onClick={() => enter(v === 'x' ? amount.slice(0, -1) : amount + v)}
                >
                  {v === 'x' ? <Delete /> : v}
                </button>
              ))}
            </div>
            {over && (
              <div className="warning">
                {t('Check the stock and approved limit.', 'నిల్వ, అనుమతి పరిమితి తనిఖీ చేయండి.')}
              </div>
            )}
            <button
              className="primary"
              disabled={
                busy ||
                !value ||
                !ml ||
                !charge ||
                over ||
                registration === null ||
                (requesting && !token) ||
                (digital && !reference.trim())
              }
              onClick={submit}
            >
              {requesting ? (
                <>
                  <Send />
                  {t('Request approval', 'అనుమతి కోరండి')}
                </>
              ) : (
                <>
                  <ReceiptText />
                  {t('Create bill for ', 'బిల్లు చేయండి ')}
                  {money(charge)}
                </>
              )}
            </button>
          </section>
        )}
      </div>
    </>
  );
}

export function Requests({ compact = false }: { compact?: boolean }) {
  const { s, t, go, refresh, lang } = useApp();
  const rows = s.requests.slice(0, compact ? 4 : undefined);
  return (
    <section className="panel stack">
      <div className="between">
        <h2>{t('Fuel requests', 'ఇంధన అభ్యర్థనలు')}</h2>
        <button onClick={refresh} aria-label={t('Refresh', 'రిఫ్రెష్')}>
          <RefreshCw />
        </button>
      </div>
      {!compact && s.role === 'CUSTOMER' && (
        <button className="primary" onClick={() => go('advance')}>
          <ShieldCheck />
          {t('Approve in advance', 'ముందే అనుమతించండి')}
        </button>
      )}
      {!rows.length && <Empty />}
      {rows.map((q) => (
        <button key={q.id} className="record" onClick={() => go('request', q.id)}>
          <div>
            <b>{q.vehicle}</b>
            <small>
              {q.advance && t('Advance · ', 'ముందస్తు · ')}
              {q.driver || q.customer} · {formatDate(q.at, lang, s.timeZone)}
            </small>
          </div>
          <div>
            {money(q.amount)}
            <small>{label(t, q.status)}</small>
          </div>
          <ChevronRight />
        </button>
      ))}
      {compact && <Link onClick={() => go('requests')}>{t('All requests', 'అన్ని అభ్యర్థనలు')}</Link>}
    </section>
  );
}
export function RequestDetail() {
  const { s, t, route, run, go, admin, staff, refresh, busy } = useApp(),
    q = s.requests.find((v) => v.id === route.id);
  const [now, tick] = useState(Date.now);
  useEffect(() => {
    const id = setInterval(() => tick(Date.now()), 1000);
    return () => clearInterval(id);
  }, []);
  const p = s.products.find((v) => v.id === q?.productId);
  if (!q || !p) return <PageTitle title={t('Request unavailable', 'అభ్యర్థన అందుబాటులో లేదు')} />;
  const deadline = approvalDeadline(q);
  const seconds = Math.max(0, Math.ceil((deadline - now) / 1000));
  const status = seconds > 0 ? q.status : 'EXPIRED';
  const active = ['PENDING', 'APPROVED', 'DISPENSING'].includes(status);
  const customer = s.role === 'CUSTOMER',
    canDecide = customer && !q.advance && q.status === 'PENDING' && active;
  async function decide(approve: boolean) {
    if (!q || busy) return;
    const result = await run('decide', { id: q.id, approve });
    if (result) go('home');
  }
  const bill = s.bills.find((b) => b.requestId === q.id);
  return (
    <div className="narrow stack approval">
      <PageTitle
        title={q.advance ? t('Advance approval', 'ముందస్తు అనుమతి') : t('Fuel approval', 'ఇంధన అనుమతి')}
      >
        {Number.isFinite(seconds) && seconds > 0 && (
          <span className="pill alert">
            <Timer />
            {String(Math.floor(seconds / 60)).padStart(2, '0')}:{String(seconds % 60).padStart(2, '0')}
          </span>
        )}
      </PageTitle>
      <div className="hero between">
        <div>
          <h3>{t('Maximum charge', 'గరిష్ఠ మొత్తం')}</h3>
          <strong>{money(q.amount)}</strong>
          <div>{q.customer}</div>
        </div>
        <Pump p={p} />
      </div>
      <section className="panel">
        <Pairs
          rows={[
            [t('Driver', 'డ్రైవర్'), q.driver || q.customer],
            [t('Vehicle', 'వాహనం'), q.vehicle],
            [t('Station', 'బంక్'), s.station],
            [t('Fuel', 'ఇంధనం'), label(t, p.name) + ' · ' + money(q.rate) + '/L'],
            [t('Status', 'స్థితి'), label(t, status)],
            ...(customer
              ? [[t('Available now', 'అందుబాటులో ఉంది'), money(s.customers[0]?.available)] as [string, string]]
              : []),
          ]}
        />
      </section>
      {canDecide ? (
        <>
          <p className="note">
            <ShieldCheck />
            {t(
              'Valid for one fill. You’ll only be billed for the fuel dispensed.',
              'ఈ అనుమతి ఒక్కసారికే. పోసిన ఇంధనానికి మాత్రమే బిల్లు వస్తుంది.',
            )}
          </p>
          <button className="primary" disabled={busy} onClick={() => decide(true)}>
            <Check />
            {t('Approve ', 'అనుమతించు ')}
            {money(q.amount)}
          </button>
          <button className="text danger" disabled={busy} onClick={() => decide(false)}>
            {t('Decline request', 'తిరస్కరించు')}
          </button>
        </>
      ) : (
        <>
          {q.advance && status === 'APPROVED' && (
            <>
              <Help>
                {t(
                  'Show the assigned QR or use the one-time fuel code with the customer phone number before dispensing.',
                  'ఇంధనం ఇచ్చే ముందు సరైన QR చూపండి లేదా ఖాతాదారు ఫోన్ నంబర్‌తో ఒక్కసారి వాడే కోడ్ నమోదు చేయండి.',
                )}
              </Help>
              {customer && (
                <button
                  className="danger"
                  disabled={busy}
                  onClick={async () => {
                    if (
                      confirm(
                        t(
                          'Cancel this advance approval and release the reserved credit?',
                          'ముందస్తు అనుమతిని రద్దు చేసి రిజర్వు మొత్తాన్ని విడుదల చేయాలా?',
                        ),
                      ) &&
                      (await run('cancel_advance', { id: q.id }))
                    )
                      go('home');
                  }}
                >
                  {t('Cancel advance approval', 'ముందస్తు అనుమతి రద్దు చేయండి')}
                </button>
              )}
              {staff && (
                <button className="primary" onClick={() => go('scan')}>
                  {t('Check QR or fuel code', 'QR లేదా కోడ్ తనిఖీ చేయండి')}
                </button>
              )}
              {!staff && (!customer || !q.driverId) && (
                <button onClick={() => go('qr')}>{t('Show my QR', 'నా QR చూపండి')}</button>
              )}
            </>
          )}
          {!q.advance && q.mine && staff && active && q.status === 'APPROVED' && (
            <button
              className="primary"
              disabled={busy}
              onClick={async () => {
                if (await run('start_fill', { id: q.id })) go('fill', q.id);
              }}
            >
              {t('Start dispensing', 'ఇంధనం ఇవ్వడం ప్రారంభించండి')}
            </button>
          )}
          {staff && q.mine && q.status === 'DISPENSING' && (
            <button className="primary" onClick={() => go('fill', q.id)}>
              {t('Enter fuel', 'ఇంధనం నమోదు')}
            </button>
          )}
          {bill && <button onClick={() => go('receipt', bill.id)}>{t('View receipt', 'రసీదు చూడండి')}</button>}
          {admin && active && (!q.advance || status === 'DISPENSING') && (
            <button
              className="danger"
              disabled={busy}
              onClick={() => {
                const reason = prompt(
                  t(
                    'Confirm no fuel is unaccounted for. Give a reason for cancellation.',
                    'ఇంధన లెక్కను తనిఖీ చేసి రద్దు కారణం ఇవ్వండి.',
                  ),
                );
                if (reason) void run('cancel_fill', { id: q.id, label: reason });
              }}
            >
              {t('Cancel request', 'రద్దు చేయండి')}
            </button>
          )}
          <button onClick={refresh}>
            <RefreshCw />
            {t('Refresh', 'రిఫ్రెష్')}
          </button>
        </>
      )}
    </div>
  );
}
export function Receipt() {
  const { s, t, route, lang, go } = useApp(),
    b = s.bills.find((b) => b.id === route.id),
    e = s.entries.find((e) => e.id === route.id && e.kind === 'REPAYMENT');
  if (!b && !e) return <PageTitle title={t('Receipt unavailable', 'రసీదు అందుబాటులో లేదు')} />;
  const item = b || e!,
    p = s.products.find((p) => p.id === item.productId),
    driver = s.drivers.find((d) => d.id === b?.driverId);
  const c = s.customers.find((c) => c.id === item.customerId);
  return (
    <div className="narrow stack receipt">
      <PageTitle title={b ? t('Fuel receipt', 'ఇంధన రసీదు') : t('Payment receipt', 'చెల్లింపు రసీదు')} />
      <section className="panel stack">
        <div className="center">
          <BadgeCheck size={38} />
          <h3>{b?.customer || e?.label || t('Walk-in', 'సాధారణ విక్రయం')}</h3>
          <strong>{money(item.amount)}</strong>
          {item.reversed && <b className="danger">{t('Reversed', 'రద్దు')}</b>}
          <small>
            {new Date(item.at).toLocaleString(lang === 'te' ? 'te-IN' : 'en-IN', { timeZone: s.timeZone })}
          </small>
        </div>
        <Pairs
          rows={[
            [t('Station', 'స్టేషన్'), s.station],
            [t('Receipt', 'రసీదు'), item.id],
            [t('Payment', 'చెల్లింపు'), label(t, item.method)],
          ]}
        />
        {b ? (
          <Pairs
            rows={[
              [t('Vehicle', 'వాహనం'), b.vehicle],
              [t('Driver', 'డ్రైవర్'), driver?.name],
              [label(t, p?.name), litres(b.volume) + ' × ' + money(b.rate) + '/L'],
              [t('Nozzle', 'నాజిల్'), b.nozzle],
            ]}
          />
        ) : (
          <Pairs
            rows={[
              [t('Principal', 'అసలు'), money(e!.principal || 0)],
              [t('Interest', 'వడ్డీ'), money(e!.interest || 0)],
            ]}
          />
        )}
        {b?.approvedAmount && (
          <Pairs
            rows={[
              [t('Approved limit', 'అనుమతి పరిమితి'), money(b.approvedAmount)],
              [t('Unused limit released', 'విడుదల చేసిన మిగులు'), money(b.approvedAmount - b.amount)],
            ]}
          />
        )}
        {c && <Pairs rows={[[t('Available credit now', 'అందుబాటులో ఉన్న పరిమితి'), money(c.available)]]} />}
      </section>
      <button className="primary" onClick={() => window.print()}>
        <Printer />
        {t('Print or save PDF', 'ప్రింట్ లేదా PDF')}
      </button>
      <button onClick={() => go('home')}>{t('Done', 'పూర్తయింది')}</button>
    </div>
  );
}
