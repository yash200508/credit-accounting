import 'dart:async';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'bunk.dart';
import 'dashboard.dart';
import 'demo.dart';
import 'design.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const _site = String.fromEnvironment('BUNKWISE_WEB_URL');
const _demo = bool.fromEnvironment(
  'BUNKWISE_DEMO',
  defaultValue: _url == '' && _key == '',
);

/// Keep refresh tokens in the platform credential store, scoped to one server.
class DeviceSession extends LocalStorage {
  final vault = const FlutterSecureStorage();
  final slot = 'bunkwise.${Uri.parse(_url).host}';
  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() => vault.containsKey(key: slot);
  @override
  Future<String?> accessToken() => vault.read(key: slot);
  @override
  Future<void> persistSession(String persistSessionString) =>
      vault.write(key: slot, value: persistSessionString);
  @override
  Future<void> removePersistedSession() => vault.delete(key: slot);
}

bool isHttps(String raw) {
  final uri = Uri.tryParse(raw);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SupabaseClient? db;
  if (isHttps(_url) && _key.startsWith('sb_publishable_')) {
    try {
      await Supabase.initialize(
        url: _url,
        publishableKey: _key,
        authOptions: FlutterAuthClientOptions(
          localStorage: DeviceSession(),
          detectSessionInUri: false,
        ),
      );
      db = Supabase.instance.client;
    } catch (_) {
      // Fail closed if the credential store cannot be initialized.
    }
  }
  SharedPreferences? prefs;
  try {
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}
  runApp(Bunkwise(db: db, prefs: prefs));
}

class Bunkwise extends StatefulWidget {
  const Bunkwise({super.key, required this.db, this.prefs});
  final SharedPreferences? prefs;
  final SupabaseClient? db;
  @override
  State<Bunkwise> createState() => _BunkwiseState();
}

class _BunkwiseState extends State<Bunkwise> {
  late bool te =
      widget.prefs?.getBool('te') ??
      (WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'te');
  late ThemeMode mode =
      ThemeMode.values
          .where((v) => v.name == widget.prefs?.getString('theme'))
          .firstOrNull ??
      ThemeMode.system;
  final sample = DemoStation();
  bool confirming = false;
  void changeMode(ThemeMode next) {
    setState(() => mode = next);
    widget.prefs?.setString('theme', next.name);
  }

  void demoRole(String? role) {
    setState(() {
      user = role;
      api = role == null
          ? null
          : BunkApi(
              sample.session(role),
              demo: true,
              proofs: canManage(role) ? sample.proof : null,
            );
    });
  }

  final nav = GlobalKey<NavigatorState>();
  StreamSubscription<AuthState>? changes;
  String? user;
  BunkApi? api;
  @override
  void initState() {
    super.initState();
    final db = widget.db;
    if (db == null) return;
    void refresh() {
      final next = db.auth.currentUser?.id;
      if (next == user) return;
      nav.currentState?.popUntil((page) => page.isFirst);
      setState(() {
        if (next == null) confirming = false;
        user = next;
        api = user == null
            ? null
            : BunkApi(
                (action, args) async {
                  if (db.auth.currentUser?.id != next) {
                    throw StateError('Signed out');
                  }
                  final value = await db
                      .rpc('bunk', params: {'action': action, 'payload': args})
                      .timeout(const Duration(seconds: 20));
                  return value as Json;
                },
                proofs: (path, bytes) async {
                  if (db.auth.currentUser?.id != next) {
                    throw StateError('Signed out');
                  }
                  final bucket = db.storage.from('station-proof');
                  if (bytes != null) {
                    await bucket
                        .uploadBinary(
                          path,
                          bytes,
                          fileOptions: const FileOptions(
                            contentType: 'image/jpeg',
                            upsert: false,
                            cacheControl: '0',
                          ),
                        )
                        .timeout(const Duration(seconds: 30));
                    return bytes;
                  }
                  try {
                    return await bucket
                        .download(path)
                        .timeout(const Duration(seconds: 20));
                  } on StorageException catch (e) {
                    if (e.statusCode == '404' ||
                        e.message.toLowerCase() == 'object not found') {
                      return null;
                    }
                    rethrow;
                  }
                },
                notifications: (action, args) async {
                  if (db.auth.currentUser?.id != next) {
                    throw StateError('Signed out');
                  }
                  return await db
                          .rpc(
                            'bunk_notifications',
                            params: {'action': action, 'payload': args},
                          )
                          .timeout(const Duration(seconds: 20))
                      as Json;
                },
              );
      });
    }

    refresh();
    changes = db.auth.onAuthStateChange.listen(
      (_) => refresh(),
      onError: (_) => refresh(),
    );
  }

