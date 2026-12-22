import { useState, useEffect, useRef } from 'react';
import { BookOpen, Download, FileSpreadsheet, Image as Photo, PenLine, Plus, Trash2 } from 'lucide-react';
import { dateKey, Empty, PageTitle, useApp, type T } from './kit';
import { money } from './data';
import { preview, type Book, type Review, type Row } from './paper';
import { ScanReader, saveFile } from './scan-reader';
import { SheetInbox, type SheetSelection } from './sheet-inbox';
import {
  chooseExisting,
  creditDraftVersion,
  creditProfile,
  emptyCreditBook,
  normalizeCreditBook,
  practiceCreditBook,
  readCreditDraft,
  type Scope,
} from './credit-book';
import { readCreditFile, creditTemplate, creditUploadError } from './credit-upload';

const testing = process.env.NEXT_PUBLIC_TEST_EMAIL_ONLY === '1';
const perPage = 12;

function issueText(e: unknown, t: T) {
  const messages: Record<string, string> = {
    ACCOUNTS: t('Import up to 1,000 customers at a time.', 'ఒకసారి 1,000 ఖాతాల వరకు దిగుమతి చేయండి.'),
    INCOMPLETE: t(
      'Fill all amounts, credit terms and references. Enter 0 when nothing is due.',
      'మొత్తాలు, నియమాలు, వివరాలు నమోదు చేయండి. బకాయి లేకపోతే 0 ఇవ్వండి.',
    ),
    HISTORY: t(
      'Enter at least one dated transaction or choose Opening balance only.',
      'కనీసం ఒక లావాదేవీ చేర్చండి లేదా ప్రారంభ బకాయి మాత్రమే ఎంచుకోండి.',
    ),
    SCOPE: t(
      'Check the history type and opening amounts for each customer.',
      'ఖాతా చరిత్ర రకం, ప్రారంభ బకాయిలు చూడండి.',
    ),
    OPENING_DAY: t(
      'Use a balance date before the transfer date and no later than the first entry.',
      'ప్రారంభ బకాయి తేదీ మార్పు తేదీకి ముందు, మొదటి నమోదు తేదీకి మించకుండా ఉండాలి.',
    ),
    IDENTITY: t(
      'Enter a phone number or address so this customer can be identified.',
      'ఖాతాదారుని గుర్తించడానికి ఫోన్ నంబర్ లేదా చిరునామా ఇవ్వండి.',
    ),
    ADDRESS: t(
      'Enter the address on one line, up to 500 characters.',
      'చిరునామా ఒకే వరుసలో 500 అక్షరాల వరకు ఇవ్వండి.',
    ),
    ACCOUNT: t('Check the customer, phone number and interest method.', 'ఖాతాదారు, ఫోన్, వడ్డీ విధానం తనిఖీ చేయండి.'),
    AMOUNT: t(
      'Use valid positive amounts or zero. Use up to two decimals for rupees and percentages.',
      'సున్నా లేదా సరైన మొత్తం ఇవ్వండి. రూపాయలు, శాతాలకు రెండు దశాంశాలు వాడండి.',
    ),
    DAY: t(
      'Order entries oldest first, all before the transfer day.',
      'మార్పు తేదీకి ముందు నమోదులను పాత తేదీ నుంచి క్రమంలో ఇవ్వండి.',
    ),
    ENTRY: t(
      'Check the entry type and amount. Payments and purchases must be above zero.',
      'నమోదు రకం, మొత్తం చూడండి. కొనుగోలు, చెల్లింపు సున్నా కంటే ఎక్కువ ఉండాలి.',
    ),
    DUPLICATE: t(
      'More than one entry matches this customer or phone. Check the names and addresses.',
      'అదే ఖాతాదారు లేదా ఫోన్ మళ్లీ వచ్చింది. పేర్లు, చిరునామాలు తనిఖీ చేయండి.',
    ),
    REPEATED_LINE: t(
      'Two entries share a date, type and reference. Check the book page and line.',
      'రెండు నమోదుల తేదీ, రకం, వివరాలు ఒకేలా ఉన్నాయి. పేజీ, వరుస సంఖ్య చూడండి.',
    ),
    DOUBLE: t(
      'Remove written charges before calculating interest, or use the written method.',
      'లెక్కించే ముందు రాసిన వడ్డీని తొలగించండి లేదా పుస్తకం పద్ధతిని వాడండి.',
    ),
    OVERPAYMENT: t(
      'A payment or waiver exceeds the amount due on that date. Check the split and dates.',
      'చెల్లింపు లేదా మాఫీ ఆ రోజు బకాయి కంటే ఎక్కువ. అసలు, వడ్డీ, తేదీలు చూడండి.',
    ),
    SIZE: t(
      'This file is too large. Split it by customer, keeping each account together.',
      'ఫైల్ పెద్దది. ఒక్కో ఖాతా పూర్తి వివరాలు కలిపి విడిగా ఇవ్వండి.',
    ),
    MISMATCH: t(
      'The station and draft disagree. Check the figures again before importing.',
      'స్టేషన్, ముసాయిదా లెక్కలు సరిపోలలేదు. మళ్లీ తనిఖీ చేయండి.',
    ),
    DRAFT: t(
      'Choose a customer credit draft saved for this station.',
      'ఈ స్టేషన్ కోసం భద్రపరిచిన కస్టమర్ ఖాతా ముసాయిదా ఎంచుకోండి.',
    ),
    CUSTOMERS_ONLY: t(
      'Use a customer-only register without station balances.',
      'కస్టమర్ ఖాతాలు మాత్రమే ఉన్న పుస్తకం వాడండి.',
    ),
  };
  return (
    messages[(e as Error)?.message] ||
    t('Check customer details, dates and book references.', 'ఖాతాదారు వివరాలు, తేదీలు, పుస్తక వివరాలు తనిఖీ చేయండి.')
  );
}

