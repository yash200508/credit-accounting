import { useEffect, useState } from 'react';
import { Bell, BellOff, RefreshCw } from 'lucide-react';
import { decimal, money, scaled, type Payload } from './data';
import { Help, Pairs, useApp, type Lang } from './kit';

type Preferences = {
  language: Lang;
  whatsapp: boolean;
  push: boolean;
  usage: null | {
    push: number;
    whatsapp: number;
    failed: number;
    estimatedPaise: number;
    alertPaise: number;
    alert: boolean;
  };
};
const sandbox = new Map<string, Preferences>();
const firebaseConfig = process.env.NEXT_PUBLIC_FIREBASE_CONFIG;
const vapidKey = process.env.NEXT_PUBLIC_FIREBASE_VAPID_KEY;

// Never request permission during navigation, page load, sign-in, or a demo.
async function subscribe() {
  if (
    !firebaseConfig ||
    !vapidKey ||
    !window.isSecureContext ||
    !('Notification' in window) ||
    !('serviceWorker' in navigator)
  )
    throw Error('PUSH_UNAVAILABLE');
  if ((await Notification.requestPermission()) !== 'granted') throw Error('PUSH_PERMISSION');
  const [api, fcm] = await Promise.all([import('firebase/app'), import('firebase/messaging')]);
  if (!(await fcm.isSupported())) throw Error('PUSH_UNAVAILABLE');
  const appName = 'bunkwise-push';
  const app =
    api.getApps().find((a) => a.name === appName) ?? api.initializeApp(JSON.parse(firebaseConfig), appName);
  const registration = await navigator.serviceWorker.getRegistration('/');
  if (!registration?.active) throw Error('PUSH_UNAVAILABLE');
  const token = await fcm.getToken(fcm.getMessaging(app), {
    vapidKey,
    serviceWorkerRegistration: registration,
  });
  if (!token) throw Error('PUSH_UNAVAILABLE');
  return token;
}

