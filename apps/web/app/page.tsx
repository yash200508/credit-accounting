'use client';
import { useState, useRef, useEffect, useCallback } from 'react';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import {
  Bell,
  Languages,
  Moon,
  Sun,
  ChevronDown,
  Menu,
  X,
  LayoutGrid,
  ReceiptText,
  Users,
  ChartNoAxesCombined,
  ScanLine,
  Clock3,
  QrCode,
  UserRound,
  RefreshCw,
  AlertTriangle,
} from 'lucide-react';
import { App, Brand, initials, roles, label, tr, type View, type Route, type Lang, type Mode } from './kit';
import { approvalDeadline, expireRequests, type Role, type State, type Payload } from './data';
import type { Demo } from './demo';
import { Login, message } from './auth';
import { Overview } from './overview';
import { Preapprove } from './advances';
import { PaperRegister } from './paper-register';
import { CreditBooks } from './credit-books';
import { Sale, Requests, RequestDetail, Receipt, Sales, MyQR } from './sale';
import { Accounts, Account, BookForm, Payments } from './accounts';
import { Stock, Shifts, Reports, Team, Settings, Expenses } from './ops';

const demoMode = process.env.NEXT_PUBLIC_DEMO_MODE === '1';
const initial: Route = { view: 'home' };
const pages = {
  home: Overview,
  paper: PaperRegister,
  creditBooks: CreditBooks,
  advance: Preapprove,
  sales: Sales,
  accounts: Accounts,
  account: Account,
  stock: Stock,
  shifts: Shifts,
  reports: Reports,
  sale: Sale,
  scan: Sale,
  fill: Sale,
  request: RequestDetail,
  requests: Requests,
  receipt: Receipt,
  qr: MyQR,
  settings: Settings,
  form: BookForm,
  repay: BookForm,
  expenses: Expenses,
  team: Team,
  payments: Payments,
};
type Feed = 'bills' | 'entries' | 'shifts';

function denied(error: unknown) {
  const e = error as { code?: string; message?: string };
  return /BUNK_NO_ACCESS|BUNK_AUTH_REQUIRED|JWT expired|PGRST30[123]/i.test([e?.code, e?.message].join(' '));
}