export function CreditBooks() {
  const { s, admin } = useApp();
  return admin ? <CustomerDraft key={s.stationId + '/' + s.userId + '/' + s.role} /> : <Empty />;
}

function CustomerDraft() {
  const { s, t, client, run, busy, owner, go } = useApp();
  const today = dateKey(Date.now(), s.timeZone);
  const [book, setBook] = useState(() => emptyCreditBook(today));
  const [index, select] = useState(0),
    [offset, page] = useState(0);
  const [source, pick] = useState<'manual' | 'scan' | 'sheet'>('manual');
  const [dirty, mark] = useState(false),
    [sample, practice] = useState(false);
  const [issue, warn] = useState(''),
    [review, show] = useState<Review>();
  const [verified, acknowledge] = useState(false),
    [name, sign] = useState('');
  const [reading, loading] = useState(false),
    [posted, done] = useState(false);
  const report = useRef<HTMLDivElement>(null);
  const [selection, selectResponses] = useState<SheetSelection>();
  const [version, setVersion] = useState('');
  const stale = !!selection && version !== selection.version;
  const { profile: p, history } = book.accounts[index];
  const amounts = (review?.checks || []).reduce(
    (tot, r) => ({ p: tot.p + r.principal, i: tot.i + r.interest }),
    { p: 0, i: 0 },
  );
  const previewOnly = !client || sample;
  const locked = reading || busy;
  const types: [Scope, string, string][] = [
    ['full', t('Complete history', 'పూర్తి చరిత్ర'), t('Every entry from zero', 'సున్నా నుంచి ప్రతి నమోదు')],
    ['opening', t('Opening balance only', 'ప్రారంభ బకాయి మాత్రమే'), t('Carry unpaid amounts', 'మిగిలిన అసలు, వడ్డీ')],
    ['partial', t('Partial history', 'పాక్షిక చరిత్ర'), t('Balance plus later entries', 'బకాయి, తర్వాత నమోదులు')],
  ];
  const labels: Record<string, string> = {
    CREDIT: t('Credit purchase', 'అరువు కొనుగోలు'),
    PAYMENT: t('Principal paid', 'అసలు చెల్లింపు'),
    INTEREST: t('Written interest', 'పుస్తకంలోని వడ్డీ'),
    INTEREST_PAYMENT: t('Interest paid', 'వడ్డీ చెల్లింపు'),
    WAIVER: t('Interest waived', 'వడ్డీ మాఫీ'),
    RATE: t('Change annual rate', 'వార్షిక శాతం మార్పు'),
  };
  const open = p.scope !== 'full',
    only = p.scope === 'opening';
  useEffect(() => {
    if (!dirty) return;
    const prevent = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener('beforeunload', prevent);
    return () => window.removeEventListener('beforeunload', prevent);
  }, [dirty]);

  function clearReview() {
    show(undefined);
    sign('');
    acknowledge(false);
    warn('');
  }
  function update(fn: () => void) {
    fn();
    setBook({ ...book });
    mark(true);
    clearReview();
  }
  function replace(next: Book, example = false) {
    selectResponses(undefined);
    setBook(next);
    practice(example);
    mark(false);
    select(0);
    page(0);
    clearReview();
  }
  function reviewResponses(next: Book, batch: SheetSelection) {
    if (!mayReplace()) return false;
    replace(next);
    selectResponses(batch);
    pick('manual');
    try {
      show(preview(normalizeCreditBook(next)));
    } catch (e) {
      warn(issueText(e, t));
    }
    focusReport();
    return true;
  }
  function mayReplace() {
    return !dirty || confirm(t('Replace the unsaved customer draft?', 'భద్రపరచని ఖాతా ముసాయిదా మార్చాలా?'));
  }
  function save() {
    saveFile(
      'customer-credit-' + today + '.json',
      new Blob(
        [
          JSON.stringify({
            format: creditDraftVersion,
            station: s.stationId,
            book,
            practice: sample,
          }),
        ],
        { type: 'application/json' },
      ),
    );
    mark(false);
  }
  async function load(file: File, sheet: boolean) {
    if (!mayReplace()) return;
    clearReview();
    loading(true);
    try {
      if (file.size > 10000000) throw Error('SIZE');
      if (sheet) {
        const next = await readCreditFile(file, today);
        if (!next.accounts.length) throw Error('INPUT');
        replace(next);
      } else {
        const draft = readCreditDraft(JSON.parse(await file.text()), s.stationId);
        replace(draft.book, draft.practice);
      }
    } catch (e) {
      focusReport();
      warn(
        ['ACCOUNTS', 'SIZE'].includes((e as Error).message)
          ? issueText(e, t)
          : sheet
            ? creditUploadError(e, t)
            : issueText(Error('DRAFT'), t),
      );
    } finally {
      loading(false);
    }
  }
  async function template(format: 'csv' | 'xlsx') {
    try {
      saveFile('customer-credit-example.' + format, await creditTemplate(format, today));
    } catch (e) {
      warn(creditUploadError(e, t));
    }
  }
  function setScope(scope: Scope) {
    if (scope === p.scope) return;
    if (
      scope === 'opening' &&
      history.length &&
      !confirm(t('Remove all dated entries from this draft account?', 'ఈ ఖాతా ముసాయిదాలో తేదీ వారీ నమోదులన్నీ తొలగించాలా?'))
    )
      return;
    if (
      scope === 'full' &&
      (p.openingDay || p.openingPrincipalPaise || Number(p.openingInterestPaise)) &&
      !confirm(t('Remove the carried balance and start from zero?', 'ప్రారంభ బకాయి తొలగించి సున్నా నుంచి మొదలు పెట్టాలా?'))
    )
      return;
    update(() => {
      p.scope = scope;
      if (scope === 'full') {
        delete p.openingDay;
        delete p.openingPrincipalPaise;
        delete p.openingInterestPaise;
      } else {
        p.openingDay ??= '';
        p.openingPrincipalPaise ??= '';
        p.openingInterestPaise ??= '0';
      }
      if (scope === 'opening') {
        p.mode = 'recorded';
        history.length = 0;
        page(0);
      }
    });
  }
  function field(
    row: Row,
    key: string,
    title: string,
    kind: 'date' | 'tel' | 'money' | 'text' | 'count' = 'money',
    fixed = false,
  ) {
    const type = kind === 'money' || kind === 'count' ? 'text' : kind;
    return (
      <label>
        {title}
        <input
          value={row[key] ?? ''}
          type={type}
          readOnly={fixed}
          inputMode={kind === 'money' ? 'decimal' : kind === 'count' ? 'numeric' : undefined}
          onChange={(e) =>
            update(() => {
              row[key] = e.target.value;
            })
          }
        />
      </label>
    );
  }
  function focusReport() {
    requestAnimationFrame(() => report.current?.scrollIntoView({ block: 'center' }));
  }
  function reviewDraft() {
    clearReview();
    try {
      show(preview(normalizeCreditBook(book)));
    } catch (e) {
      warn(issueText(e, t));
    }
    focusReport();
  }
  async function verify() {
    if (stale || !review?.matched || previewOnly || !verified) return;
    try {
      if (book.cover.cutover !== dateKey(Date.now(), s.timeZone)) throw Error('DAY');
      const input = normalizeCreditBook(book);
      const result = (await run('credit_book_review', {
        book: input,
      })) as Review | null;
      if (!result) return;
      if (
        !result.matched ||
        !result.review ||
        result.checks?.length !== review.checks.length ||
        result.checks.some(
          (r, i) =>
            r.legacyId !== review.checks[i].legacyId ||
            r.principal !== review.checks[i].principal ||
            r.interest !== review.checks[i].interest ||
            r.rateBps !== review.checks[i].rateBps ||
            !r.matched,
        )
      )
        throw Error('MISMATCH');
      show(result);
      focusReport();
    } catch (e) {
      warn(issueText(e, t));
    }
  }
  async function post() {
    if (
      stale ||
      !owner ||
      previewOnly ||
      !review?.review ||
      !review.matched ||
      !verified ||
      name !== s.station
    )
      return;
    if (
      !confirm(
        t(
          'Import these customer balances once? Posted history is permanent.',
          'ఖాతా బకాయిలు నమోదు చేయాలా? దిగుమతి చేసిన చరిత్ర శాశ్వతం.',
        ),
      )
    )
      return;
    const result = await run('credit_book_commit', {
      book: normalizeCreditBook(book),
      review: review.review,
      ...(selection && { sheet: selection }),
      confirm: name,
    });
    if (result?.posted) {
      mark(false);
      done(true);
      window.scrollTo(0, 0);
    }
  }
  if (posted)
    return (
      <section className="panel stack">
        <h1>{t('Customer accounts imported', 'ఖాతాలు దిగుమతి అయ్యాయి')}</h1>
        <p>
          {book.accounts.length} {t('customers', 'ఖాతాదారులు')} · {t('Principal', 'అసలు')} {money(amounts.p)} ·{' '}
          {t('Interest', 'వడ్డీ')} {money(amounts.i)}
        </p>
        {selection && (
          <button
            onClick={() => {
              replace(emptyCreditBook(today));
              done(false);
            }}
          >
            {t('Return to Google Forms inbox', 'Google ఫారమ్‌ల ఇన్‌బాక్స్‌కు తిరిగి వెళ్ళండి')}
          </button>
        )}
        <button className="primary" onClick={() => go('accounts')}>
          {t('View accounts', 'ఖాతాలు చూడండి')}
        </button>
      </section>
    );
  return (
    <>
      <PageTitle title={t('Import old customer accounts', 'పాత కస్టమర్ ఖాతాల దిగుమతి')}>
        <button
          disabled={locked}
          onClick={() => {
            if (mayReplace()) replace(emptyCreditBook(today));
          }}
        >
          {t('New blank draft', 'కొత్త ముసాయిదా')}
        </button>
        <button disabled={locked || !!selection} onClick={save}>
          <Download />
          {t('Save draft', 'ముసాయిదా భద్రపరచు')}
        </button>
      </PageTitle>
      <div className="credit-book stack" data-credit-dirty={dirty || undefined}>
        <div className="credit-note">
          <BookOpen aria-hidden />
          <div>
            <b>
              {testing
                ? t('Test station · Use sample customers only', 'పరీక్ష స్టేషన్ · నమూనా ఖాతాలు మాత్రమే')
                : t('Customer credit books', 'ఖాతాదారుల అరువు పుస్తకాలు')}
            </b>
            <small>
              {t(
                'Carry over customer debt without changing today’s sales, collections or stock.',
                'నేటి అమ్మకాలు, వసూళ్లు, నిల్వ మార్చకుండా పాత బకాయిలు తీసుకురండి.',
              )}
            </small>
          </div>
          <button
            disabled={locked}
            onClick={() => {
              if (mayReplace()) replace(practiceCreditBook(today), true);
            }}
          >
            {t('Try a sample book', 'నమూనా పుస్తకం చూడండి')}
          </button>
        </div>
        {owner && client && (
          <SheetInbox
            today={today}
            locked={locked}
            selected={selection}
            onVersion={setVersion}
            onReview={reviewResponses}
          />
        )}
        {selection && (
          <div className="credit-note">
            <b>
              {t('Reviewing Google Forms responses', 'Google ఫారమ్‌ల తనిఖీ')} · {selection.ids.length}
            </b>
            <small>
              {t(
                'The inbox keeps the original responses. Draft edits apply only when you approve.',
                'ఇన్‌బాక్స్‌లో అసలు సమాధానాలు ఉంటాయి. మార్పులు ఆమోదం తరువాతే వర్తిస్తాయి.',
              )}
            </small>
          </div>
        )}
        <fieldset className="paper-edit" disabled={locked}>
          <div className="paper-layout">
            <div className="stack paper-aside">
              <section className="panel stack">
                <h2>{t('Source', 'మూలం')}</h2>
                <div className="credit-source">
                  <button aria-pressed={source === 'manual'} onClick={() => pick('manual')}>
                    <PenLine />
                    {t('Manual entry', 'చేతితో నమోదు')}
                  </button>
                  <button aria-pressed={source === 'scan'} onClick={() => pick('scan')}>
                    <Photo />
                    {t('Photo / PDF', 'ఫోటో / PDF')}
                  </button>
                  <button aria-pressed={source === 'sheet'} onClick={() => pick('sheet')}>
                    <FileSpreadsheet />
                    {t('Excel / CSV', 'ఎక్సెల్ / CSV')}
                  </button>
                </div>
                {source === 'manual' && (
                  <small>
                    {t(
                      'Enter one account at a time. Use a different page and line reference for each transaction.',
                      'ఒక్కో ఖాతా నమోదు చేయండి. ప్రతి లావాదేవీకి పేజీ, వరుస సంఖ్య ఇవ్వండి.',
                    )}
                  </small>
                )}
                {source === 'sheet' && (
                  <>
                    <b>{t('Download an example', 'నమూనాను డౌన్‌లోడ్ చేయండి')}</b>
                    <div className="credit-file-actions">
                      <button onClick={() => template('xlsx')}>
                        <Download />
                        Excel
                      </button>
                      <button onClick={() => template('csv')}>
                        <Download />
                        CSV
                      </button>
                    </div>
                    <small>
                      {t(
                        'Use the example columns. Keep each customer’s entries together. The file opens here for review.',
                        'నమూనా నిలువు వరుసలను వాడండి. ఒక్కో ఖాతా నమోదులు కలిపి ఉంచండి. ఇక్కడ తనిఖీ చేయవచ్చు.',
                      )}
                    </small>
                    <label>
                      {t('Choose Excel or CSV', 'ఎక్సెల్ లేదా CSV ఎంచుకోండి')}
                      <input
                        type="file"
                        accept=".xlsx,.csv"
                        onChange={(e) => {
                          const f = e.target.files?.[0];
                          e.target.value = '';
                          if (f) void load(f, true);
                        }}
                      />
                    </label>
                  </>
                )}
                {reading && <small role="status">{t('Reading file…', 'ఫైల్ చదువుతున్నాం…')}</small>}
              </section>
              {source === 'scan' && <ScanReader localOnly />}
              <section className="panel stack">
                <h2>{t('Transfer details', 'దిగుమతి వివరాలు')}</h2>
                {field(book.cover, 'bookRef', t('Register name', 'పుస్తకం పేరు'), 'text')}
                {field(book.cover, 'cutover', t('Transfer date', 'మార్పు తేదీ'), 'date')}
                <small>
                  {t(
                    'Include entries through the previous evening. Final import uses today’s station date.',
                    'ముందు రోజు సాయంత్రం వరకు నమోదులు ఇవ్వండి. తుది దిగుమతికి స్టేషన్ నేటి తేదీ వాడండి.',
                  )}
                </small>
                <label>
                  {t('Open saved draft', 'భద్రపరచిన ముసాయిదా తెరవండి')}
                  <input
                    type="file"
                    accept=".json"
                    onChange={(e) => {
                      const f = e.target.files?.[0];
                      e.target.value = '';
                      if (f) void load(f, false);
                    }}
                  />
                </label>
                <small>
                  {t(
                    'Save before leaving. Drafts include names and balances in a plain file. Keep them private.',
                    'వెళ్లే ముందు భద్రపరచండి. ముసాయిదాలో పేర్లు, బకాయిలు ఉంటాయి. గోప్యంగా ఉంచండి.',
                  )}
                </small>
              </section>
            </div>
            <div className="stack">
              <section id="credit-customer" className="panel stack">
                <div className="between">
                  <h2>
                    {t('Customers', 'ఖాతాదారులు')} · {book.accounts.length}
                  </h2>
                  <button
                    disabled={!!selection || book.accounts.length >= 1000}
                    onClick={() =>
                      update(() => {
                        select(book.accounts.length);
                        page(0);
                        book.accounts.push(
                          creditProfile(
                            1 +
                              book.accounts.reduce((n, a) => Math.max(n, Number(a.profile.legacyId) || 0), 0),
                          ),
                        );
                      })
                    }
                  >
                    <Plus />
                    {t('Add customer', 'ఖాతాదారుని జోడించు')}
                  </button>
                </div>
                {book.accounts.length > 1 && (
                  <div className="credit-select">
                    <label>
                      {t('Select a customer', 'ఖాతాదారు ఎంచుకోండి')}
                      <select
                        value={index}
                        onChange={(e) => {
                          select(Number(e.target.value));
                          page(0);
                        }}
                      >
                        {book.accounts.map((a, i) => (
                          <option key={i} value={i}>
                            {a.profile.name || t('New customer', 'కొత్త ఖాతా')}
                            {a.profile.phone || a.profile.address
                              ? ' · ' + (a.profile.phone || a.profile.address)
                              : ''}
                          </option>
                        ))}
                      </select>
                    </label>
                    <button
                      aria-label={t('Remove customer from draft', 'ముసాయిదా నుంచి ఖాతా తొలగించు')}
                      onClick={() => {
                        if (confirm(t('Remove this customer from the draft?', 'ముసాయిదాలో ఈ ఖాతా తీసివేయాలా?')))
                          update(() => {
                            book.accounts.splice(index, 1);
                            select(Math.max(0, index - 1));
                            page(0);
                          });
                      }}
                    >
                      <Trash2 />
                    </button>
                  </div>
                )}
                <label>
                  {t('Import into', 'దిగుమతి చేసే ఖాతా')}
                  <select
                    value={p.customerId || ''}
                    onChange={(e) =>
                      update(() =>
                        chooseExisting(
                          p,
                          s.customers.find((c) => c.id === e.target.value),
                        ),
                      )
                    }
                  >
                    <option value="">{t('New customer account', 'కొత్త ఖాతాదారు ఖాతా')}</option>
                    {s.customers
                      .filter(
                        (c) => (!c.principal && !c.interest && !c.paperHistory) || c.id === p.customerId,
                      )
                      .map((c) => (
                        <option key={c.id} value={c.id}>
                          {[c.name, c.phone, c.address].filter(Boolean).join(' · ')}
                        </option>
                      ))}
                    {p.customerId && !s.customers.some((c) => c.id === p.customerId) && (
                      <option value={p.customerId}>{t('Unavailable account', 'అందుబాటులో లేని ఖాతా')}</option>
                    )}
                  </select>
                </label>
                <small>
                  {t(
                    'Existing accounts must have no prior activity. The station checks this before import.',
                    'పాత లావాదేవీలు లేని ఖాళీ ఖాతాలకే అనుమతి. దిగుమతి ముందు తనిఖీ చేస్తాం.',
                  )}
                </small>
                <div className="paper-fields">
                  {field(p, 'name', t('Customer name', 'ఖాతాదారు పేరు'), 'text', !!p.customerId)}
                  {field(p, 'phone', t('Mobile if known', 'ఫోన్ తెలిస్తే'), 'tel', !!p.customerId)}
                  {field(
                    p,
                    'address',
                    t('Address', 'చిరునామా'),
                    'text',
                    !!(p.customerId && s.customers.find((c) => c.id === p.customerId)?.address),
                  )}
                  {field(p, 'bookRef', t('Book and page', 'పుస్తకం, పేజీ'), 'text')}
                </div>
                <h3>{t('How much history do you have?', 'ఎంత చరిత్ర అందుబాటులో ఉంది?')}</h3>
                <div className="credit-types">
                  {types.map(([key, title, note]) => (
                    <button
                      key={key}
                      aria-label={title}
                      aria-pressed={p.scope === key}
                      onClick={() => setScope(key)}
                    >
                      <b>{title}</b>
                      <small>{note}</small>
                    </button>
                  ))}
                </div>
                {open && (
                  <div className="inset stack">
                    <div className="paper-fields">
                      {field(p, 'openingDay', t('Opening date', 'ప్రారంభ తేదీ'), 'date')}
                      {field(p, 'openingPrincipalPaise', t('Opening principal ₹', 'ప్రారంభ అసలు ₹'))}
                      {field(p, 'openingInterestPaise', t('Opening interest ₹', 'ప్రారంభ వడ్డీ ₹'))}
                    </div>
                    <small>
                      {t(
                        'Use the unpaid amounts at the start of this date. This date sets the age of the carried debt for interest and overdue checks. Confirm it from the book.',
                        'ఈ తేదీ ప్రారంభంలో ఉన్న అసలు, వడ్డీ ఇవ్వండి. వడ్డీ, గడువు లెక్కలు దీనిపై ఆధారపడతాయి. పుస్తకంతో సరిచూడండి.',
                      )}
                    </small>
                  </div>
                )}
                <h3>{t('Credit terms', 'అరువు నియమాలు')}</h3>
                <div className="paper-fields">
                  {field(p, 'limitPaise', t('Credit limit ₹', 'అరువు పరిమితి ₹'))}
                  {field(p, 'dueDays', t('Payment days', 'చెల్లింపు రోజులు'), 'count')}
                  {field(p, 'rateBps', t('Annual interest %', 'వార్షిక వడ్డీ %'))}
                  {field(p, 'graceDays', t('Grace days', 'మినహాయింపు రోజులు'), 'count')}
                </div>
                {!only && (
                  <label>
                    {t('Past interest', 'పాత వడ్డీ')}
                    <select
                      value={p.mode}
                      onChange={(e) =>
                        update(() => {
                          p.mode = e.target.value;
                        })
                      }
                    >
                      <option value="recorded">{t('As written in the book', 'పుస్తకంలో ఉన్నట్లే')}</option>
                      <option value="calculate">
                        {t('Calculate daily simple interest', 'రోజువారీ సాధారణ వడ్డీ')}
                      </option>
                    </select>
                  </label>
                )}
                <small>
                  {only
                    ? t(
                        'Only the opening amounts carry over. No earlier interest is added.',
                        'ప్రారంభ బకాయిలు మాత్రమే వస్తాయి. పాత వడ్డీ మళ్లీ చేరదు.',
                      )
                    : p.mode === 'calculate'
                      ? t(
                          'Daily closing principal × annual rate ÷ 365 after grace. Use dated rate changes. Omit written interest charges.',
                          'మినహాయింపు తర్వాత రోజువారీ అసలు × వార్షిక శాతం ÷ 365. తేదీ వారీ శాతం మార్పులు ఇవ్వండి. రాసిన వడ్డీ చేర్చకండి.',
                        )
                      : t(
                          'Enter the written charges and interest paid separately.',
                          'పుస్తకంలో వడ్డీ, వడ్డీ చెల్లింపులు విడిగా ఇవ్వండి.',
                        )}
                </small>
                {!only && (
                  <small>
                    {t(
                      'The latest dated rate replaces the annual rate for future interest.',
                      'తాజా తేదీతో నమోదు చేసిన శాతం బదిలీ తర్వాత వార్షిక వడ్డీకి వర్తిస్తుంది.',
                    )}
                  </small>
                )}
              </section>
              {!only && (
                <section className="panel stack">
                  <h2>
                    {t('Dated transactions', 'తేదీ వారీ లావాదేవీలు')} · {history.length}
                  </h2>
                  <small>
                    {t(
                      'Start with the oldest entry. Split a payment between principal and interest using the same receipt reference.',
                      'మొదటి తేదీ నుంచి చేర్చండి. అసలు, వడ్డీకి ఒకే రసీదు సంఖ్యతో వేర్వేరు వరుసలు ఇవ్వండి.',
                    )}
                  </small>
                  {history.slice(offset, offset + perPage).map((row, j) => (
                    <div className="credit-line inset" key={offset + j}>
                      {field(row, 'day', t('Entry date', 'నమోదు తేదీ'), 'date')}
                      <label>
                        {t('Entry type', 'నమోదు రకం')}
                        <select
                          value={row.kind}
                          onChange={(e) =>
                            update(() => {
                              row.kind = e.target.value;
                            })
                          }
                        >
                          {Object.entries(labels).map(([kind, title]) => (
                            <option key={kind} value={kind}>
                              {title}
                            </option>
                          ))}
                        </select>
                      </label>
                      {field(
                        row,
                        'paise',
                        row.kind === 'RATE' ? t('New rate %', 'కొత్త శాతం') : t('Amount ₹', 'మొత్తం ₹'),
                      )}
                      {field(row, 'ref', t('Reference or page', 'వివరం లేదా పేజీ'), 'text')}
                      <button
                        aria-label={t('Remove row ', 'వరుస తొలగించు ') + (offset + j + 1)}
                        onClick={() => {
                          if (confirm(t('Remove this draft row?', 'ముసాయిదా వరుస తొలగించాలా?')))
                            update(() => {
                              history.splice(offset + j, 1);
                              if (offset >= history.length) page(Math.max(0, offset - perPage));
                            });
                        }}
                      >
                        <Trash2 />
                      </button>
                    </div>
                  ))}
                  <div className="between">
                    <button
                      onClick={() =>
                        update(() => {
                          page(Math.floor(history.length / perPage) * perPage);
                          history.push({
                            kind: 'CREDIT',
                            day: history.at(-1)?.day ?? p.openingDay ?? '',
                            paise: '',
                            ref: '',
                          });
                        })
                      }
                    >
                      <Plus />
                      {t('Add transaction', 'లావాదేవీ జోడించు')}
                    </button>
                    {history.length > perPage && (
                      <div className="inline">
                        <button
                          aria-label={t('Previous entries', 'మునుపటి నమోదులు')}
                          disabled={!offset}
                          onClick={() => page(offset - perPage)}
                        >
                          ←
                        </button>
                        {1 + offset / perPage} / {Math.ceil(history.length / perPage)}
                        <button
                          aria-label={t('Next entries', 'తర్వాత నమోదులు')}
                          disabled={offset + perPage >= history.length}
                          onClick={() => page(offset + perPage)}
                        >
                          →
                        </button>
                      </div>
                    )}
                  </div>
                </section>
              )}
              <section className="panel stack">
                <h2>{t('Check the paper balance', 'పుస్తకం బకాయి చూడండి')}</h2>
                <small>
                  {t(
                    'Enter the final amounts directly from the book for an independent check.',
                    'సరిచూడటానికి చివరి బకాయిలను పుస్తకం నుంచి విడిగా నమోదు చేయండి.',
                  )}
                </small>
                <div className="paper-fields">
                  {field(p, 'principalPaise', t('Paper principal due ₹', 'పుస్తకం అసలు బకాయి ₹'))}
                  {field(p, 'interestPaise', t('Paper interest due ₹', 'పుస్తకం వడ్డీ బకాయి ₹'))}
                </div>
                <button className="primary" onClick={reviewDraft}>
                  {t('Review opening balances', 'ప్రారంభ బకాయిలు చూడండి')}
                </button>
                <div ref={report} className="stack credit-report">
                  {issue && (
                    <p className="danger" role="alert">
                      {issue}
                    </p>
                  )}
                  {review && (
                    <>
                      <h3>
                        {t('Principal + interest', 'అసలు + వడ్డీ')} · {money(amounts.p + amounts.i)}
                      </h3>
                      {review.checks.map((r, i) => {
                        const account = book.accounts[i].profile;
                        return (
                          <button
                            key={r.legacyId}
                            className="between"
                            onClick={() => {
                              select(i);
                              page(0);
                              document.getElementById('credit-customer')?.scrollIntoView({ block: 'start' });
                            }}
                          >
                            <span>
                              {account.name} · {money(r.principal)} + {money(r.interest)}
                              <small style={{ overflowWrap: 'anywhere' }}>
                                {[account.phone, account.address].filter(Boolean).join(' · ')}
                              </small>
                              <small>
                                {t('Annual rate after transfer', 'బదిలీ తర్వాత వార్షిక వడ్డీ')} ·{' '}
                                {(r.rateBps ?? 0) / 100}%
                              </small>
                            </span>
                            <b className={r.matched ? 'credit-ok' : 'danger'}>
                              {r.matched
                                ? t('Matched', 'సరిపోయింది')
                                : t('Check balance or limit', 'బకాయి లేదా పరిమితి చూడండి')}
                            </b>
                          </button>
                        );
                      })}
                      {previewOnly && (
                        <small>
                          {t(
                            'Practice only. This sample stays on your device.',
                            'నమూనా మాత్రమే. ఈ పరికరంలోనే ఉంటుంది.',
                          )}
                        </small>
                      )}
                      {!owner && (
                        <small>
                          {t(
                            'Save the draft privately for the owner to review and approve.',
                            'యజమాని తనిఖీ చేసి ఆమోదించడానికి ముసాయిదా గోప్యంగా భద్రపరచండి.',
                          )}
                        </small>
                      )}
                      {stale && (
                        <p className="danger" role="alert">
                          {t(
                            'Responses changed. Reopen the customer from the inbox before approving.',
                            'సమాధానాలు మారాయి. ఆమోదించే ముందు ఇన్‌బాక్స్ నుంచి మళ్లీ తెరవండి.',
                          )}
                        </p>
                      )}
                      {!stale && !previewOnly && review.matched && !issue && (
                        <>
                          <label className="credit-confirm">
                            <input
                              type="checkbox"
                              checked={verified}
                              onChange={(e) => {
                                acknowledge(e.target.checked);
                                sign('');
                              }}
                            />
                            {testing
                              ? t(
                                  'These are sample accounts only. Check them against the test station.',
                                  'ఇవి నమూనా ఖాతాలే. పరీక్ష స్టేషన్‌తో తనిఖీ చేయండి.',
                                )
                              : t(
                                  'I checked every balance against the customer books.',
                                  'ప్రతి బకాయిని పుస్తకంతో తనిఖీ చేశాను.',
                                )}
                          </label>
                          {book.cover.cutover !== today ? (
                            <p role="alert" className="danger">
                              {t(
                                'Set the transfer date to today and review again.',
                                'మార్పు తేదీ నేటికి మార్చి మళ్లీ చూడండి.',
                              )}
                            </p>
                          ) : !review.review ? (
                            <button onClick={verify} disabled={!verified}>
                              {t('Check with station', 'స్టేషన్‌తో తనిఖీ చేయండి')}
                            </button>
                          ) : (
                            verified &&
                            (owner ? (
                              <>
                                <label>
                                  {t('Type the station name to confirm', 'నిర్ధారణకు స్టేషన్ పేరు ఇవ్వండి')} ·{' '}
                                  {s.station}
                                  <input
                                    value={name}
                                    autoComplete="off"
                                    onChange={(e) => sign(e.target.value)}
                                  />
                                </label>
                                <button className="primary" disabled={name !== s.station} onClick={post}>
                                  {testing
                                    ? t('Import test accounts', 'నమూనా ఖాతాలు దిగుమతి చేయండి')
                                    : t('Import customer accounts', 'ఖాతాలు దిగుమతి చేయండి')}
                                </button>
                              </>
                            ) : (
                              <b className="credit-ok">
                                {t(
                                  'Station check passed. Owner approval required.',
                                  'తనిఖీ పూర్తయింది. యజమాని ఆమోదం అవసరం.',
                                )}
                              </b>
                            ))
                          )}
                        </>
                      )}
                    </>
                  )}
                </div>
              </section>
            </div>
          </div>
        </fieldset>
      </div>
    </>
  );
}