  @override
  void dispose() {
    changes?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final db = widget.db;
    final language = IconButton(
      icon: const Icon(Icons.translate),
      tooltip: te ? 'English' : 'తెలుగు',
      onPressed: () {
        setState(() => te = !te);
        widget.prefs?.setBool('te', te);
      },
    );
    final themePicker = PopupMenuButton<ThemeMode>(
      tooltip: te ? 'థీమ్' : 'Theme',
      initialValue: mode,
      onSelected: changeMode,
      icon: Icon(switch (mode) {
        ThemeMode.dark => Icons.dark_mode_outlined,
        ThemeMode.light => Icons.light_mode_outlined,
        _ => Icons.brightness_auto_outlined,
      }),
      itemBuilder: (_) => [
        for (final m in ThemeMode.values)
          PopupMenuItem(
            value: m,
            child: Text(
              (te
                  ? ['సిస్టమ్', 'వెలుతురు', 'చీకటి']
                  : ['System', 'Light', 'Dark'])[m.index],
            ),
          ),
      ],
    );
    final tools = Row(
      mainAxisSize: MainAxisSize.min,
      children: [themePicker, language],
    );
    final web = isHttps(_site)
        ? IconButton(
            icon: const Icon(Icons.open_in_browser_outlined),
            tooltip: te ? 'వెబ్‌లో తెరవండి' : 'Open full portal',
            onPressed: () async {
              try {
                if (await launchUrl(
                  Uri.parse(_site),
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {}
              if (mounted && nav.currentContext != null) {
                ScaffoldMessenger.of(nav.currentContext!).showSnackBar(
                  SnackBar(
                    content: Text(
                      te ? 'బ్రౌజర్ తెరవలేకపోయాము' : 'Cannot open browser',
                    ),
                  ),
                );
              }
            },
          )
        : null;
    return MaterialApp(
      navigatorKey: nav,
      debugShowCheckedModeBanner: false,
      title: 'Bunkwise',
      locale: Locale(te ? 'te' : 'en'),
      supportedLocales: const [Locale('en'), Locale('te')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: bunkTheme(false),
      darkTheme: bunkTheme(true),
      themeMode: mode,
      home: api != null && confirming && db != null
          ? SetPassword(
              db: db,
              te: te,
              done: () => setState(() => confirming = false),
            )
          : api == null
          ? Login(
              db: db,
              beginVerification: (v) => setState(() => confirming = v),
              te: te,
              language: tools,
              web: web,
              demo: db == null && _demo && _url.isEmpty && _key.isEmpty
                  ? demoRole
                  : null,
            )
          : Dashboard(
              key: ValueKey(user),
              api: api!,
              te: te,
              language: tools,
              web: web,
              signOut: () async {
                if (db == null) {
                  demoRole(null);
                } else {
                  await db.auth.signOut(scope: SignOutScope.local);
                }
              },
            ),
    );
  }
}

class SetPassword extends StatefulWidget {
  const SetPassword({
    super.key,
    required this.db,
    required this.te,
    required this.done,
  });
  final SupabaseClient db;
  final bool te;
  final VoidCallback done;
  @override
  State<SetPassword> createState() => _SetPasswordState();
}

class _SetPasswordState extends State<SetPassword> {
  final password = TextEditingController();
  bool busy = false;
  String? error;
  String t(String en, String te) => widget.te ? te : en;
  String get requirements => t(
    'Use at least 12 characters with a lowercase letter (a–z), an uppercase letter (A–Z), a number (0–9) and a symbol such as ! or @.',
    'కనీసం 12 అక్షరాలు ఉండాలి. ఒక చిన్న ఆంగ్ల అక్షరం (a–z), ఒక పెద్ద ఆంగ్ల అక్షరం (A–Z), ఒక అంకె (0–9), ఒక ప్రత్యేక గుర్తు (! లేదా @ వంటివి) తప్పనిసరి.',
  );

  // Match the station's Supabase policy only when setting a new password.
  bool valid(String value) =>
      value.runes.length >= 12 &&
      RegExp(r'[a-z]').hasMatch(value) &&
      RegExp(r'[A-Z]').hasMatch(value) &&
      RegExp(r'[0-9]').hasMatch(value) &&
      RegExp(r'[\x21-\x2F\x3A-\x40\x5B-\x60\x7B-\x7E]').hasMatch(value);

  @override
  void dispose() {
    password.dispose();
    super.dispose();
  }

  Future<void> submit({bool cancel = false}) async {
    if (busy) return;
    if (!cancel && !valid(password.text)) {
      setState(
        () => error = t(
          'Your password doesn’t meet all the requirements.',
          'పాస్‌వర్డ్ అన్ని నిబంధనలకు సరిపోలలేదు.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (cancel) {
        await widget.db.auth.signOut(scope: SignOutScope.local);
      } else {
        await widget.db.auth.updateUser(
          UserAttributes(password: password.text),
        );
      }
      if (mounted) widget.done();
    } catch (e) {
      if (!mounted) return;
      final code = e is AuthException ? e.code : null;
      error = cancel
          ? t(
              'Could not sign out. Try again.',
              'నిష్క్రమించలేకపోయాము. మళ్లీ ప్రయత్నించండి.',
            )
          : switch (code) {
              'weak_password' => t(
                'This password was rejected. Choose a stronger password.',
                'ఈ పాస్‌వర్డ్‌ను అంగీకరించలేదు. మరింత బలమైన పాస్‌వర్డ్‌ను ఎంచుకోండి.',
              ),
              'same_password' => t(
                'Choose a password different from your current one.',
                'ప్రస్తుత పాస్‌వర్డ్‌కు భిన్నమైన పాస్‌వర్డ్‌ను ఎంచుకోండి.',
              ),
              _ => t(
                'Could not update your password. Please try again.',
                'పాస్‌వర్డ్ మార్చలేకపోయాము. మళ్లీ ప్రయత్నించండి.',
              ),
            };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Brand(),
              gap,
              TextField(
                controller: password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                readOnly: busy,
                autofillHints: const [AutofillHints.newPassword],
                onChanged: (_) {
                  if (error != null) setState(() => error = null);
                },
                decoration: InputDecoration(
                  labelText: t('New password', 'కొత్త పాస్‌వర్డ్'),
                ),
              ),
              const SizedBox(height: 8),
              Text(requirements, style: Theme.of(context).textTheme.bodySmall),
              if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              gap,
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text(t('Save password', 'పాస్‌వర్డ్ సేవ్ చేయండి')),
              ),
              TextButton(
                onPressed: busy ? null : () => submit(cancel: true),
                child: Text(t('Sign out', 'నిష్క్రమించండి')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class Login extends StatefulWidget {
  const Login({
    super.key,
    required this.db,
    required this.te,
    required this.language,
    this.web,
    this.demo,
    required this.beginVerification,
  });
  final ValueChanged<bool> beginVerification;
  final ValueChanged<String>? demo;
  final SupabaseClient? db;
  final bool te;
  final Widget language;
  final Widget? web;
  @override
  State<Login> createState() => _LoginState();
}

class _LoginState extends State<Login> {
  final id = TextEditingController();
  final password = TextEditingController();
  final code = TextEditingController();
  String? sentTo;
  bool verify = false;
  Future<void> verifyPhone() async {
    final db = widget.db;
    if (db == null || busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    final raw = id.text.replaceAll(RegExp(r'[ ()-]'), '');
    final phone = RegExp(r'^\d{10}$').hasMatch(raw) ? '+91$raw' : raw;
    try {
      if (sentTo == null) {
        if (!RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(phone)) {
          throw const FormatException();
        }
        await db.auth.signInWithOtp(phone: phone, shouldCreateUser: true);
        if (mounted) setState(() => sentTo = phone);
      } else {
        widget.beginVerification(true);
        await db.auth.verifyOTP(
          phone: sentTo,
          token: code.text.trim(),
          type: OtpType.sms,
        );
      }
    } catch (_) {
      if (mounted) {
        widget.beginVerification(false);
        setState(() => failed = true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool busy = false, failed = false;
  @override
  void dispose() {
    id.dispose();
    code.dispose();
    password.dispose();
    super.dispose();
  }

  String t(String en, String te) => widget.te ? te : en;
  Future<void> login() async {
    if (busy || widget.db == null) return;
    setState(() {
      busy = true;
      failed = false;
    });
    final value = id.text.trim();
    try {
      await widget.db!.auth
          .signInWithPassword(
            email: value.contains('@') ? value : null,
            phone: value.contains('@')
                ? null
                : RegExp(r'^\d{10}$').hasMatch(value)
                ? '+91$value'
                : value,
            password: password.text,
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [?widget.web, widget.language],
                  ),
                  const SizedBox(height: 36),
                  const Align(alignment: Alignment.centerLeft, child: Brand()),
                  const SizedBox(height: 36),
                  if (widget.demo != null) ...[
                    Text(
                      t('Explore the demo', 'నమూనా చూడండి'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t(
                        'Sample data stays on this device until you restart. Switch roles to try the approval flow.',
                        'నమూనా డేటా యాప్ మూసే వరకు ఈ పరికరంలోనే ఉంటుంది. ఆమోద ప్రక్రియ కోసం పాత్రను మార్చండి.',
                      ),
                    ),
                    gap,
                    for (final role in demoNames.keys)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: OutlinedButton(
                          onPressed: () => widget.demo!(role),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  t(demoNames[role]!.$1, demoNames[role]!.$2),
                                ),
                              ),
                              const Icon(Icons.chevron_right),
                            ],
                          ),
                        ),
                      ),
                  ] else if (widget.db == null)
                    Text(
                      t(
                        'Setup required. Check the station server and secure storage.',
                        'స్టేషన్ సర్వర్, భద్రతా సెట్టింగ్‌లు తనిఖీ చేయండి.',
                      ),
                    )
                  else ...[
                    Text(
                      verify
                          ? t('Verify phone', 'ఫోన్ ధృవీకరణ')
                          : t(
                              'Sign in to your account',
                              'మీ ఖాతాలోకి ప్రవేశించండి',
                            ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: id,
                      readOnly: sentTo != null || busy,
                      keyboardType: verify
                          ? TextInputType.phone
                          : TextInputType.text,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: verify
                            ? t('Phone number', 'ఫోన్ నంబర్')
                            : t(
                                'Phone number or email',
                                'ఫోన్ నంబర్ లేదా ఈమెయిల్',
                              ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (verify && sentTo != null)
                      TextField(
                        controller: code,
                        keyboardType: TextInputType.number,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        decoration: InputDecoration(
                          labelText: t('Verification code', 'ధృవీకరణ కోడ్'),
                        ),
                      )
                    else if (verify)
                      Text(
                        t(
                          'For new access or password recovery. Your station must link your verified phone.',
                          'మొదటి ప్రవేశం లేదా పాస్‌వర్డ్ మార్పు కోసం. స్టేషన్ మీ ఫోన్ నంబరును జత చేయాలి.',
                        ),
                      )
                    else
                      TextField(
                        controller: password,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        onSubmitted: (_) => login(),
                        decoration: InputDecoration(
                          labelText: t('Password', 'పాస్‌వర్డ్'),
                        ),
                      ),
                    if (failed)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          t(
                            'Sign-in failed. Check your connection and details.',
                            'ప్రవేశించలేకపోయాము. ఇంటర్నెట్, వివరాలు తనిఖీ చేయండి.',
                          ),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: busy
                          ? null
                          : verify
                          ? verifyPhone
                          : login,
                      child: Text(
                        busy
                            ? '…'
                            : verify
                            ? sentTo == null
                                  ? t('Send code', 'కోడ్ పంపండి')
                                  : t('Verify', 'నిర్ధారించండి')
                            : t('Sign in', 'ప్రవేశించండి'),
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              verify = !verify;
                              sentTo = null;
                              failed = false;
                              password.clear();
                              code.clear();
                            }),
                      child: Text(
                        verify
                            ? t('Back to sign in', 'వెనక్కి')
                            : t(
                                'First sign-in or forgot password?',
                                'మొదటి ప్రవేశమా లేదా పాస్‌వర్డ్ మర్చిపోయారా?',
                              ),
                      ),
                    ),
                    if (widget.web != null)
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.parse(_site),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: Text(
                          t(
                            'Open the station website',
                            'స్టేషన్ వెబ్‌సైట్ తెరవండి',
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
