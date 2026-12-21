import { useState, type FormEvent } from 'react';
import type { SupabaseClient } from '@supabase/supabase-js';
import { Brand, type T } from './kit';
import { money } from './data';
import { Languages, Moon, Sun } from 'lucide-react';

// Match [auth] in supabase/config.toml. Only new passwords use this policy.
export const minimumPasswordLength = 12;
export function validNewPassword(password: string) {
  return (
    Array.from(password).length >= minimumPasswordLength &&
    /[a-z]/.test(password) &&
    /[A-Z]/.test(password) &&
    /[0-9]/.test(password) &&
    /[\x21-\x2f\x3a-\x40\x5b-\x60\x7b-\x7e]/.test(password) // ASCII punctuation, excluding spaces.
  );
}

export function passwordRejection(code: string, t: T) {
  if (code === 'weak_password')
    return t(
      'That password is too weak. Choose a stronger, unique password.',
      'ఈ పాస్‌వర్డ్ బలహీనంగా ఉంది. మరింత బలమైన, ప్రత్యేకమైన పాస్‌వర్డ్ ఎంచుకోండి.',
    );
  if (code === 'same_password')
    return t(
      'Choose a password different from your current one.',
      'ప్రస్తుత పాస్‌వర్డ్‌కు భిన్నమైన పాస్‌వర్డ్ ఎంచుకోండి.',
    );
  return t(
    'Could not continue. Check your details and connection, then try again.',
    'వివరాలు, కనెక్షన్ తనిఖీ చేసి మళ్ళీ ప్రయత్నించండి.',
  );
}

