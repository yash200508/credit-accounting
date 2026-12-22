import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Inbox, RefreshCw, Settings2 } from 'lucide-react';
import { useApp } from './kit';
import { creditUploadError } from './credit-upload';
import { groupSheetRows, type SheetRow } from './sheet-groups';
import type { Book } from './paper';

export type SheetSelection = { ids: string[]; version: string };
type Status = {
  connected: boolean;
  sheetId?: string;
  lastSync?: string;
  count: number;
  version: string;
};
type Snapshot = Status & { rows: SheetRow[] };

function parseId(input: string) {
  return input
    .trim()
    .match(
      /^(?:https:\/\/docs\.google\.com\/spreadsheets\/(?:u\/\d+\/)?d\/)?([a-zA-Z0-9_-]{12,128})(?:[/?#].*)?$/,
    )?.[1];
}

// Mounted only for the signed-in owner. Each station and session has a new parent key.
export function SheetInbox({
  today,
  locked,
  selected,
  onVersion,
  onReview,
}: {
  today: string;
  locked: boolean;
  selected?: SheetSelection;
  onVersion: (version: string) => void;
  onReview: (draft: Book, selection: SheetSelection) => boolean;
}) {
  const { s, client, t, toast } = useApp();
  const [snapshot, setSnapshot] = useState<Snapshot>();
  const [failure, fail] = useState(false);
  const [saving, save] = useState(false);
  const [settings, configure] = useState(false);
  const [input, setInput] = useState('');
  const [config, setConfig] = useState('');
  const [term, search] = useState('');
  const [limit, more] = useState(8);
  const previous = useRef<Snapshot | undefined>(undefined);
  const generation = useRef(0);
  const active = useRef(false);
  const read = useCallback(
    async (force = false) => {
      if (!client || active.current || (document.hidden && !force)) return;
      const seq = ++generation.current;
      const params = { p_station: s.stationId, p_data: {} };
      try {
        const last = previous.current;
        let next: Snapshot;
        const { data, error } = await client.rpc('sheet_inbox', {
          ...params,
          p_action: last && !force ? 'status' : 'list',
        });
        if (seq !== generation.current) return;
        if (error || !data?.version) throw Error();
        if (Array.isArray(data.rows)) next = data;
        else if (last && data.version === last.version) next = { ...last, ...data, rows: last.rows };
        else {
          const list = await client.rpc('sheet_inbox', {
            ...params,
            p_action: 'list',
          });
          if (seq !== generation.current) return;
          if (list.error || !Array.isArray(list.data?.rows)) throw Error();
          next = list.data;
        }
        previous.current = next;
        setSnapshot(next);
        onVersion(next.version);
        fail(false);
      } catch {
        if (seq === generation.current) fail(true);
      }
    },
    [client, s.stationId, onVersion],
  );
  useEffect(() => {
    const check = () => void read();
    void read(true);
    const timer = setInterval(check, 30000);
    window.addEventListener('online', check);
    document.addEventListener('visibilitychange', check);
    return () => {
      generation.current++;
      clearInterval(timer);
      window.removeEventListener('online', check);
      document.removeEventListener('visibilitychange', check);
    };
  }, [read]);
  const groups = useMemo(() => groupSheetRows(snapshot?.rows ?? [], today), [snapshot?.rows, today]);
  const matches =
    groups.length <= 5
      ? groups
      : groups.filter((g) => [g.name, g.contact].join(' ').toLowerCase().includes(term.trim().toLowerCase()));
  const disabled = saving || locked;
  async function change(action: 'connect' | 'disconnect' | 'dismiss', data: Record<string, unknown>) {
    if (!client || disabled || active.current) return;
    active.current = true;
    generation.current++;
    save(true);
    try {
      const { data: result, error } = await client.rpc('sheet_inbox', {
        p_station: s.stationId,
        p_action: action,
        p_data: data,
      });
      if (error) throw error;
      if (action === 'connect') {
        if (!/^[0-9a-f]{64}$/.test(result?.token)) throw Error();
        setConfig(
          JSON.stringify({
            url: process.env.NEXT_PUBLIC_SUPABASE_URL,
            key: process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY,
            token: result.token,
            sheetId: data.sheetId,
          }),
        );
        setInput('');
      } else if (action === 'disconnect') setConfig('');
    } catch (err) {
      const reason = String((err as Error)?.message);
      toast(
        reason.includes('BUNK_SHEET_PENDING')
          ? t('Finish reviewing the current sheet before changing it.', 'షీటు మార్చే ముందు పెండింగ్ వివరాలు తనిఖీ చేయండి.')
          : reason.includes('BUNK_SHEET_STALE')
            ? t('The inbox changed. Check the latest responses.', 'కొత్త సమాధానాలు వచ్చాయి. మళ్లీ తనిఖీ చేయండి.')
            : t('Could not update the inbox. Refresh and try again.', 'ఇన్‌బాక్స్ మారలేదు. మళ్లీ ప్రయత్నించండి.'),
        true,
      );
    } finally {
      active.current = false;
      await read(true);
      save(false);
    }
  }
  async function copy(script: boolean) {
    try {
      let value = config;
      if (script) {
        const response = await fetch('/google-sheets-sync.gs', {
          cache: 'no-store',
        });
        value = await response.text();
        if (!response.ok || !value.includes('function connectBunkwise()')) throw Error();
      }
      if (!value) throw Error();
      await navigator.clipboard.writeText(value);
      toast(script ? t('Script copied', 'స్క్రిప్ట్ కాపీ అయింది') : t('Private setup code copied', 'రహస్య కోడ్ కాపీ అయింది'));
    } catch {
      toast(t('Allow clipboard access and try again.', 'కాపీ చేయడానికి అనుమతించి మళ్లీ ప్రయత్నించండి.'), true);
    }
  }
  const currentId = snapshot?.connected ? snapshot.sheetId : undefined;
  const sheetId = parseId(input || currentId || '');
  const ready = snapshot?.connected && snapshot.lastSync;
  const status = !snapshot
    ? t('Checking connection…', 'అనుసంధానం చూస్తున్నాం…')
    : ready
      ? t('Last delivery', 'చివరిసారి అందినది') +
        ' · ' +
        new Date(snapshot.lastSync!).toLocaleString('en-IN', {
          timeZone: s.timeZone,
        })
      : snapshot.connected
        ? t('Waiting for Google setup', 'Google అనుసంధానం పూర్తి చేయండి')
        : t(
            'Connect a private response sheet to receive new entries here.',
            'కొత్త నమోదుల కోసం ప్రైవేట్ షీటును అనుసంధానించండి.',
          );
  return (
    <section className="panel stack sheet-inbox" aria-label={t('Google Forms inbox', 'Google ఫారమ్‌ల ఇన్‌బాక్స్')}>
      <div className="between">
        <div>
          <h2>
            <Inbox aria-hidden /> Google Forms · {snapshot?.rows.length ?? '–'} {t('pending', 'పెండింగ్')}
          </h2>
          <small role="status">
            {failure
              ? t('Inbox unavailable. Try refreshing.', 'ఇన్‌బాక్స్ అందుబాటులో లేదు. మళ్లీ ప్రయత్నించండి.')
              : status}
          </small>
        </div>
        <div className="sheet-actions">
          <button
            disabled={disabled}
            onClick={() => void read(true)}
            aria-label={t('Refresh inbox', 'ఇన్‌బాక్స్ తాజా పరచండి')}
          >
            <RefreshCw />
          </button>
          <button
            disabled={disabled || !snapshot}
            aria-expanded={settings}
            onClick={() => {
              configure(!settings);
              setInput('');
            }}
          >
            <Settings2 />
            {snapshot?.connected
              ? t('Sync settings', 'సింక్ సెట్టింగులు')
              : t('Connect Google Sheets', 'Google షీటును కలపండి')}
          </button>
        </div>
      </div>
      {settings && (
        <div className="stack inset">
          <h3>{t('Set up once in the owner’s Google account', 'యజమాని Google ఖాతాలో ఒకసారి అమర్చండి')}</h3>
          <small>
            {t(
              'Keep the response sheet private. Only its owner should have edit access. The first connection skips existing rows. New entries wait here until you approve them.',
              'షీటును గోప్యంగా ఉంచండి. యజమానికి మాత్రమే మార్పుల అనుమతి ఇవ్వండి. మొదటిసారి పాత వరుసలు దాటవేస్తాం. కొత్త వివరాలకు మీ ఆమోదం అవసరం.',
            )}
          </small>
          <label>
            {t('Response spreadsheet link', 'సమాధానాల షీటు లింక్')}
            <input
              type="text"
              autoComplete="off"
              value={input}
              placeholder={currentId || 'https://docs.google.com/spreadsheets/d/…'}
              onChange={(e) => setInput(e.target.value)}
            />
          </label>
          <div className="sheet-actions">
            <button
              disabled={disabled || !sheetId || failure}
              onClick={() => {
                if (
                  sheetId &&
                  (!snapshot?.connected ||
                    confirm(
                      t(
                        'Replace the previous setup code? Update the Google script connection before collecting more responses.',
                        'పాత కోడ్ మార్చాలా? తదుపరి నమోదులకు ముందు Google కనెక్షన్ మార్చండి.',
                      ),
                    ))
                )
                  void change('connect', { sheetId });
              }}
            >
              {snapshot?.connected
                ? t('Replace setup code', 'కోడ్ మార్చండి')
                : t('Create setup code', 'కోడ్ సృష్టించండి')}
            </button>
            {snapshot?.connected && (
              <button
                disabled={disabled}
                onClick={() => {
                  if (
                    confirm(
                      t(
                        'Stop new deliveries? Pending entries will stay here. Run disconnectBunkwise in Google to stop retries.',
                        'కొత్త నమోదులు ఆపాలా? పెండింగ్ వివరాలు ఇక్కడే ఉంటాయి. Google లో disconnectBunkwise నడపండి.',
                      ),
                    )
                  )
                    void change('disconnect', {});
                }}
              >
                {t('Disconnect', 'అనుసంధానం తీసివేయండి')}
              </button>
            )}
          </div>
          <ol>
            <li>
              {t(
                'In your response sheet, open Extensions → Apps Script. Paste the script into an empty file and save.',
                'షీటులో Extensions → Apps Script తెరిచి ఖాళీ ఫైలులో స్క్రిప్ట్ అతికించి భద్రపరచండి.',
              )}{' '}
              <button onClick={() => void copy(true)}>{t('Copy script', 'స్క్రిప్ట్ కాపీ')}</button>
            </li>
            <li>
              {t(
                'Run connectBunkwise, approve Google’s permission request, then return to the sheet. Paste the private setup code only into the Connect Bunkwise prompt.',
                'connectBunkwise నడిపి Google అనుమతి ఇచ్చి షీటుకు తిరిగి రండి. రహస్య కోడ్‌ను Connect Bunkwise విండోలో మాత్రమే అతికించండి.',
              )}
            </li>
          </ol>
          {config && (
            <div className="sheet-actions">
              <button className="primary" onClick={() => void copy(false)}>
                {t('Copy private setup code', 'రహస్య కోడ్ కాపీ')}
              </button>
              <button onClick={() => setConfig('')}>{t('Forget code', 'కోడ్ తొలగించు')}</button>
            </div>
          )}
          <small>
            {t(
              'Never paste the code into a cell or share it. It disappears when you leave this page. Keep the response tab in its original order. Failed deliveries retry hourly.',
              'కోడ్‌ను ఇతరులకు పంపకండి, షీటులో రాయకండి. పేజీ వదిలితే కోడ్ పోతుంది. వరుసల క్రమం మార్చకండి. విఫలమైతే గంటకోసారి ప్రయత్నిస్తాం.',
            )}
          </small>
        </div>
      )}

      {snapshot?.connected && snapshot.rows.length === 0 && ready && (
        <small>
          {t(
            'No entries awaiting review. New form responses will appear here automatically.',
            'పెండింగ్ నమోదులు లేవు. కొత్త సమాధానాలు ఇక్కడ కనిపిస్తాయి.',
          )}
        </small>
      )}
      {groups.length > 0 && snapshot && (
        <>
          <small>
            {t(
              'Review one customer at a time. Wait for every transaction before approving. To correct a response, dismiss its row and submit a replacement.',
              'ఒక్కో ఖాతాను తనిఖీ చేయండి. ఆమోదానికి ముందు లావాదేవీలన్నీ రావాలి. తప్పు వరుసను పక్కనపెట్టి మళ్లీ నమోదు చేయండి.',
            )}
          </small>
          {groups.length > 5 && (
            <input
              type="search"
              placeholder={t('Find pending customers', 'పెండింగ్ ఖాతాలను వెతకండి')}
              value={term}
              onChange={(e) => {
                search(e.target.value);
                more(8);
              }}
            />
          )}
          {matches.slice(0, limit).map((g) => {
            const ids = g.rows.map((r) => r.id);
            const inReview = selected?.version === snapshot.version && selected.ids[0] === ids[0];
            return (
              <article className="sheet-group" key={ids[0]}>
                <div className="between">
                  <div>
                    <b>{g.name || t('Missing name', 'పేరు లేదు')}</b>
                    <small>
                      {g.contact} · {g.rows.length} {t('responses', 'సమాధానాలు')}
                    </small>
                  </div>
                  {g.book && (
                    <button
                      className="primary"
                      disabled={disabled || failure}
                      onClick={() => {
                        if (
                          g.book &&
                          onReview(structuredClone(g.book), {
                            ids,
                            version: snapshot.version,
                          })
                        ) {
                          setConfig('');
                          configure(false);
                        }
                      }}
                    >
                      {inReview ? t('Reload draft', 'మళ్లీ తెరువు') : t('Review customer', 'ఖాతా తనిఖీ')}
                    </button>
                  )}
                </div>
                {g.error && <small className="sheet-warn">{creditUploadError(g.error, t)}</small>}
                <details>
                  <summary>{t('View responses', 'సమాధానాలు చూడండి')}</summary>
                  {g.rows.map((r) => (
                    <div className="between" key={r.id}>
                      <small>
                        #{r.row} · {r.cells.filter(Boolean).join(' · ')}
                      </small>
                      <button
                        disabled={disabled || failure}
                        onClick={() => {
                          if (
                            confirm(
                              t('Dismiss response', 'సమాధానాన్ని పక్కన పెట్టాలా') +
                                ' #' +
                                r.row +
                                ' · ' +
                                g.name +
                                '? ' +
                                t('This leaves the spreadsheet and accounts unchanged.', 'షీటు, ఖాతాలు మారవు.'),
                            )
                          )
                            void change('dismiss', {
                              ids: [r.id],
                              version: snapshot.version,
                            });
                        }}
                      >
                        {t('Dismiss row', 'వరుస పక్కన పెట్టు')} {r.row}
                      </button>
                    </div>
                  ))}
                </details>
              </article>
            );
          })}
          {matches.length === 0 && <small>{t('No matching customers', 'ఖాతాలు లేవు')}</small>}
          {limit < matches.length && (
            <button onClick={() => more(limit + 8)}>{t('Show more responses', 'మరిన్ని సమాధానాలు')}</button>
          )}
        </>
      )}
    </section>
  );
}