export function Alerts() {
  const { t, s, client, owner, lang, toast } = useApp();
  const [prefs, set] = useState<Preferences | null>(null),
    [saving, save] = useState(false);
  const [failed, fail] = useState(false),
    [attempt, retry] = useState(0);
  const stationId = s.stationId,
    actor = s.userId;
  useEffect(() => {
    let current = true;
    fail(false);
    if (!client) {
      set(
        sandbox.get(actor) ?? {
          language: lang,
          whatsapp: false,
          push: false,
          usage: owner
            ? { push: 0, whatsapp: 0, failed: 0, estimatedPaise: 0, alertPaise: 25000, alert: false }
            : null,
        },
      );
      return;
    }
    async function load() {
      try {
        const { data, error } = await client!.rpc('bunk_notifications', {
          action: 'state',
          payload: { stationId },
        });
        if (error || !data) throw Error();
        if (current) set(data);
      } catch {
        if (current) fail(true);
      }
    }
    void load();
    return () => {
      current = false;
    };
  }, [client, stationId, actor, owner, attempt, lang]);

  async function update(payload: Payload, action: 'budget' | 'preferences' = 'preferences', push = false) {
    if (!prefs || saving) return;
    save(true);
    try {
      let next: Preferences;
      if (client) {
        if (push) payload.pushToken = await subscribe();
        const { data, error } = await client.rpc('bunk_notifications', {
          action,
          payload: { ...payload, stationId },
        });
        if (error || !data) throw error ?? Error();
        next = data;
      } else {
        next = { ...prefs };
        if (push) next.push = true;
        if (payload.clearPush) next.push = false;
        if (payload.language === 'te' || payload.language === 'en') next.language = payload.language;
        if (typeof payload.whatsapp === 'boolean') next.whatsapp = payload.whatsapp;
        if (next.usage && typeof payload.alertPaise === 'number')
          next.usage = { ...next.usage, alertPaise: payload.alertPaise };
        sandbox.set(actor, next);
      }
      set(next);
      toast(
        client
          ? t('Alert settings saved', 'హెచ్చరికల సెట్టింగ్‌లు సేవ్ అయ్యాయి')
          : t('Demo setting saved in this tab', 'ఈ ట్యాబ్‌లో డెమో సెట్టింగ్ సేవ్ అయింది'),
      );
    } catch (e) {
      const error = String((e as Error)?.message);
      toast(
        push
          ? t(
              'Check notification permission and push setup, then try again.',
              'నోటిఫికేషన్ అనుమతి, పుష్ సెట్టింగ్‌లు తనిఖీ చేసి మళ్ళీ ప్రయత్నించండి.',
            )
          : error.includes('CONFIRMED_CUSTOMER')
            ? t('Link a verified customer phone first.', 'ముందు ధృవీకరించిన ఖాతాదారు ఫోన్‌ను జత చేయండి.')
            : t('Could not save alert settings.', 'హెచ్చరికల సెట్టింగ్‌లు సేవ్ కాలేదు.'),
        true,
      );
    } finally {
      save(false);
    }
  }
  const usage = prefs?.usage;
  return (
    <section className="panel stack">
      <h2>{t('Alerts', 'హెచ్చరికలు')}</h2>
      {failed ? (
        <>
          <p className="warning">{t('Unable to load alert settings.', 'హెచ్చరికల సెట్టింగ్‌లు తెరవడం సాధ్యం కాలేదు.')}</p>
          <button onClick={() => retry((n) => n + 1)}>
            <RefreshCw />
            {t('Retry', 'మళ్ళీ ప్రయత్నించండి')}
          </button>
        </>
      ) : !prefs ? (
        <p>{t('Loading…', 'లోడ్ అవుతోంది…')}</p>
      ) : (
        <>
          {!client && <Help>{t('Demo only. No messages are sent.', 'ఇది డెమో మాత్రమే. సందేశాలు పంపబడవు.')}</Help>}
          <label>
            {t('Alert language', 'సందేశాల భాష')}
            <select
              disabled={saving}
              value={prefs.language}
              onChange={(e) => void update({ language: e.target.value })}
            >
              <option value="en">English</option>
              <option value="te">తెలుగు</option>
            </select>
          </label>
          {s.role !== 'DRIVER' && (
            <>
              <div className="between">
                <b>{t('Push notifications', 'పుష్ నోటిఫికేషన్లు')}</b>
                <span className="pill">{prefs.push ? t('On', 'ఆన్') : t('Off', 'ఆఫ్')}</span>
              </div>
              <small>
                {t(
                  'One device per station. Enabling push here replaces your previous device.',
                  'ప్రతి స్టేషన్‌కు ఒక పరికరం. ఇక్కడ ఆన్ చేస్తే పాత పరికరానికి సందేశాలు ఆగుతాయి.',
                )}
              </small>
              <div className="inline">
                <button disabled={saving} onClick={() => void update({}, 'preferences', true)}>
                  <Bell />
                  {t('Enable on this device', 'ఈ పరికరంలో ఆన్ చేయండి')}
                </button>
                {prefs.push && (
                  <button disabled={saving} onClick={() => void update({ clearPush: true })}>
                    <BellOff />
                    {t('Turn off', 'ఆఫ్ చేయండి')}
                  </button>
                )}
              </div>
            </>
          )}
          {s.role === 'CUSTOMER' && (
            <>
              <b>{t('WhatsApp credit alerts', 'వాట్సాప్ అరువు హెచ్చరికలు')}</b>
              <p>
                {t(
                  'Send approval requests, receipts, repayments and overdue reminders to my verified number on WhatsApp.',
                  'అనుమతి అభ్యర్థనలు, రసీదులు, చెల్లింపుల వివరాలు, బకాయి రిమైండర్లు ధృవీకరించిన నా వాట్సాప్ నంబర్‌కు పంపండి.',
                )}
              </p>
              <button
                disabled={saving}
                aria-pressed={prefs.whatsapp}
                onClick={() => void update({ whatsapp: !prefs.whatsapp })}
              >
                {prefs.whatsapp
                  ? t('Stop WhatsApp alerts', 'వాట్సాప్ హెచ్చరికలు ఆపండి')
                  : t('Allow WhatsApp alerts', 'వాట్సాప్ హెచ్చరికలకు అనుమతించండి')}
              </button>
            </>
          )}
          {owner && usage && (
            <>
              <h3>{t('Messaging this month', 'ఈ నెల సందేశాలు')}</h3>
              <Pairs
                rows={[
                  [t('Push sent', 'పుష్ పంపినవి'), usage.push],
                  ['WhatsApp', usage.whatsapp],
                  [t('Failed', 'విఫలమైనవి'), usage.failed],
                  [t('Estimated WhatsApp cost', 'అంచనా వాట్సాప్ ఖర్చు'), money(usage.estimatedPaise)],
                ]}
              />
              {usage.alert && (
                <p className="warning">{t('Spending alert threshold reached.', 'ఖర్చు హెచ్చరిక పరిమితికి చేరింది.')}</p>
              )}
              <form
                className="stack"
                key={usage.alertPaise}
                onSubmit={(e) => {
                  e.preventDefault();
                  const value = scaled(String(new FormData(e.currentTarget).get('budget')));
                  if (value === null || value > 100000000) {
                    toast(t('Enter ₹0 to ₹10,00,000.', '₹0 నుంచి ₹10,00,000 వరకు నమోదు చేయండి.'), true);
                    return;
                  }
                  void update({ alertPaise: value }, 'budget');
                }}
              >
                <label>
                  {t('Spending alert (₹)', 'ఖర్చు హెచ్చరిక (₹)')}
                  <input
                    name="budget"
                    required
                    inputMode="decimal"
                    defaultValue={decimal(usage.alertPaise)}
                  />
                </label>
                <Help>
                  {t(
                    'Alerts do not stop messages. Enter 0 to disable the alert. Estimates exclude OTP and tax.',
                    'హెచ్చరికతో సందేశాలు ఆగవు. హెచ్చరిక ఆపడానికి 0 ఇవ్వండి. అంచనాలో OTP, పన్నులు లేవు.',
                  )}
                </Help>
                <button disabled={saving}>{t('Save alert', 'హెచ్చరిక సేవ్ చేయండి')}</button>
              </form>
            </>
          )}
        </>
      )}
    </section>
  );
}
