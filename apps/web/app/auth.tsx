import { useRef, useState, type FormEvent } from 'react';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { Brand, type T } from './kit';
import { money, stationPhone } from './data';
import { Eye, EyeOff, Languages, Moon, Sun } from 'lucide-react';

const emailOnly = process.env.NEXT_PUBLIC_TEST_EMAIL_ONLY === '1';

// Isolate the session created by verifyOtp. Reloading or closing the recovery
// form must never restore that temporary session as a signed-in workstation.
function verificationClient() {
  return createClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      auth: {
        storageKey: 'station-verification-' + crypto.randomUUID(),
        persistSession: false,
        detectSessionInUrl: false,
        autoRefreshToken: false,
      },
    },
  );
}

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
  if (code === 'phone')
    return t(
      'Enter a 10-digit mobile number or use + and the country code.',
      '10 అంకెల ఫోన్ నంబర్ లేదా +తో దేశం కోడ్ నమోదు చేయండి.',
    );
  if (code === 'invalid_credentials')
    return t('Check your sign-in details and password.', 'లాగిన్ వివరాలు, పాస్‌వర్డ్ తనిఖీ చేయండి.');
  if (code === 'otp_expired' || code === 'bad_code')
    return t(
      'This code is incorrect or has expired. Check it or request a new one.',
      'కోడ్ తప్పు లేదా గడువు ముగిసింది. తనిఖీ చేయండి లేదా కొత్త కోడ్ కోరండి.',
    );
  if (code === 'over_request_rate_limit' || code === 'over_sms_send_rate_limit')
    return t(
      'Too many attempts. Wait a minute before trying again.',
      'చాలా ప్రయత్నాలు చేశారు. ఒక నిమిషం తర్వాత మళ్లీ ప్రయత్నించండి.',
    );
  if (code === 'signup_disabled' || code === 'phone_provider_disabled' || code === 'sms_send_failed')
    return t(
      'Phone verification is unavailable. Contact your station owner.',
      'ఫోన్ ధృవీకరణ అందుబాటులో లేదు. స్టేషన్ యజమానిని సంప్రదించండి.',
    );
  if (code === 'weak_password')
    return t(
      'That password is too weak. Choose a stronger, unique password.',
      'ఈ పాస్‌వర్డ్ బలహీనంగా ఉంది. మరింత బలమైన, ప్రత్యేకమైన పాస్‌వర్డ్ ఎంచుకోండి.',
    );
  if (code === 'same_password')
    return t('Choose a password different from your current one.', 'ప్రస్తుత పాస్‌వర్డ్‌కు భిన్నమైన పాస్‌వర్డ్ ఎంచుకోండి.');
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
  const [email, useEmail] = useState(emailOnly),
    [address, setAddress] = useState(''),
    [first, firstAccess] = useState(false),
    [visible, reveal] = useState(false);
  const verification = useRef<SupabaseClient | null>(null);
  const [phone, change] = useState(''),
    [password, pw] = useState(''),
    [code, otp] = useState(''),
    [errorCode, show] = useState(''),
    [busy, lock] = useState(false);
  const invalidNewPassword = step === 'reset' && !validNewPassword(password);
  function clearForm() {
    const temporary = verification.current;
    verification.current = null;
    if (temporary) void temporary.auth.signOut({ scope: 'local' }).catch(() => {});
    pw('');
    otp('');
    reveal(false);
    show('');
    set('sign');
  }
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!client || busy || invalidNewPassword) return;
    const number = stationPhone(phone);
    if (!email && !number) return show('phone');
    lock(true);
    show('');
    try {
      if (step === 'sign') {
        const { error } = await client.auth.signInWithPassword(
          email ? { email: address.trim(), password } : { phone: number!, password },
        );
        if (error) throw error;
        ready();
      }
      if (step === 'verify') {
        const auth = (verification.current ??= verificationClient());
        const { error } = await auth.auth.signInWithOtp({
          phone: number!,
          options: { shouldCreateUser: first },
        });
        if (error) throw error;
        set('otp');
      }
      if (step === 'otp') {
        const { error } = await verification.current!.auth.verifyOtp({
          phone: number!,
          token: code.trim(),
          type: 'sms',
        });
        if (error) throw error;
        otp('');
        pw('');
        reveal(false);
        set('reset');
      }
      if (step === 'reset') {
        const { error } = await verification.current!.auth.updateUser({
          password,
        });
        if (error) throw error;
        clearForm();
        const signIn = await client.auth.signInWithPassword({
          phone: number!,
          password,
        });
        if (signIn.error) throw signIn.error;
        ready();
      }
    } catch (error) {
      const auth = error as { code?: string; name?: string };
      const rejection = auth?.name === 'AuthWeakPasswordError' ? 'weak_password' : auth?.code;
      show(step === 'otp' && rejection === 'invalid_credentials' ? 'bad_code' : rejection || 'unknown');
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
              : first
                ? t('First login', 'మొదటి లాగిన్')
                : t('Reset password', 'పాస్‌వర్డ్ మార్చండి')}
        </h1>
        {!client ? (
          <p>{t('Station connection is not configured.', 'స్టేషన్ కనెక్షన్ అమర్చలేదు.')}</p>
        ) : (
          <>
            {step === 'sign' && (
              <>
                <p className="signin-help">
                  {emailOnly
                    ? t(
                        'Test station · Use your assigned test email. Use sample data only.',
                        'పరీక్ష స్టేషన్ · మీకు ఇచ్చిన టెస్ట్ ఇమెయిల్, నమూనా డేటా మాత్రమే వాడండి.',
                      )
                    : t(
                        'Use your station account. Your assigned role opens automatically.',
                        'స్టేషన్ ఖాతాతో లాగిన్ అవ్వండి. మీ పాత్రకు తగిన పేజీ తెరుచుకుంటుంది.',
                      )}
                </p>
                {!emailOnly && (
                  <div className="segments">
                    <button
                      type="button"
                      aria-pressed={!email}
                      disabled={busy}
                      onClick={() => {
                        clearForm();
                        useEmail(false);
                      }}
                    >
                      {t('Phone', 'ఫోన్')}
                    </button>
                    <button
                      type="button"
                      aria-pressed={email}
                      disabled={busy}
                      onClick={() => {
                        clearForm();
                        useEmail(true);
                      }}
                    >
                      {t('Email', 'ఇమెయిల్')}
                    </button>
                  </div>
                )}
              </>
            )}
            {email && step === 'sign' && (
              <label>
                {t('Email address', 'ఇమెయిల్ చిరునామా')}
                <input
                  type="email"
                  autoComplete="username"
                  required
                  readOnly={busy}
                  value={address}
                  onChange={(e) => {
                    setAddress(e.target.value);
                    show('');
                  }}
                />
              </label>
            )}
            {!email && step !== 'reset' && (
              <label>
                {t('Phone number', 'ఫోన్ నంబర్')}
                <input
                  required
                  type="tel"
                  autoComplete="tel"
                  value={phone}
                  readOnly={busy || step === 'otp'}
                  onChange={(e) => {
                    change(e.target.value);
                    show('');
                  }}
                />
              </label>
            )}
            {(step === 'sign' || step === 'reset') && (
              <div className="password-field">
                <label htmlFor="station-password">{t('Password', 'పాస్‌వర్డ్')}</label>
                <div>
                  <input
                    id="station-password"
                    required
                    readOnly={busy}
                    type={visible ? 'text' : 'password'}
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
                  <button
                    type="button"
                    className="icon"
                    aria-pressed={visible}
                    aria-label={
                      visible ? t('Hide password', 'పాస్‌వర్డ్ దాచండి') : t('Show password', 'పాస్‌వర్డ్ చూపండి')
                    }
                    onClick={() => reveal(!visible)}
                  >
                    {visible ? <EyeOff /> : <Eye />}
                  </button>
                </div>
              </div>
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
                  readOnly={busy}
                  onChange={(e) => {
                    otp(e.target.value);
                    show('');
                  }}
                />
              </label>
            )}
            {step === 'verify' && (
              <p>
                {first
                  ? t(
                      'Register your mobile number with a verification code. Set a password, then ask the station to link your verified number.',
                      'కోడ్‌తో మొబైల్ నంబర్ ధృవీకరించి పాస్‌వర్డ్ పెట్టండి. మీ నంబర్‌ను జత చేయమని స్టేషన్‌ను అడగండి.',
                    )
                  : t(
                      'Enter the mobile number already linked to your account.',
                      'మీ ఖాతాకు జత చేసిన మొబైల్ నంబర్ నమోదు చేయండి.',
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
            {step === 'sign' && !email && (
              <div className="between signin-links">
                <button
                  type="button"
                  className="text"
                  disabled={busy}
                  onClick={() => {
                    clearForm();
                    firstAccess(true);
                    set('verify');
                  }}
                >
                  {t('Register mobile number', 'మొబైల్ నమోదు')}
                </button>
                <button
                  type="button"
                  className="text"
                  disabled={busy}
                  onClick={() => {
                    clearForm();
                    firstAccess(false);
                    set('verify');
                  }}
                >
                  {t('Forgot password?', 'పాస్‌వర్డ్ మర్చిపోయారా?')}
                </button>
              </div>
            )}
            {step === 'otp' && (
              <button
                type="button"
                disabled={busy}
                onClick={() => {
                  otp('');
                  show('');
                  set('verify');
                }}
              >
                {t('Change number or request a new code', 'నంబర్ మార్చండి లేదా కొత్త కోడ్ కోరండి')}
              </button>
            )}
            {step !== 'sign' && (
              <button type="button" className="text" disabled={busy} onClick={clearForm}>
                {t('Back to sign in', 'లాగిన్‌కు వెళ్ళండి')}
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
  if (/BUNK_SHEET_STALE/.test(reason))
    return t(
      'The inbox changed. Refresh it and review the customer again.',
      'ఇన్‌బాక్స్ మారింది. తాజా వివరాలతో ఖాతాను మళ్లీ తనిఖీ చేయండి.',
    );
  if (/BUNK_CREDIT_BOOK_USED/.test(reason))
    return t(
      'This account already has activity or an import. Review its ledger before continuing.',
      'ఈ ఖాతాలో ఇప్పటికే నమోదులు ఉన్నాయి. ఖాతా చరిత్ర చూడండి.',
    );
  if (/BUNK_CREDIT_BOOK_DUPLICATE|BUNK_PAPER_DUPLICATE/.test(reason))
    return t(
      'Repeated customer, mobile, account number or receipt. Check existing accounts and book references.',
      'ఖాతా, ఫోన్ లేదా రసీదు మళ్లీ వచ్చింది. వివరాలు తనిఖీ చేయండి.',
    );
  if (/BUNK_CREDIT_BOOK_ACCOUNT/.test(reason))
    return t(
      'Select the correct unused customer account and check the name and mobile.',
      'సరైన ఖాళీ ఖాతాను ఎంచుకుని పేరు, ఫోన్ చూడండి.',
    );
  if (/BUNK_CREDIT_BOOK_REVIEW/.test(reason))
    return t(
      'The figures or confirmation changed. Review this draft again.',
      'లెక్కలు లేదా నిర్ధారణ మారాయి. మళ్లీ తనిఖీ చేయండి.',
    );
  if (/BUNK_CREDIT_BOOK/.test(reason))
    return t(
      'Check the opening date, history and balances for each account.',
      'ప్రారంభ తేదీ, లావాదేవీలు, బకాయిలు తనిఖీ చేయండి.',
    );
  if (/BUNK_PAPER_EXISTING/.test(reason))
    return t(
      'This station already has records. Only a new, empty station can accept opening books.',
      'ఇక్కడ ఇప్పటికే రికార్డులు ఉన్నాయి. ఖాళీ స్టేషన్‌లో మాత్రమే పాత పుస్తకాలు నమోదు చేయవచ్చు.',
    );
  if (/BUNK_PAPER_OVERPAYMENT/.test(reason))
    return t(
      'A past payment exceeds the balance on that date. Check its date and principal or interest split.',
      'ఆ తేదీ బకాయి కంటే చెల్లింపు ఎక్కువ. తేదీ, అసలు, వడ్డీ తనిఖీ చేయండి.',
    );
  if (/BUNK_PAPER_DAY/.test(reason))
    return t(
      'Check book dates. Enter them in order and before the first business day.',
      'పాత తేదీలను క్రమంలో, కొత్త మొదటి రోజు కంటే ముందు ఇవ్వండి.',
    );
  if (/BUNK_PAPER_METER/.test(reason))
    return t('Use the handover meter reading for the first shift.', 'మొదటి షిఫ్ట్‌కు పాత మీటర్ రీడింగ్ ఇవ్వండి.');
  if (/BUNK_PAPER|BUNK_OPENING/.test(reason))
    return t(
      'Check the source, amounts, customer numbers and closing totals. Review the books again.',
      'పుస్తకం, మొత్తాలు, ఖాతా నంబర్లు, ముగింపు బకాయిలు తనిఖీ చేయండి.',
    );
  if (/BUNK_OVERDUE_BLOCKED/.test(reason))
    return t(
      'Credit is paused for an overdue balance. Record the overdue payment or use a paid sale.',
      'గడువు దాటిన బకాయితో అరువు ఆగింది. బకాయి చెల్లింపును నమోదు చేయండి లేదా నగదు అమ్మకం చేయండి.',
    );
  if (/BUNK_ADVANCE_UNAVAILABLE/.test(reason))
    return t(
      'No usable approval found. Check the code or QR and confirm the approval is still active.',
      'అనుమతి అందుబాటులో లేదు. కోడ్ లేదా QR, అనుమతి గడువు తనిఖీ చేయండి.',
    );
  if (/BUNK_VEHICLE_MISMATCH/.test(reason))
    return t('Use the exact approved vehicle number.', 'అనుమతించిన వాహనం నంబర్‌నే నమోదు చేయండి.');
  if (/BUNK_INVALID_MINUTES/.test(reason))
    return t('Choose 15 to 1,440 minutes.', '15 నుంచి 1,440 నిమిషాల మధ్య ఎంచుకోండి.');
  if (/BUNK_BALANCE_CHANGED/.test(reason))
    return t(
      'The balance changed. Check the new balance before saving again.',
      'బకాయి మారింది. మళ్లీ సేవ్ చేసే ముందు కొత్త బకాయి తనిఖీ చేయండి.',
    );
  if (/BUNK_INVALID_ADJUSTMENT/.test(reason))
    return t(
      'Enter a different principal within the available limit and give a reason.',
      'అందుబాటులో ఉన్న పరిమితిలో కొత్త అసలు మొత్తం, కారణం నమోదు చేయండి.',
    );
  if (/BUNK_INVALID_TERMS/.test(reason))
    return t(
      'Check the credit limit, interest and payment terms. Cover all principal and active approvals.',
      'పరిమితి, వడ్డీ, గడువు తనిఖీ చేయండి. అసలు బకాయి, ప్రస్తుత అనుమతులకు పరిమితి సరిపోవాలి.',
    );
  if (/BUNK_INVALID_LIMIT/.test(reason))
    return t('Enter a limit between ₹0 and ₹1,00,00,00,000.', '₹0 నుంచి ₹1,00,00,00,000 వరకు నమోదు చేయండి.');
  if (/BUNK_DRIVER_UNAVAILABLE/.test(reason))
    return t('Choose an active driver on this account.', 'ఈ ఖాతాలో క్రియాశీల డ్రైవర్‌ను ఎంచుకోండి.');
  if (/BUNK_ACCESS_BUSY/.test(reason))
    return t(
      'Finish open shifts and fuel fills for this person first.',
      'ముందు ఈ వ్యక్తి షిఫ్ట్, ఇంధనం నింపడం పూర్తి చేయండి.',
    );
  if (/BUNK_ACCESS_UNAVAILABLE/.test(reason))
    return t(
      'This membership cannot be changed here. Refresh the station and check the person.',
      'ఇక్కడ ఈ సభ్యత్వాన్ని మార్చలేరు. రిఫ్రెష్ చేసి వివరాలు తనిఖీ చేయండి.',
    );
  if (/BUNK_FORBIDDEN/.test(reason))
    return t('Your station role does not allow this action.', 'మీ పాత్రకు ఈ పని చేసే అనుమతి లేదు.');
  if (/BUNK_EXISTING_MEMBERSHIP/.test(reason))
    return t(
      'Already linked. Ask the owner to check Station access before linking again.',
      'ఇప్పటికే జత చేశారు. యజమానితో స్టేషన్ అనుమతులు తనిఖీ చేయండి.',
    );
  if (/BUNK_LINK_UNAVAILABLE/.test(reason))
    return t(
      'Check the role and phone on the active customer or driver record before linking.',
      'జత చేసే ముందు ఖాతాదారు లేదా డ్రైవర్ పాత్ర, ఫోన్ నంబరు తనిఖీ చేయండి.',
    );
  if (/BUNK_AUTH_REQUIRED|JWT expired|PGRST30[123]/i.test(reason))
    return t(
      'Your session has ended. Sign out and sign in again.',
      'మీ సెషన్ ముగిసింది. లాగ్ అవుట్ చేసి మళ్లీ లాగిన్ అవ్వండి.',
    );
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
      'No active station access. Ask the owner to link your verified account or restore your access.',
      'స్టేషన్ అనుమతి లేదు. మీ ఖాతాను జత చేయమని లేదా అనుమతి పునరుద్ధరించమని యజమానిని అడగండి.',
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
