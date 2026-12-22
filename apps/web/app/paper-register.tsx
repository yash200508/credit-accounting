import { useState, useEffect } from 'react';
import { BookOpen, Download, Plus, Trash2 } from 'lucide-react';
import { dateKey, Empty, PageTitle, Pairs, useApp } from './kit';
import { money } from './data';
import {
  blank,
  loadBook,
  newProfile,
  normalize,
  preview,
  sample,
  type Book,
  type Review,
  type Row,
} from './paper';
import { ScanReader, saveFile } from './scan-reader';

export function PaperRegister() {
  const { s, owner } = useApp();
  return owner ? <BookForm key={s.stationId + '/' + s.userId} /> : <Empty />;
}
function BookForm() {
  const { s, t, client, run, busy } = useApp();
  const today = dateKey(Date.now(), s.timeZone);
  const [book, set] = useState(() => blank(today)),
    [dirty, mark] = useState(false),
    [issue, warn] = useState(''),
    [review, show] = useState<Review>();
  const [selected, select] = useState(0),
    [name, sign] = useState(''),
    [demo, practice] = useState(false);
  const [page, choose] = useState(0);
  const saved = s.bookOpening;
  const practiceOnly = !client || process.env.NEXT_PUBLIC_TEST_EMAIL_ONLY === '1' || demo;
  const line = book.accounts[selected];
  const perPage = 20;
  const group = page === 0 ? book.pumps : page === 1 ? book.suppliers : book.archive;
  useEffect(() => {
    if (!dirty) return;
    const leave = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener('beforeunload', leave);
    return () => window.removeEventListener('beforeunload', leave);
  }, [dirty]);
  function reset(next: Book, test = false) {
    show(undefined);
    warn('');
    sign('');
    set(next);
    select(0);
    practice(test);
    mark(false);
  }
  function edit(fn: () => void) {
    fn();
    set({ ...book });
    mark(true);
    warn('');
    show(undefined);
    sign('');
  }
  function error(e: unknown) {
    const key = e instanceof Error ? e.message : '';
    const issues: Record<string, string> = {
      REPEATED_LINE: t(
        'Two entries share a date, type and reference. Check the original page and line number.',
        'రెండు నమోదుల తేదీ, రకం, వివరాలు ఒకేలా ఉన్నాయి. పుస్తకంలో పేజీ, వరుస సంఖ్య చూడండి.',
      ),
      DUPLICATE: t(
        'Repeated account, phone, supplier or nozzle. Merge duplicate pages first.',
        'ఖాతా, ఫోన్, సరఫరాదారు లేదా నాజిల్ మళ్లీ వచ్చింది. తనిఖీ చేయండి.',
      ),
      DOUBLE: t(
        'Calculated interest already includes interest charges. Remove manual charges or choose written interest.',
        'లెక్కించిన వడ్డీతో పాటు పుస్తక వడ్డీని మళ్లీ కలపకండి.',
      ),
      OVERPAYMENT: t(
        'A payment exceeds the balance on that day. Check the split between principal and interest.',
        'ఆ రోజు బకాయి కంటే చెల్లింపు ఎక్కువ. అసలు, వడ్డీని తనిఖీ చేయండి.',
      ),
      DAY: t(
        'Use valid dates before the first business day. Enter each customer’s rows in date order.',
        'మొదటి రోజు ముందు తేదీలను క్రమంలో నమోదు చేయండి.',
      ),
      AMOUNT: t(
        'Check the amounts, rates and days. Use two decimals for rupees and three for litres.',
        'రూపాయలకు రెండు, లీటర్లకు మూడు దశాంశాలు వాడండి.',
      ),
      PUMP: t('Check pump price, capacity and litres.', 'ధర, సామర్థ్యం, నిల్వ చూడండి.'),
      SIZE: t(
        'File exceeds the review limit. Keep this draft for an assisted import.',
        'ఫైల్ పరిమాణం ఎక్కువ. ఈ ముసాయిదా భద్రపరచండి.',
      ),
    };
    warn(
      issues[key] ||
        t(
          'Check the file, missing references, phone numbers and entries before reviewing again.',
          'ఫైల్, పుస్తకం వివరాలు, ఫోన్ నంబర్లు, నమోదులు తనిఖీ చేయండి.',
        ),
    );
  }
  function download(data: unknown, tag: string) {
    saveFile(
      'bunkwise-' + tag + '-' + today + '.json',
      new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }),
    );
  }
  const field = (r: Row, k: string, label: string, type: 'text' | 'amount' | 'date' | 'tel' = 'amount') => (
    <label>
      {label}
      <input
        value={r[k] ?? ''}
        type={type === 'amount' ? 'text' : type}
        inputMode={type === 'amount' ? 'decimal' : undefined}
        onChange={(e) =>
          edit(() => {
            r[k] = e.target.value;
          })
        }
      />
    </label>
  );
  const ref = t('Book and page', 'పుస్తకం, పేజీ');
  const labels: Record<string, string> = {
    CREDIT: t('Credit purchase', 'అరువు కొనుగోలు'),
    PAYMENT: t('Principal paid', 'అసలు చెల్లింపు'),
    INTEREST: t('Written interest', 'పుస్తకంలోని వడ్డీ'),
    INTEREST_PAYMENT: t('Interest paid', 'వడ్డీ చెల్లింపు'),
    RATE: t('Change annual rate', 'వార్షిక శాతం మార్పు'),
    SALE: t('Sale', 'అమ్మకం'),
    DELIVERY: t('Fuel delivery', 'ఇంధన కొనుగోలు'),
    EXPENSE: t('Expense', 'ఖర్చు'),
    SUPPLIER_PAYMENT: t('Supplier payment', 'సరఫరాదారు చెల్లింపు'),
    OTHER: t('Other', 'ఇతర'),
  };
  const remove = (rows: unknown[], i: number) => (
    <button
      aria-label={t('Remove row', 'వరుస తొలగించు') + ' ' + (i + 1)}
      onClick={() => {
        if (confirm(t('Remove this draft row?', 'ముసాయిదా వరుస తొలగించాలా?')))
          edit(() => {
            rows.splice(i, 1);
          });
      }}
    >
      <Trash2 />
    </button>
  );
  const movement = (r: Row, isArchive = false) => (
    <>
      {field(r, 'day', t('Entry date', 'నమోదు తేదీ'), 'date')}
      <label>
        {t('Entry type', 'నమోదు రకం')}
        <select
          value={r.kind}
          onChange={(e) =>
            edit(() => {
              r.kind = e.target.value;
            })
          }
        >
          {(isArchive
            ? ['SALE', 'DELIVERY', 'EXPENSE', 'SUPPLIER_PAYMENT', 'OTHER']
            : ['CREDIT', 'PAYMENT', 'INTEREST', 'INTEREST_PAYMENT', 'RATE']
          ).map((k) => (
            <option key={k} value={k}>
              {labels[k]}
            </option>
          ))}
        </select>
      </label>
      {field(r, 'paise', r.kind === 'RATE' ? t('New rate %', 'కొత్త శాతం') : t('Amount ₹', 'మొత్తం ₹'))}
      {field(r, 'ref', t('Reference or page', 'వివరం లేదా పేజీ'), 'text')}
    </>
  );
  async function check() {
    show(undefined);
    warn('');
    sign('');
    try {
      const input = normalize(book);
      const local = preview(input);
      if (practiceOnly || !local.matched) {
        show(local);
        return;
      }
      if (input.cutover !== today) throw Error('DAY');
      const result = (await run('paper_review', { book: input })) as Review | null;
      if (!result) return;
      if (
        !result.checks ||
        result.checks.length !== local.checks.length ||
        result.checks.some(
          (v, i) => v.principal !== local.checks[i].principal || v.interest !== local.checks[i].interest,
        )
      )
        throw Error('MISMATCH');
      show(result);
    } catch (e) {
      error(e);
    }
  }
  async function post() {
    if (practiceOnly || !review?.review || !review.matched || name !== s.station) return;
    if (
      !confirm(
        t(
          'Post these opening books once? The original archive will become read-only.',
          'ప్రారంభ లెక్కలు నమోదు చేయాలా? పాత నమోదులను తర్వాత మార్చలేరు.',
        ),
      )
    )
      return;
    const done = await run('paper_commit', { book: normalize(book), review: review.review, confirm: name });
    if (done?.posted) reset(blank(today));
  }
  const [start, jump] = useState(0);
  const [offset, move] = useState(0);
  const pager = (total: number, index: number, fn: (x: number) => void) =>
    total > perPage && (
      <div className="between">
        <button disabled={!index} onClick={() => fn(index - perPage)}>
          ←
        </button>
        <b>
          {index + 1}–{Math.min(total, index + perPage)} / {total}
        </b>
        <button disabled={index + perPage >= total} onClick={() => fn(index + perPage)}>
          →
        </button>
      </div>
    );
  const groupNames = [
    t('Fuel and meters', 'ఇంధనం, మీటర్లు'),
    t('Supplier dues', 'సరఫరాదారుల బకాయి'),
    t('Past day book', 'పాత దినచర్య పుస్తకం'),
  ];
  const current = line?.profile;
  const okToReplace = () => !dirty || confirm(t('Replace the current draft?', 'ముసాయిదాను మార్చాలా?'));
  return (
    <>
      <PageTitle title={t('Paper books', 'పాత ఖాతా పుస్తకాలు')} />
      <div className="paper-layout">
        <div className="stack paper-aside">
          <ScanReader />
          {!saved && (
            <section className="stack panel">
              <h2>{t('Work in stages', 'దశల వారీగా')}</h2>
              <small>
                {t(
                  'Save a private draft before leaving. This file contains customer details. Keep it on a trusted device.',
                  'బయటకు వెళ్లే ముందు ముసాయిదా భద్రపరచండి. ఇందులో ఖాతాదారు వివరాలు ఉంటాయి.',
                )}
              </small>
              <button
                onClick={() => {
                  download({ format: 'bunkwise-paper-draft-v1', book, practice: demo }, 'draft');
                  mark(false);
                }}
              >
                <Download />
                {t('Save draft', 'ముసాయిదా భద్రపరచు')}
              </button>
              <label>
                {t('Open draft or register JSON', 'ముసాయిదా లేదా JSON తెరవండి')}
                <input
                  type="file"
                  accept=".json"
                  disabled={busy}
                  onChange={async (e) => {
                    const file = e.target.files?.[0];
                    e.target.value = '';
                    if (!file || !okToReplace()) return;
                    try {
                      if (file.size > 10000000) throw Error('SIZE');
                      const data = JSON.parse(await file.text());
                      reset(loadBook(data), data.practice === true);
                      jump(0);
                      move(0);
                    } catch (e) {
                      error(e);
                    }
                  }}
                />
              </label>
              <button
                onClick={() => {
                  if (okToReplace()) {
                    reset(sample(today), true);
                    jump(0);
                    move(0);
                  }
                }}
              >
                {t('Try a sample book', 'నమూనా పుస్తకం చూడండి')}
              </button>
              <button
                onClick={() => {
                  if (okToReplace()) {
                    reset(blank(today));
                    jump(0);
                    move(0);
                  }
                }}
              >
                {t('New blank draft', 'కొత్త ముసాయిదా')}
              </button>
            </section>
          )}
        </div>
        <div className="stack">
          {saved ? (
            <section className="panel stack">
              <h2>
                {t('Opening books posted', 'ప్రారంభ పుస్తకాలు నమోదయ్యాయి')} · {saved.day}
              </h2>
              <Pairs
                rows={[
                  [ref, saved.bookRef],
                  [t('Customers', 'ఖాతాదారులు'), saved.accounts],
                  [t('Old records', 'పాత నమోదులు'), saved.count],
                  [t('Principal', 'అసలు'), money(saved.principal)],
                  [t('Interest', 'వడ్డీ'), money(saved.interest)],
                  [t('Cash', 'నగదు'), money(saved.cash)],
                  [t('Bank', 'బ్యాంకు'), money(saved.bank)],
                  [t('Stock at cost', 'నిల్వ విలువ'), money(saved.stockCost)],
                  [groupNames[1], money(saved.due)],
                ]}
              />
              <button
                onClick={async () => {
                  const result = await run('paper_archive');
                  if (result?.book) download(result.book, 'register');
                }}
              >
                <Download />
                {t('Download original register', 'అసలు పుస్తకం డౌన్‌లోడ్')}
              </button>
            </section>
          ) : (
            <>
              {practiceOnly && (
                <div className="inset" role="status">
                  {t(
                    'Practice only · Use sample records here. Posting is disabled.',
                    'నమూనా రికార్డులు మాత్రమే వాడండి. ఖాతాల్లో నమోదు నిలిపివేశాం.',
                  )}
                </div>
              )}
              <fieldset disabled={busy} className="paper-edit stack">
                <section className="panel stack">
                  <h2>
                    <BookOpen size={18} /> {t('Opening balances', 'ప్రారంభ బకాయిలు')}
                  </h2>
                  <small>
                    {t(
                      'Close the paper books the evening before starting. Enter cash and bank balances after the last handwritten entry.',
                      'ముందు రోజు సాయంత్రం పాత పుస్తకం ముగించండి. చివరి నమోదు తర్వాత నగదు, బ్యాంకు నిల్వలు ఇవ్వండి.',
                    )}
                  </small>
                  <div className="paper-fields">
                    {field(book.cover, 'bookRef', ref, 'text')}
                    {field(book.cover, 'cutover', t('First day in app', 'యాప్‌లో మొదటి రోజు'), 'date')}
                    {field(book.cover, 'cashPaise', t('Cash on hand ₹', 'నగదు ₹'))}
                    {field(book.cover, 'bankPaise', t('Bank balance ₹', 'బ్యాంకు నిల్వ ₹'))}
                  </div>
                </section>
                <section className="panel stack">
                  <div className="between">
                    <h2>
                      {t('Customers', 'ఖాతాదారులు')} · {book.accounts.length}
                    </h2>
                    <button
                      onClick={() =>
                        edit(() => {
                          select(book.accounts.length);
                          jump(0);
                          book.accounts.push(
                            newProfile(
                              1 + Math.max(0, ...book.accounts.map((a) => Number(a.profile.legacyId) || 0)),
                            ),
                          );
                        })
                      }
                    >
                      <Plus />
                      {t('Add customer', 'ఖాతాదారుని జోడించు')}
                    </button>
                  </div>
                  {line && current && (
                    <>
                      <label>
                        {t('Select a page', 'పేజీ ఎంచుకోండి')}
                        <select
                          value={selected}
                          onChange={(e) => {
                            select(Number(e.target.value));
                            jump(0);
                          }}
                        >
                          {book.accounts.map((a, i) => (
                            <option key={i} value={i}>
                              {a.profile.legacyId} · {a.profile.name || ref}
                            </option>
                          ))}
                        </select>
                      </label>
                      <div className="paper-fields">
                        {field(current, 'legacyId', t('Old account no.', 'పాత ఖాతా సంఖ్య'))}
                        {field(current, 'bookRef', ref, 'text')}
                        {field(current, 'name', t('Customer name', 'ఖాతాదారు పేరు'), 'text')}
                        {field(current, 'phone', t('Mobile if known', 'ఫోన్ తెలిస్తే'), 'tel')}
                        {field(current, 'limitPaise', t('New credit limit ₹', 'కొత్త పరిమితి ₹'))}
                        {field(current, 'dueDays', t('Payment days', 'చెల్లింపు రోజులు'))}
                        <label>
                          {t('Past interest', 'పాత వడ్డీ')}
                          <select
                            value={current.mode}
                            onChange={(e) =>
                              edit(() => {
                                current.mode = e.target.value;
                              })
                            }
                          >
                            <option value="recorded">{t('As written in the book', 'పుస్తకంలో ఉన్నట్లే')}</option>
                            <option value="calculate">
                              {t('Calculate daily simple interest', 'రోజువారీ సాధారణ వడ్డీ')}
                            </option>
                          </select>
                        </label>
                        {field(current, 'rateBps', t('Annual interest %', 'వార్షిక వడ్డీ %'))}
                        {field(current, 'graceDays', t('Grace days', 'మినహాయింపు రోజులు'))}
                      </div>
                      <small>
                        {current.mode === 'calculate'
                          ? t(
                              'Daily closing principal × annual rate ÷ 365 after grace. Enter rate changes by date. No extra written charges.',
                              'మినహాయింపు తర్వాత రోజువారీ అసలు × వార్షిక శాతం ÷ 365. తేదీ ప్రకారం శాతం మార్చండి. పుస్తక వడ్డీ జోడించకండి.',
                            )
                          : t(
                              'Copy the interest charges exactly as recorded. Use the annual rate for new days.',
                              'పాత వడ్డీని పుస్తకంలో ఉన్నట్లే ఇవ్వండి. కొత్త రోజులకు వార్షిక శాతం వాడతాం.',
                            )}
                      </small>
                      <h3>
                        {t('Dated transactions', 'తేదీ వారీ లావాదేవీలు')} · {line.history.length}
                      </h3>
                      <small>
                        {t(
                          'Enter the oldest first. Split a repayment into principal and interest rows with the same reference.',
                          'పాత తేదీతో మొదలుపెట్టండి. అసలు, వడ్డీ చెల్లింపులకు ఒకే రిఫరెన్స్‌తో విడిగా వరుసలు ఇవ్వండి.',
                        )}
                      </small>
                      {line.history.slice(start, start + perPage).map((r, i) => (
                        <div className="inset paper-fields" key={i}>
                          {movement(r)}
                          {remove(line.history, i + start)}
                        </div>
                      ))}
                      {pager(line.history.length, start, jump)}
                      <button
                        onClick={() =>
                          edit(() => {
                            jump(Math.floor(line.history.length / perPage) * perPage);
                            line.history.push({
                              kind: 'CREDIT',
                              day: line.history.at(-1)?.day || '',
                              paise: '',
                              ref: '',
                            });
                          })
                        }
                      >
                        <Plus />
                        {t('Add old transaction', 'పాత లావాదేవీ జోడించు')}
                      </button>
                      <div className="paper-fields">
                        {field(current, 'principalPaise', t('Paper principal due ₹', 'పుస్తకం అసలు బకాయి ₹'))}
                        {field(current, 'interestPaise', t('Paper interest due ₹', 'పుస్తకం వడ్డీ బకాయి ₹'))}
                      </div>
                      <button
                        onClick={() => {
                          if (confirm(t('Remove this customer and their draft rows?', 'ఈ ముసాయిదా ఖాతా తీసివేయాలా?')))
                            edit(() => {
                              book.accounts.splice(selected, 1);
                              select(0);
                              jump(0);
                            });
                        }}
                      >
                        {t('Remove draft customer', 'ముసాయిదా ఖాతా తీసివేయి')}
                      </button>
                    </>
                  )}
                </section>
                <section className="panel stack">
                  <label>
                    {t('Station books', 'స్టేషన్ పుస్తకాలు')}
                    <select
                      value={page}
                      onChange={(e) => {
                        choose(Number(e.target.value));
                        move(0);
                      }}
                    >
                      {groupNames.map((n, i) => (
                        <option value={i} key={n}>
                          {n} · {[book.pumps, book.suppliers, book.archive][i].length}
                        </option>
                      ))}
                    </select>
                  </label>
                  <small>
                    {
                      [
                        t(
                          'Enter actual stock, total cost and the first shift opening meter per nozzle. Count shared stock once.',
                          'ప్రతి నాజిల్ నిల్వ, మొత్తం కొనుగోలు ధర, ప్రారంభ మీటర్ ఇవ్వండి. ఒకే నిల్వ రెండుసార్లు ఇవ్వకండి.',
                        ),
                        t(
                          'Enter the balance still payable to each supplier.',
                          'ప్రతి సరఫరాదారుకు ఇంకా ఇవ్వాల్సిన బకాయి రాయండి.',
                        ),
                        t(
                          'Keep past sales, deliveries and expenses for reference. They never change today’s stock or sales.',
                          'పాత అమ్మకాలు, కొనుగోళ్లు, ఖర్చులు సమాచారం కోసం. ఇవి నేటి అమ్మకాలు, నిల్వ మార్చవు.',
                        ),
                      ][page]
                    }
                  </small>
                  {group.slice(offset, offset + perPage).map((r, i) => (
                    <div key={i} className="inset paper-fields">
                      {page === 0 ? (
                        <>
                          {field(r, 'nozzle', t('Nozzle', 'నాజిల్'), 'text')}
                          {field(r, 'name', t('Fuel', 'ఇంధనం'), 'text')}
                          {field(r, 'ratePaise', t('Price ₹/L', 'లీటర్ ధర ₹'))}
                          {field(r, 'meterMl', t('Meter L', 'మీటర్ లీ'))}
                          {field(r, 'stockMl', t('Opening stock L', 'ప్రారంభ నిల్వ లీ'))}
                          {field(r, 'capacityMl', t('Capacity L', 'సామర్థ్యం లీ'))}
                          {field(r, 'costPaise', t('Total stock cost ₹', 'నిల్వ మొత్తం ఖరీదు ₹'))}
                        </>
                      ) : page === 1 ? (
                        <>
                          {field(r, 'name', t('Supplier', 'సరఫరాదారు'), 'text')}
                          {field(r, 'paise', t('Outstanding ₹', 'బకాయి ₹'))}
                          {field(r, 'ref', ref, 'text')}
                        </>
                      ) : (
                        movement(r, true)
                      )}
                      {remove(group, i + offset)}
                    </div>
                  ))}
                  {pager(group.length, offset, move)}
                  <button
                    onClick={() =>
                      edit(() => {
                        move(Math.floor(group.length / perPage) * perPage);
                        group.push(page === 2 ? { kind: 'SALE' } : {});
                      })
                    }
                  >
                    <Plus />
                    {t('Add row', 'వరుస జోడించు')}
                  </button>
                </section>
              </fieldset>
              <section className="panel stack">
                <h2>{t('Reconcile the books', 'లెక్కలు సరిపోల్చండి')}</h2>
                <small>
                  {t(
                    'Review before posting. Only an empty station can accept the opening balances.',
                    'నమోదు ముందు సరిపోల్చండి. ఖాళీ స్టేషన్‌లోనే ప్రారంభ లెక్కలు నమోదు చేయవచ్చు.',
                  )}
                </small>
                <button className="primary" onClick={check} disabled={busy}>
                  {t('Review opening balances', 'ప్రారంభ బకాయిలు చూడండి')}
                </button>
                {issue && (
                  <p className="danger" role="alert">
                    {issue}
                  </p>
                )}
                {review && (
                  <>
                    <Pairs
                      rows={[
                        [t('Principal', 'అసలు'), money(review.checks.reduce((v, c) => v + c.principal, 0))],
                        [t('Interest', 'వడ్డీ'), money(review.checks.reduce((v, c) => v + c.interest, 0))],
                        [
                          t('Cash / bank', 'నగదు / బ్యాంకు'),
                          money(normalize(book).cashPaise) + ' / ' + money(normalize(book).bankPaise),
                        ],
                        [
                          t('Stock cost', 'నిల్వ విలువ'),
                          money(normalize(book).pumps.reduce((v, p) => v + p.costPaise, 0)),
                        ],
                        [groupNames[1], money(normalize(book).suppliers.reduce((v, p) => v + p.paise, 0))],
                      ]}
                    />
                    {review.checks.map((c, i) => (
                      <button
                        key={c.legacyId}
                        className="between"
                        onClick={() => {
                          select(i);
                          jump(0);
                        }}
                      >
                        <span>
                          {book.accounts[i].profile.name} · {money(c.principal)} + {money(c.interest)}
                        </span>
                        <b className={c.matched ? '' : 'danger'}>
                          {c.matched
                            ? t('Matched', 'సరిపోయింది')
                            : t('Check balance or limit', 'బకాయి లేదా పరిమితి చూడండి')}
                        </b>
                      </button>
                    ))}
                    {review.existing && (
                      <p role="alert">
                        {t(
                          'This station already has entries. Posting is disabled.',
                          'ఇక్కడ నమోదులు ఉన్నాయి. మళ్లీ నమోదు చేయలేరు.',
                        )}
                      </p>
                    )}
                    {review.matched && !practiceOnly && review.review && (
                      <>
                        <label>
                          {t('Type the station name to confirm', 'నిర్ధారణకు స్టేషన్ పేరు ఇవ్వండి')} · {s.station}
                          <input value={name} onChange={(e) => sign(e.target.value)} />
                        </label>
                        <button className="primary" disabled={busy || name !== s.station} onClick={post}>
                          {t('Post opening books', 'ప్రారంభ పుస్తకాలు నమోదు చేయండి')}
                        </button>
                      </>
                    )}
                  </>
                )}
              </section>
            </>
          )}
        </div>
      </div>
    </>
  );
}