export function Login({
  client,
  t,
  dark,
  language,
  theme,
  ready,
}: {
  client: SupabaseClient | null;
  t: T;
  dark: boolean;
  language: () => void;
  theme: () => void;
  ready: () => void;
}) {
  const [step, set] = useState<'sign' | 'verify' | 'otp' | 'reset'>('sign');
  const [phone, change] = useState(''),
    [password, pw] = useState(''),
    [code, otp] = useState(''),
    [errorCode, show] = useState(''),
    [busy, lock] = useState(false);
  const invalidNewPassword = step === 'reset' && !validNewPassword(password);
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!client || busy || invalidNewPassword) return;
    lock(true);
    show('');
    const digits = phone.replace(/[ ()-]/g, ''),
      number = /^\d{10}$/.test(digits) ? '+91' + digits : digits;
    try {
      if (step === 'sign') {
        const { error } = await client.auth.signInWithPassword({ phone: number, password });
        if (error) throw error;
        ready();
      }
      if (step === 'verify') {
        const { error } = await client.auth.signInWithOtp({
          phone: number,
          options: { shouldCreateUser: true },
        });
        if (error) throw error;
        set('otp');
      }
      if (step === 'otp') {
        const { error } = await client.auth.verifyOtp({ phone: number, token: code, type: 'sms' });
        if (error) throw error;
        pw('');
        set('reset');
      }
      if (step === 'reset') {
        const { error } = await client.auth.updateUser({ password });
        if (error) throw error;
        ready();
      }
    } catch (error) {
      const auth = error as { code?: string; name?: string };
      const rejection = auth?.name === 'AuthWeakPasswordError' ? 'weak_password' : auth?.code;
      show(step === 'reset' && rejection ? rejection : 'unknown');
    } finally {
      lock(false);
    }
  }
  return (
    <div className="login">
      <div className="between">
        <Brand />
        <div className="inline">
          <button onClick={language}>
            <Languages />
            {t('తెలుగు', 'English')}
          </button>
          <button onClick={theme} aria-label={t('Theme', 'థీమ్')}>
            {dark ? <Sun /> : <Moon />}
          </button>
        </div>
      </div>
      <form className="panel stack" onSubmit={submit}>
        <h1>
          {step === 'sign'
            ? t('Sign in', 'లాగిన్')
            : step === 'reset'
              ? t('Set password', 'పాస్‌వర్డ్ పెట్టండి')
              : t('Verify phone', 'ఫోన్ ధృవీకరణ')}
        </h1>
        {!client ? (
          <p>{t('Station connection is not configured.', 'స్టేషన్ కనెక్షన్ అమర్చలేదు.')}</p>
        ) : (
          <>
            {step !== 'reset' && (
              <label>
                {t('Phone number', 'ఫోన్ నంబర్')}
                <input
                  required
                  type="tel"
                  autoComplete="tel"
                  value={phone}
                  readOnly={step === 'otp'}
                  onChange={(e) => change(e.target.value)}
                />
              </label>
            )}
            {(step === 'sign' || step === 'reset') && (
              <label>
                {t('Password', 'పాస్‌వర్డ్')}
                <input
                  required
                  type="password"
                  autoComplete={step === 'sign' ? 'current-password' : 'new-password'}
                  minLength={step === 'reset' ? minimumPasswordLength : 1}
                  aria-describedby={step === 'reset' ? 'new-password-rules' : undefined}
                  aria-invalid={!!password && invalidNewPassword}
                  value={password}
                  onChange={(e) => {
                    pw(e.target.value);
                    show('');
                  }}
                />
              </label>
            )}
            {step === 'reset' && (
              <p id="new-password-rules" className={password && invalidNewPassword ? 'danger' : ''}>
                {t(
                  'Use at least 12 characters with uppercase and lowercase English letters, a number and a symbol such as ! or @.',
                  'కనీసం 12 అక్షరాలు వాడండి. పెద్ద, చిన్న ఆంగ్ల అక్షరాలు, ఒక అంకె, ! లేదా @ వంటి గుర్తు ఉండాలి.',
                )}
              </p>
            )}
            {step === 'otp' && (
              <label>
                {t('Verification code', 'ధృవీకరణ కోడ్')}
                <input
                  required
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  value={code}
                  onChange={(e) => otp(e.target.value)}
                />
              </label>
            )}
            {step === 'verify' && (
              <p>
                {t(
                  'For first access or recovery. Your station must link your verified number.',
                  'మొదటి లాగిన్ లేదా పాస్‌వర్డ్ మార్పు కోసం. స్టేషన్ మీ నంబరును ఖాతాకు జత చేయాలి.',
                )}
              </p>
            )}
            <button className="primary" disabled={busy || invalidNewPassword}>
              {step === 'sign'
                ? t('Sign in', 'లాగిన్')
                : step === 'verify'
                  ? t('Send verification code', 'కోడ్ పంపండి')
                  : t('Continue', 'కొనసాగించు')}
            </button>
            {step !== 'reset' && (
              <button
                className="text"
                type="button"
                disabled={busy}
                onClick={() => {
                  show('');
                  set(step === 'sign' ? 'verify' : 'sign');
                }}
              >
                {step === 'sign'
                  ? t('First login or forgot password?', 'మొదటి లాగినా లేదా పాస్‌వర్డ్ మర్చిపోయారా?')
                  : t('Back to sign in', 'లాగిన్‌కు వెళ్ళండి')}
              </button>
            )}
            {errorCode && (
              <p className="danger" role="alert">
                {passwordRejection(errorCode, t)}
              </p>
            )}
          </>
        )}
      </form>
    </div>
  );
}
export function message(err: unknown, t: T, payment?: number) {
  const reason = String((err as { message?: string })?.message);
  const amount = Number.isSafeInteger(payment) ? money(payment) + ' ' : '';
  if (/BUNK_SUPPLIER_OVERPAYMENT/.test(reason))
    return t(
      `The ${amount}payment exceeds the supplier balance. Check the latest amount due.`,
      `${amount}చెల్లింపు సరఫరాదారు బకాయి కంటే ఎక్కువ. తాజా బకాయి తనిఖీ చేయండి.`,
    );
  if (/RPP_NOTHING_DUE|BUNK_NOTHING_DUE/.test(reason))
    return t(
      `Nothing is due on this account. The ${amount}payment was not recorded.`,
      `ఈ ఖాతాలో బకాయి లేదు. ${amount}చెల్లింపు నమోదు కాలేదు.`,
    );
  if (/RPP_PRINCIPAL_EXCEEDS_DUE/.test(reason))
    return t(
      `The ${amount}payment was declined. The principal entered exceeds the principal still due.`,
      `${amount}చెల్లింపు నమోదు కాలేదు. నమోదు చేసిన అసలు మొత్తం మిగిలిన అసలు బకాయి కంటే ఎక్కువ.`,
    );
  if (/RPP_INTEREST_EXCEEDS_DUE/.test(reason))
    return t(
      `The ${amount}payment was declined. The interest entered exceeds the interest still due.`,
      `${amount}చెల్లింపు నమోదు కాలేదు. నమోదు చేసిన వడ్డీ మిగిలిన వడ్డీ బకాయి కంటే ఎక్కువ.`,
    );
  if (/BUNK_OVERPAYMENT/.test(reason))
    return t(
      `The ${amount}payment exceeds the principal or interest due. Check the latest balance before retrying.`,
      `${amount}చెల్లింపు అసలు లేదా వడ్డీ బకాయి కంటే ఎక్కువ. మళ్లీ ప్రయత్నించే ముందు తాజా బకాయి తనిఖీ చేయండి.`,
    );
  if (/BUNK_INVALID_REPAYMENT/.test(reason))
    return t(
      'Check the account and enter a positive payment amount.',
      'ఖాతాను తనిఖీ చేసి సున్నా కంటే ఎక్కువ మొత్తం నమోదు చేయండి.',
    );
  if (/BUNK_NO_ACCESS/.test(reason))
    return t(
      'No station linked. Ask the owner to link your verified phone.',
      'స్టేషన్ జత కాలేదు. మీ ఫోన్ నంబరును జత చేయమని యజమానిని అడగండి.',
    );
  if (/PRICE_OR_STOCK|PRODUCT_UNAVAILABLE|capacity/.test(reason))
    return t('Check available stock, price and assigned nozzle.', 'నిల్వ, ధర, నాజిల్ తనిఖీ చేయండి.');
  if (/BUNK_QR_INVALID|ROTATE_QR/.test(reason))
    return t('Use a valid, active QR code.', 'చెల్లుబాటు అయ్యే QR కోడ్ వాడండి.');
  if (/VEHICLE_INVALID|VEHICLE_REQUIRED/.test(reason))
    return t(
      'Enter a state or BH vehicle number, such as AP 16 AB 2486 or 24 BH 1234 AA.',
      'రాష్ట్రం లేదా BH వాహనం నంబర్ నమోదు చేయండి. ఉదాహరణకు AP 16 AB 2486 లేదా 24 BH 1234 AA.',
    );
  if (/INSUFFICIENT_CREDIT|DRIVER_LIMIT|MANAGER_LIMIT/.test(reason))
    return t('Amount exceeds the permitted limit.', 'మొత్తం అనుమతి పరిమితి దాటింది.');
  if (/SHIFT_REQUIRED/.test(reason)) return t('Open your nozzle shift first.', 'ముందు మీ షిఫ్ట్ ప్రారంభించండి.');
  if (/DAY_CLOSED/.test(reason)) return t('This business day is closed.', 'ఈ రోజు లావాదేవీలు ముగిశాయి.');
  if (/DAY_PENDING|ACTIVE_FILL/.test(reason))
    return t('Finish active fills and shifts first.', 'అన్ని పెండింగ్ లావాదేవీలు, షిఫ్టులు ముగించండి.');
  if (/REQUEST_EXPIRED/.test(reason))
    return t('Request expired. Start a new request.', 'గడువు ముగిసింది. కొత్త అభ్యర్థన పంపండి.');
  if (/REQUEST_|APPROVAL/.test(reason))
    return t('Approval unavailable. Refresh and check the timer.', 'అనుమతి అందుబాటులో లేదు. గడువు తనిఖీ చేయండి.');
  if (/BUNK_PHONE_NOT_VERIFIED/.test(reason))
    return t('Verify this phone before linking.', 'ముందుగా ఫోన్ ధృవీకరించండి.');
  if (/duplicate|EXISTING/.test(reason))
    return t('Already recorded. Check the reference or phone.', 'ఇప్పటికే నమోదైంది. రిఫరెన్స్ లేదా ఫోన్ చూడండి.');
  if (/fetch|timeout|network|offline/i.test(reason))
    return t(
      'Connection interrupted. Refresh before retrying the same details.',
      'కనెక్షన్ పోయింది. రిఫ్రెష్ చేసి అవే వివరాలతో మళ్ళీ ప్రయత్నించండి.',
    );
  return t('Could not save. Check the details and your permissions.', 'సేవ్ కాలేదు. వివరాలు, అనుమతులు తనిఖీ చేయండి.');
}
