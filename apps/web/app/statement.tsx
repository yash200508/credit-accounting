import { useEffect, useRef, useState } from 'react';
import { ChevronLeft, ChevronRight, Download } from 'lucide-react';
import { useApp, download, Pairs } from './kit';
import { money, type Customer } from './data';
import { ledgerRows, lineLabel, readStatement, sampleStatement, type Statement } from './ledger';

function nextMonth(month: string, delta: number) {
  const [year, number] = month.split('-').map(Number);
  return new Date(Date.UTC(year, number - 1 + delta, 1)).toISOString().slice(0, 7);
}

export function StatementPanel({ customer }: { customer: Customer }) {
  const { t, s, lang, client } = useApp();
  const [report, setReport] = useState<Statement>();
  const [loading, setLoading] = useState(true),
    [failed, setFailed] = useState(false);
  const [max, setMax] = useState(''),
    [month, setMonth] = useState('current');
  const [limit, setLimit] = useState(10);
  const generation = useRef(0);

  async function load(period: string) {
    const token = ++generation.current;
    const active = () => generation.current === token;
    setLoading(true);
    setFailed(false);
    setMonth(period);
    setLimit(10);
    setReport(undefined);
    try {
      const statement = await readStatement(
        { userId: s.userId, stationId: s.stationId, accountId: customer.id },
        period,
        async (requested, offset) => {
          if (!active()) throw Error('Closed');
          if (!client) {
            if (s.userId.startsWith('demo-')) return sampleStatement(s, customer, requested);
            throw Error('Offline');
          }
          const paper = requested === 'paper';
          const { data, error } = await client.rpc(paper ? 'bunk_paper_archive' : 'bunk_statement', {
            p_station: s.stationId,
            p_account: customer.id,
            ...(!paper && { p_month: requested }),
            p_offset: offset,
          });
          if (error) throw error;
          return data;
        },
      );
      if (!active()) return;
      setReport(statement);
      setMonth(statement.month);
      if (statement.month !== 'paper') setMax(statement.currentMonth);
    } catch {
      if (active()) setFailed(true);
    } finally {
      if (active()) setLoading(false);
    }
  }
  useEffect(() => {
    void load('current');
    return () => {
      generation.current++;
    };
  }, []);
  const isAll = month === 'all';
  const paper = month === 'paper';
  const hasPaper = customer.paperHistory && (s.role === 'OWNER' || s.role === 'CUSTOMER');
  const dated = !isAll && !paper && month !== 'current';
  const periodLabel = dated
    ? new Date(month + '-01T00:00:00Z').toLocaleDateString(lang === 'te' ? 'te-IN' : 'en-IN', {
        month: 'long',
        year: 'numeric',
        timeZone: 'UTC',
      })
    : paper
      ? t('Paper register', 'పాత ఖాతా పుస్తకం')
      : isAll
        ? t('Full ledger', 'పూర్తి ఖాతా పుస్తకం')
        : t('This month', 'ఈ నెల');
  return (
    <section className="panel stack" aria-busy={loading} aria-label={t('Statements', 'స్టేట్‌మెంట్లు')}>
      <div className="between">
        <h2>{periodLabel}</h2>
        <button disabled={loading} onClick={() => load(isAll ? 'current' : 'all')}>
          {isAll ? t('Monthly statement', 'నెలవారీ స్టేట్‌మెంట్') : t('Full ledger', 'పూర్తి ఖాతా పుస్తకం')}
        </button>
      </div>
      {hasPaper && !paper && (
        <button disabled={loading} onClick={() => load('paper')}>
          {t('Paper register', 'పాత ఖాతా పుస్తకం')}
        </button>
      )}
      {paper && (
        <small>
          {t(
            'These old entries explain the opening balance. For amounts due today, open the full ledger.',
            'ఈ పాత లావాదేవీలు ప్రారంభ బకాయిలో ఉన్నాయి. ప్రస్తుత బకాయి కోసం పూర్తి ఖాతా పుస్తకం చూడండి.',
          )}
        </small>
      )}
      {dated && (
        <div className="inline">
          <button
            aria-label={t('Previous month', 'గత నెల')}
            disabled={loading || month <= '1000-01'}
            onClick={() => load(nextMonth(month, -1))}
          >
            <ChevronLeft />
          </button>
          <input
            type="month"
            style={{ minWidth: 0, flex: 1 }}
            aria-label={t('Statement month', 'స్టేట్‌మెంట్ నెల')}
            min="1000-01"
            max={max}
            value={month}
            disabled={loading}
            onChange={(event) => {
              const value = event.target.value;
              if (/^[1-9]\d{3}-(0[1-9]|1[0-2])$/.test(value) && value <= max) void load(value);
            }}
          />
          <button
            aria-label={t('Next month', 'తరువాతి నెల')}
            disabled={loading || month >= max}
            onClick={() => load(nextMonth(month, 1))}
          >
            <ChevronRight />
          </button>
        </div>
      )}
      {loading && <small role="status">{t('Loading statement…', 'స్టేట్‌మెంట్ లోడ్ అవుతోంది…')}</small>}
      {failed && (
        <div role="alert">
          {t(
            'The ledger changed or could not be loaded. No file was created.',
            'ఖాతా మారింది లేదా లోడ్ కాలేదు. ఫైల్ తయారు కాలేదు.',
          )}{' '}
          <button onClick={() => load(month)}>{t('Try again', 'మళ్లీ ప్రయత్నించండి')}</button>
        </div>
      )}
      {report && (
        <>
          <Pairs
            rows={
              paper
                ? [
                    [t('Principal at transfer', 'బదిలీ సమయానికి అసలు'), money(report.closingP)],
                    [t('Interest at transfer', 'బదిలీ సమయానికి వడ్డీ'), money(report.closingI)],
                    [t('Balance at transfer', 'బదిలీ సమయానికి బకాయి'), money(report.closingP + report.closingI)],
                  ]
                : [
                    [t('Opening balance', 'ప్రారంభ బకాయి'), money(report.openingP + report.openingI)],
                    [t('Net principal change', 'అసలులో మార్పు'), money(report.closingP - report.openingP)],
                    [t('Net interest change', 'వడ్డీలో మార్పు'), money(report.closingI - report.openingI)],
                    [t('Closing balance', 'ముగింపు బకాయి'), money(report.closingP + report.closingI)],
                  ]
            }
          />
          <div className="between">
            <small>
              {report.count} {t('transactions', 'లావాదేవీలు')}
            </small>
            <button
              className="primary"
              onClick={() =>
                download(
                  'bunkwise-' + customer.id + '-' + report.month,
                  ledgerRows(t, s.station, customer.name, report),
                )
              }
            >
              <Download />
              {paper
                ? t('Download paper register CSV', 'పాత ఖాతా CSV డౌన్‌లోడ్')
                : isAll
                  ? t('Download full ledger CSV', 'పూర్తి ఖాతా CSV డౌన్‌లోడ్')
                  : t('Download monthly CSV', 'నెలవారీ CSV డౌన్‌లోడ్')}
            </button>
          </div>
          {report.rows.slice(0, limit).map((r) => (
            <div className="between" key={r.id}>
              <div>
                {lineLabel(t, r.kind)}
                <small>{[r.date, r.vehicle, r.reason].filter(Boolean).join(' · ')}</small>
              </div>
              <b>{money(r.p + r.i)}</b>
            </div>
          ))}
          {limit < report.count && (
            <button onClick={() => setLimit(limit + 30)}>{t('Show more transactions', 'మరిన్ని లావాదేవీలు')}</button>
          )}
          <small>
            {t(
              'The CSV includes every posting in this period, including interest and corrections.',
              'ఈ కాలానికి వడ్డీ, సవరణలతో పాటు అన్ని లావాదేవీలు CSVలో ఉంటాయి.',
            )}
          </small>
        </>
      )}
    </section>
  );
}