export default function Station() {
  const [lang, setLang] = useState<Lang>('en'),
    [mode, setMode] = useState<Mode>('system'),
    [night, setNight] = useState(false);
  const [snapshot, update] = useState<State | null>(null),
    [path, routeTo] = useState<Route[]>([initial]),
    [menu, open] = useState(false);
  const s = snapshot && expireRequests(snapshot);
  const [ready, init] = useState(false),
    [signed, login] = useState(false),
    [leaving, signingOut] = useState(false),
    [busy, working] = useState(false);
  const [notice, notify] = useState({ msg: '', bad: false }),
    [qr, setQr] = useState(''),
    [offline, setOffline] = useState(false);
  const demo = useRef<Demo | null>(null),
    client = useRef<SupabaseClient | null>(null),
    station = useRef(''),
    currentRole = useRef<Role | null>(null),
    generation = useRef(0),
    seq = useRef(0),
    lock = useRef(false),
    keys = useRef(new Map<string, string>());
  const moreFlags = useRef(new Set<Feed>()),
    user = useRef(''),
    lng = useRef(lang);
  const dark = mode === 'dark' || (mode === 'system' && night),
    t = tr(lang),
    route = path.at(-1)!;
  useEffect(() => {
    const m = matchMedia('(prefers-color-scheme: dark)');
    const sync = () => setNight(m.matches);
    sync();
    m.addEventListener('change', sync);
    const online = () => setOffline(!navigator.onLine);
    online();
    window.addEventListener('online', online);
    window.addEventListener('offline', online);
    setLang(localStorage.getItem('lang') === 'te' ? 'te' : 'en');
    const pref = localStorage.getItem('mode');
    if (pref === 'dark' || pref === 'light') setMode(pref);
    let active = true,
      disconnect = () => {};
    async function connect() {
      if (demoMode) {
        const { Demo } = await import('./demo');
        if (!active) return;
        demo.current = new Demo();
        login(true);
      } else {
        const url = process.env.NEXT_PUBLIC_SUPABASE_URL,
          key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
        if (
          url &&
          key?.startsWith('sb_publishable_') &&
          URL.canParse(url) &&
          (new URL(url).protocol === 'https:' ||
            (new URL(url).protocol === 'http:' && ['localhost', '127.0.0.1'].includes(new URL(url).hostname)))
        ) {
          const api = (client.current = createClient(url, key, {
            auth: { detectSessionInUrl: false },
          }));
          const { data } = api.auth.onAuthStateChange((event, session) => {
            if (!active) return;
            const changed = !!user.current && session?.user.id !== user.current;
            if (event === 'SIGNED_OUT' || changed) {
              reset();
              login(false);
            }
            user.current = session?.user.id || '';
            if (event === 'INITIAL_SESSION') login(!!session);
          });
          disconnect = () => data.subscription.unsubscribe();
        }
      }
      if (active) init(true);
    }
    void connect();
    if (
      process.env.NODE_ENV === 'production' &&
      location.protocol !== 'file:' &&
      'serviceWorker' in navigator
    )
      void navigator.serviceWorker.register('/sw.js').catch(() => {});
    return () => {
      active = false;
      disconnect();
      m.removeEventListener('change', sync);
      window.removeEventListener('online', online);
      window.removeEventListener('offline', online);
    };
  }, []);
  useEffect(() => {
    lng.current = lang;
    document.documentElement.lang = lang;
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
    if (ready) {
      localStorage.setItem('mode', mode);
      localStorage.setItem('lang', lang);
    }
  }, [ready, lang, mode, dark]);
  useEffect(() => {
    if (!notice.msg || notice.bad) return;
    const id = setTimeout(() => notify({ msg: '', bad: false }), 3300);
    return () => clearTimeout(id);
  }, [notice]);
  function toast(msg: string, bad = false) {
    notify({ msg, bad });
  }
  function reset() {
    seq.current++;
    generation.current++;
    station.current = '';
    currentRole.current = null;
    keys.current.clear();
    moreFlags.current.clear();
    setQr('');
    routeTo([initial]);
    update(null);
    toast('');
    open(false);
  }
  const call = useCallback(async (action: string, payload: Payload) => {
    if (demo.current) return await demo.current.call(action, payload);
    if (!navigator.onLine || !client.current) throw Error('offline');
    const { data, error } =
      action === 'link_paper_phone'
        ? await client.current.rpc('bunk_link_paper_phone', { payload })
        : await client.current.rpc('bunk', { action, payload });
    if (error) throw error;
    return data;
  }, []);
  function failure(e: unknown, amount?: number) {
    if (denied(e)) reset();
    toast(message(e, tr(lng.current), amount), true);
  }
  const refresh = useCallback(
    async (quiet = false) => {
      const current = ++seq.current;
      try {
        const next = (await call('state', station.current ? { stationId: station.current } : {})) as State;
        if (current !== seq.current) return;
        if (
          !next?.stationId ||
          !roles.includes(next.role) ||
          (!demoMode && (!user.current || user.current !== next.userId)) ||
          (station.current && next.stationId !== station.current)
        )
          throw Error('BUNK_NO_ACCESS');
        if (currentRole.current && currentRole.current !== next.role) reset();
        station.current = next.stationId;
        currentRole.current = next.role;
        moreFlags.current = new Set(
          (['bills', 'entries', 'shifts'] as Feed[]).filter((k) => next[k].length >= 300),
        );
        update(expireRequests(next));
        if (!quiet) toast('');
      } catch (e) {
        if (current === seq.current) failure(e);
      }
    },
    [call],
  );
  useEffect(() => {
    if (signed) void refresh();
  }, [signed, refresh]);
  // One small identity check per visible workstation, independent of the
  // potentially large history feed. Every write is re-authorized by the RPC.
  useEffect(() => {
    if (!signed || demoMode || !snapshot) return;
    let active = true,
      checking = false;
    const check = async () => {
      if (checking || document.hidden || !navigator.onLine || lock.current) return;
      checking = true;
      const version = generation.current;
      try {
        const identity = await call('access', {
          stationId: snapshot.stationId,
        });
        if (!active || generation.current !== version) return;
        if (
          identity?.userId !== snapshot.userId ||
          identity?.stationId !== snapshot.stationId ||
          identity?.role !== snapshot.role
        ) {
          reset();
          void refresh();
        }
      } catch (error) {
        if (active && generation.current === version && denied(error)) failure(error);
      } finally {
        checking = false;
      }
    };
    const timer = setInterval(check, 30000);
    window.addEventListener('online', check);
    window.addEventListener('pageshow', check);
    document.addEventListener('visibilitychange', check);
    return () => {
      active = false;
      clearInterval(timer);
      window.removeEventListener('online', check);
      window.removeEventListener('pageshow', check);
      document.removeEventListener('visibilitychange', check);
    };
  }, [signed, snapshot?.stationId, snapshot?.userId, snapshot?.role, call, refresh]);
  useEffect(() => {
    if (!snapshot) return;
    const nearest = Math.min(...snapshot.requests.map(approvalDeadline));
    if (!Number.isFinite(nearest)) return;
    let timer: ReturnType<typeof setTimeout>;
    // One timer per station, including in demo mode. Check again on resume
    // because the browser can suspend timers while a phone is locked.
    const check = () => {
      clearTimeout(timer);
      if (document.hidden) return;
      const delay = nearest - Date.now();
      if (delay > 0) {
        timer = setTimeout(check, delay);
        return;
      }
      update((current) => current && expireRequests(current));
      if (!lock.current && (demoMode || navigator.onLine)) void refresh(true);
    };
    check();
    document.addEventListener('visibilitychange', check);
    window.addEventListener('pageshow', check);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', check);
      window.removeEventListener('pageshow', check);
    };
  }, [snapshot, refresh]);
  useEffect(() => {
    if (!signed || demoMode || !s) return;
    // Only fetch while waiting for a decision or looking at the approval inbox.
    const poll =
      route.view === 'request' ||
      route.view === 'requests' ||
      (s.role === 'CUSTOMER' && ['home', 'qr'].includes(route.view));
    if (!poll) return;
    const id = setInterval(
      () => {
        if (!lock.current && !document.hidden && navigator.onLine) void refresh(true);
      },
      route.view === 'request' ? 6000 : 25000,
    );
    return () => clearInterval(id);
  }, [s, route, signed, refresh]);
  function canLeaveBook() {
    return (
      route.view !== 'creditBooks' ||
      !document.querySelector('[data-credit-dirty="true"]') ||
      confirm(
        t(
          'Discard the unsaved customer draft? Cancel to save it first.',
          'భద్రపరచని ఖాతా ముసాయిదాను తొలగించాలా? ముందుగా భద్రపరచడానికి రద్దు చేయండి.',
        ),
      )
    );
  }
  function go(view: View, id?: string, extra?: string, due?: Route['due']) {
    if (view !== route.view && !canLeaveBook()) return;
    open(false);
    routeTo((p) => (view === 'home' ? [initial] : [...p.slice(-16), { view, id, extra, due }]));
    window.scrollTo(0, 0);
  }
  function back() {
    if (!canLeaveBook()) return;
    routeTo((p) => (p.length > 1 ? p.slice(0, -1) : [initial]));
    window.scrollTo(0, 0);
  }
  async function run(a: string, p: Payload = {}): Promise<Payload | null> {
    if (!s || lock.current) return null;
    // Recheck at the click, including after a confirmation prompt that paused timers.
    if (['decide', 'start_fill', 'cancel_fill'].includes(a)) {
      const row = s.requests.find((r) => r.id === p.id);
      if (row && (row.status === 'EXPIRED' || approvalDeadline(row) <= Date.now())) {
        update((current) => current && expireRequests(current));
        toast(message(Error('BUNK_REQUEST_EXPIRED'), t), true);
        if (demoMode || navigator.onLine) void refresh(true);
        return null;
      }
    }
    lock.current = true;
    working(true);
    toast('');
    const who = s.userId,
      sessionVersion = generation.current,
      st = s.stationId;
    const payload: Payload = { ...p, stationId: st },
      fingerprint = JSON.stringify([who, a, payload]);
    const read = ['lookup', 'find_advance', 'paper_review', 'paper_archive', 'credit_book_review'].includes(
      a,
    );
    if (!read) {
      if (a === 'issue_qr' || !keys.current.has(fingerprint))
        keys.current.set(fingerprint, crypto.randomUUID());
      payload.key = keys.current.get(fingerprint);
    }
    try {
      const result = await call(a, payload);
      if (sessionVersion !== generation.current || st !== station.current) return null;
      keys.current.delete(fingerprint);
      if (!read) {
        toast(t('Saved', 'సేవ్ అయింది'));
        await refresh(true);
      }
      return sessionVersion === generation.current ? result : null;
    } catch (e) {
      if (sessionVersion !== generation.current) return null;
      const reason = String((e as Error)?.message);
      const amount = a === 'repay' ? Number(p.principal) + Number(p.interest) : Number(p.amount);
      failure(e, amount);
      if (
        /REQUEST_EXPIRED|REQUEST_UNAVAILABLE|ADVANCE_UNAVAILABLE|BALANCE_CHANGED|OVERPAYMENT|EXCEEDS_DUE|NOTHING_DUE/.test(
          reason,
        )
      )
        await refresh(true);
      return null;
    } finally {
      working(false);
      lock.current = false;
    }
  }
  async function more(kind: Feed) {
    if (!s || lock.current) return;
    const last = s[kind].at(-1);
    if (!last) return;
    const version = ++seq.current;
    lock.current = true;
    working(true);
    try {
      const page = (await call('state', {
        stationId: station.current,
        before: last.at,
      })) as State;
      if (
        version === seq.current &&
        s.userId === page.userId &&
        s.role === page.role &&
        s.stationId === page.stationId
      ) {
        if (page[kind].length < 300) moreFlags.current.delete(kind);
        update({ ...s, [kind]: [...s[kind], ...page[kind]] });
      } else if (version === seq.current) failure(Error('BUNK_NO_ACCESS'));
    } catch (e) {
      if (version === seq.current) failure(e);
    } finally {
      lock.current = false;
      working(false);
    }
  }
  const toggleLang = () => setLang(lang === 'en' ? 'te' : 'en'),
    theme = () => setMode(dark ? 'light' : 'dark');
  async function logout() {
    if (!canLeaveBook()) return;
    const st = station.current;
    signingOut(true);
    reset();
    login(false);
    const api = client.current;
    try {
      if (api && st && navigator.onLine)
        await api
          .rpc('bunk_notifications', {
            action: 'preferences',
            payload: { stationId: st, clearPush: true },
          })
          .abortSignal(AbortSignal.timeout(3500));
    } finally {
      try {
        await api?.auth.signOut({ scope: 'local' });
      } finally {
        signingOut(false);
      }
    }
  }
  if (!ready || leaving)
    return (
      <div className="center loading">
        <Brand />
      </div>
    );
  if (!signed)
    return (
      <Login
        client={client.current}
        t={t}
        language={toggleLang}
        dark={dark}
        theme={theme}
        ready={() => login(true)}
      />
    );
  if (!s)
    return (
      <div className="center loading stack">
        <Brand />
        {notice.msg && (
          <>
            <h1>{t('Station access', 'స్టేషన్ అనుమతులు')}</h1>
            <p role="alert">{notice.msg}</p>
            <button
              className="primary"
              onClick={() => {
                toast('');
                void refresh();
              }}
            >
              {t('Check access', 'అనుమతి తనిఖీ చేయండి')}
            </button>
            <button onClick={demoMode ? () => window.location.reload() : logout}>
              {demoMode ? t('Reset demo', 'డెమో రీసెట్') : t('Sign out', 'లాగ్ అవుట్')}
            </button>
            <button
              className="text"
              onClick={() => {
                toggleLang();
                void refresh();
              }}
            >
              {t('తెలుగు', 'English')}
            </button>
          </>
        )}
      </div>
    );
  const owner = s.role === 'OWNER',
    admin = owner || s.role === 'MANAGER',
    staff = admin || s.role === 'ATTENDANT';
  const nav: [View, string, typeof LayoutGrid][] = [
    [
      'home',
      staff ? t('Station', 'స్టేషన్') : s.role === 'DRIVER' ? t('Home', 'ముఖ్య పేజీ') : t('My account', 'నా ఖాతా'),
      LayoutGrid,
    ],
    ['sales', staff ? t('Sales', 'అమ్మకాలు') : t('My bills', 'నా బిల్లులు'), ReceiptText],
    admin
      ? ['accounts', t('Accounts', 'ఖాతాలు'), Users]
      : staff
        ? ['scan', t('Scan QR', 'స్కాన్'), ScanLine]
        : ['qr', t('My QR', 'నా QR'), QrCode],
    admin
      ? ['reports', t('Reports', 'నివేదికలు'), ChartNoAxesCombined]
      : staff
        ? ['shifts', t('My shift', 'నా షిఫ్ట్'), Clock3]
        : ['requests', t('Requests', 'అభ్యర్థనలు'), Clock3],
  ];
  const tabs: [View, string, typeof LayoutGrid][] = admin
    ? [
        ...nav.slice(0, 3),
        ['stock', t('Stock', 'నిల్వ'), LayoutGrid],
        ['shifts', t('Shifts', 'షిఫ్టులు'), Clock3],
        nav[3],
      ]
    : nav;
  const renderTabs = (items: typeof nav) =>
    items.map(([v, n, Icon]) => (
      <button key={v} className={route.view === v ? 'selected' : ''} onClick={() => go(v)}>
        <Icon />
        {n}
      </button>
    ));
  const Page = pages[route.view],
    pending = s.requests.filter((q) => ['PENDING', 'APPROVED', 'DISPENSING'].includes(q.status));
  const pref = (
    <>
      <div className="switch">
        <button aria-label="Light" aria-pressed={!dark} onClick={() => setMode('light')}>
          <Sun />
        </button>
        <button aria-label="Dark" aria-pressed={dark} onClick={() => setMode('dark')}>
          <Moon />
        </button>
      </div>
      <button className="language text" onClick={toggleLang}>
        <Languages />
        {lang === 'en' ? 'EN' : 'తె'}
        <ChevronDown size={14} />
      </button>
    </>
  );
  const choose = demoMode && (
    <select
      aria-label="Demo role"
      className="demo"
      disabled={busy}
      value={s.role}
      onChange={(e) => {
        if (!canLeaveBook()) return;
        demo.current!.role = e.target.value as Role;
        reset();
        void refresh();
      }}
    >
      {roles.map((r) => (
        <option value={r} key={r}>
          {t('Demo', 'డెమో')} · {label(t, r)}
        </option>
      ))}
    </select>
  );
  return (
    <App.Provider
      value={{
        s,
        t,
        route,
        go,
        lang,
        run,
        client: client.current,
        back,
        toast,
        busy,
        refresh: () => void refresh(),
        more,
        hasMore: (k) => moreFlags.current.has(k),
        admin,
        staff,
        owner,
        qr,
        setQr,
        mode,
        setMode,
        toggleLang,
        logout,
        demoToken: demo.current?.driverToken,
      }}
    >
      <header>
        <div className="top">
          <button className="text logo" onClick={() => go('home')}>
            <Brand />
          </button>
          <nav>{renderTabs(tabs)}</nav>
          <div className="headTools">{pref}</div>
          <button className="text bell" aria-label={t('Requests', 'అభ్యర్థనలు')} onClick={() => go('requests')}>
            <Bell />
            {pending.length > 0 && <i />}
          </button>
          <div className="profile inline">
            <button
              className="text"
              aria-label={t('Profile', 'ప్రొఫైల్')}
              aria-expanded={menu}
              onClick={() => open(!menu)}
            >
              <span className="avatar">{initials(s.name)}</span>
            </button>
            <div>
              <button className="text" onClick={() => open(!menu)}>
                <b>{s.name}</b>
              </button>
              {choose || <small>{label(t, s.role)}</small>}
            </div>
            <button className="text" aria-label={t('Menu', 'మెనూ')} onClick={() => open(!menu)}>
              <ChevronDown size={16} />
            </button>
          </div>
          <button className="text mobile" onClick={() => open(!menu)} aria-label={t('Menu', 'మెనూ')}>
            <Menu />
          </button>
        </div>
      </header>
      {menu && (
        <>
          <button className="backdrop" aria-label="Close" onClick={() => open(false)} />
          <aside className="panel stack">
            <div className="between">
              <div>
                <b>{s.name}</b>
                <small>
                  {label(t, s.role)} · {s.station}
                </small>
              </div>
              <button className="icon" onClick={() => open(false)}>
                <X />
              </button>
            </div>
            <div className="mobile inline">{pref}</div>
            {demoMode && <div className="mobile">{choose}</div>}
            {s.stations.length > 1 && (
              <select
                aria-label="Station"
                value={s.stationId}
                onChange={(e) => {
                  if (!canLeaveBook()) return;
                  reset();
                  station.current = e.target.value;
                  void refresh();
                }}
              >
                {s.stations.map((v) => (
                  <option value={v.id} key={v.id}>
                    {v.name}
                  </option>
                ))}
              </select>
            )}
            {owner && <button onClick={() => go('creditBooks')}>{t('Paper books', 'పాత ఖాతా పుస్తకాలు')}</button>}
            {owner && s.bookOpening && (
              <button onClick={() => go('paper')}>{t('Station opening archive', 'స్టేషన్ ప్రారంభ రికార్డు')}</button>
            )}
            <button onClick={() => go('settings')}>
              <UserRound />
              {t('Settings & alerts', 'సెట్టింగ్‌లు, హెచ్చరికలు')}
            </button>
            {admin && (
              <>
                <button onClick={() => go('team')}>{t('Team & access', 'సిబ్బంది, అనుమతులు')}</button>
                <button onClick={() => go('expenses')}>
                  {t('Expenses & suppliers', 'ఖర్చులు, సరఫరాదారులు')}
                </button>
                <button onClick={() => go('stock')}>{t('Fuel stock', 'ఇంధన నిల్వ')}</button>
                <button onClick={() => go('shifts')}>{t('Shifts', 'షిఫ్టులు')}</button>
              </>
            )}
            {staff && (
              <button onClick={() => go('scan', undefined, 'repay')}>
                {t('Collect via QR', 'QR చెల్లింపు')}
              </button>
            )}
            <button
              onClick={() => {
                open(false);
                void refresh();
              }}
            >
              <RefreshCw />
              {t('Refresh', 'రిఫ్రెష్')}
            </button>
            {
              <button onClick={demoMode ? () => window.location.reload() : logout}>
                {demoMode ? t('Reset demo', 'డెమో రీసెట్') : t('Sign out', 'లాగ్ అవుట్')}
              </button>
            }
          </aside>
        </>
      )}
      <main
        className={
          ['sale', 'scan', 'request', 'fill', 'receipt', 'advance'].includes(route.view) ? 'focused' : ''
        }
        key={s.userId + s.stationId + JSON.stringify(route)}
      >
        {offline && (
          <p className="warning">
            {demoMode
              ? t('Offline demo · Sample data resets on reload', 'ఆఫ్‌లైన్ డెమో · మళ్లీ తెరిస్తే నమూనా డేటా రీసెట్ అవుతుంది')
              : t('Offline. Reconnect before posting.', 'ఇంటర్నెట్ కనెక్షన్ అవసరం.')}
          </p>
        )}
        <Page />
      </main>
      <nav className="bottom">{renderTabs(nav)}</nav>
      {notice.msg && (
        <button role="alert" className={'toast ' + (notice.bad ? 'bad' : '')} onClick={() => toast('')}>
          {notice.bad && <AlertTriangle />}
          {notice.msg}
          <X size={17} />
        </button>
      )}
    </App.Provider>
  );
}
