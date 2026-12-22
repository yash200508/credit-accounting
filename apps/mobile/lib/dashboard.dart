import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'design.dart';
import 'fuel.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'bunk.dart';
import 'forms.dart';
import 'push.dart';
import 'proof.dart';
import 'statement.dart';

part 'actions.dart';
part 'advance.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({
    super.key,
    required this.api,
    required this.te,
    required this.language,
    required this.signOut,
    this.locked,
    this.web,
    this.now = DateTime.now,
  });
  final DateTime Function() now;
  final BunkApi api;
  final ValueNotifier<bool>? locked;
  final bool te;
  final Widget language;
  final Widget? web;
  final Future<void> Function() signOut;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  Json data = {};
  final push = DevicePush();
  bool busy = true, stale = false, refreshing = false;
  bool accessDenied = false;
  int accessEpoch = 0;
  String? retryStation;
  String tab = 'home';
  String? qrToken;
  Timer? poll, expiryTimer, accessTimer;
  bool visible = true;
  int ticks = 0;
  String search = '';
  String accessSearch = '';
  ColorScheme get colors => Theme.of(context).colorScheme;
  void go(String page) {
    if (mounted) setState(() => tab = page);
  }

  bool get te => widget.te;
  String t(String en, String te) => widget.te ? te : en;
  String get role => data['role'] ?? '';
  bool get manager => canManage(role);
  bool get staff => canBill(role);
  List<Json> items(String key) => rows(data, key);
  List<Json> get products => items('products');
  Json? product(dynamic id) => products.where((p) => p['id'] == id).firstOrNull;
  String roleText(String role) => te
      ? const {
              'ATTENDANT': 'అటెండెంట్',
              'OWNER': 'యజమాని',
              'MANAGER': 'మేనేజర్',
              'CUSTOMER': 'ఖాతాదారు',
              'DRIVER': 'డ్రైవర్',
            }[role] ??
            role
      : role;
  String statusText(String val) => te
      ? const {
              'PENDING': 'వేచి ఉంది',
              'APPROVED': 'ఆమోదించారు',
              'REJECTED': 'తిరస్కరించారు',
              'CANCELLED': 'రద్దు చేశారు',
              'EXPIRED': 'గడువు ముగిసింది',
              'DISPENSING': 'ఇంధనం ఇస్తున్నారు',
              'COMPLETED': 'పూర్తయింది',
              'OPEN': 'తెరిచి ఉంది',
              'SUBMITTED': 'సమర్పించారు',
              'CLOSED': 'ముగిసింది',
              'CASH': 'నగదు',
              'BANK': 'బ్యాంక్',
              'CARD': 'కార్డు',
              'CREDIT': 'అరువు',
              'EXPENSE': 'ఖర్చు',
              'PURCHASE': 'కొనుగోలు',
              'SUPPLIER_PAYMENT': 'సరఫరాదారు చెల్లింపు',
              'REPAYMENT': 'చెల్లింపు',
              'CHECK_IN': 'హాజరు',
              'CHECK_OUT': 'నిష్క్రమణ',
              'DAY_CLOSE': 'రోజు ముగింపు',
              'DISPUTE': 'ఫిర్యాదు',
            }[val] ??
            val
      : val.replaceAll('_', ' ');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reload();
    // Check even on secondary routes (receipt, open form, QR, scanner).
    if (widget.api.userId != null) {
      accessTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted && visible && !busy && !refreshing && !stale) {
          unawaited(verifyAccess());
        }
      });
    }
    poll = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted ||
          busy ||
          stale ||
          !visible ||
          !(ModalRoute.of(context)?.isCurrent ?? false)) {
        return;
      }
      if (tab == 'fills' || tab == 'home' && role == 'CUSTOMER') {
        final now = widget.now();
        final active = items(
          'requests',
        ).any((r) => (timeLeft(r, now) ?? Duration.zero) > Duration.zero);
        if (active) setState(() {});
        if (++ticks >= (active ? 10 : 30)) {
          ticks = 0;
          reload(silent: true);
        }
      }
    });
  }

  // A modal or a slow network must not extend an authorization. Wake at the
  // next deadline even on dashboards that do not poll, including staff home.
  void scheduleExpiry() {
    expiryTimer?.cancel();
    final now = widget.now();
    Duration? next;
    for (final request in items('requests')) {
      final left = timeLeft(request, now);
      if (left != null &&
          left > Duration.zero &&
          (next == null || left < next)) {
        next = left;
      }
    }
    if (next == null) return;
    expiryTimer = Timer(next, () {
      if (!mounted || stale) return;
      final now = widget.now();
      final held = items(
        'requests',
      ).any((r) => r['status'] == 'APPROVED' && isExpired(r, now));
      setState(() {});
      scheduleExpiry();
      if (held && visible && !busy) reload(silent: true);
    });
  }

  @override
  void dispose() {
    push.dispose();
    poll?.cancel();
    accessTimer?.cancel();
    expiryTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    if (widget.api.userId == null) {
      if (visible && !busy) reload();
      return;
    }
    if (!visible) {
      widget.locked?.value = true;
    } else if (data.isEmpty) {
      widget.locked?.value = false;
    } else {
      unawaited(verifyAccess(resumed: true));
    }
  }

  Future<void> verifyAccess({bool resumed = false}) async {
    final epoch = ++accessEpoch;
    try {
      await widget.api.checkAccess(role);
      if (!mounted || epoch != accessEpoch) return;
      if (resumed && !busy && !refreshing) await reload(silent: true);
    } catch (error) {
      if (mounted && epoch == accessEpoch) clearStation(error);
    } finally {
      if (mounted && visible && resumed) widget.locked?.value = false;
    }
  }

  void clearStation(Object error) {
    accessEpoch++;
    widget.api.releaseStation();
    if (data.isNotEmpty) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      ScaffoldMessenger.of(context).clearSnackBars();
    }
    expiryTimer?.cancel();
    setState(() {
      accessDenied =
          error is StationAccessChanged ||
          error is PostgrestException &&
              const {
                'BUNK_NO_ACCESS',
                'BUNK_AUTH_REQUIRED',
              }.contains(error.message);
      // A revoked station must not pin a user who can still access another one.
      if (accessDenied) retryStation = null;
      data = {};
      stale = true;
      tab = 'home';
      qrToken = null;
      search = accessSearch = '';
    });
  }

  Future<void> reload({String? station, bool silent = false}) async {
    if (refreshing || !mounted) return;
    accessEpoch++;
    if (station != null && station != data['stationId']) {
      widget.api.releaseStation();
      data = {};
      qrToken = null;
    }
    retryStation = station ?? retryStation;
    setState(() {
      busy = !silent;
      refreshing = true;
    });
    try {
      final next = await widget.api.read(station: retryStation);
      if (!mounted) return;
      if (role != next['role'] || data['stationId'] != next['stationId']) {
        if (data.isNotEmpty) Navigator.of(context).popUntil((r) => r.isFirst);
        tab = 'home';
        qrToken = null;
        search = accessSearch = '';
      }
      retryStation = next['stationId'];
      data = next;
      scheduleExpiry();
      watchPush();
      stale = false;
      accessDenied = false;
    } catch (error) {
      if (mounted) clearStation(error);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          refreshing = false;
        });
      }
    }
  }

  void toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<Json?> run(String action, Json payload) async {
    if (busy || stale || !mounted || widget.locked?.value == true) return null;
    if (const {'decide', 'start_fill', 'cancel_fill'}.contains(action)) {
      final current = items(
        'requests',
      ).where((r) => r['id'] == payload['id']).firstOrNull;
      final allowed = switch (action) {
        'decide' => const {'PENDING'},
        'start_fill' => const {'APPROVED'},
        _ => const {'PENDING', 'APPROVED', 'DISPENSING'},
      };
      if (current == null ||
          !allowed.contains(current['status']) ||
          isExpired(current, widget.now())) {
        toast(
          t(
            'Request expired or changed.',
            'అభ్యర్థన గడువు ముగిసింది లేదా మారింది.',
          ),
        );
        return null;
      }
    }
    if (refreshing) {
      toast(
        t(
          "Refreshing. Please retry.",
          "సమాచారం వస్తోంది. మళ్లీ ప్రయత్నించండి.",
        ),
      );
      return null;
    }
    setState(() => busy = true);
    final previousRole = role;
    try {
      final result = await widget.api.run(action, payload);
      if (!mounted) return null;
      if (action != 'lookup' && action != 'find_advance') {
        if (action != 'issue_qr') toast(t('Saved', 'నమోదు అయింది'));
        await reload();
        if (!mounted || stale || previousRole != role) return null;
      }
      return result;
    } on RepaymentIssue {
      await reload();
      rethrow;
    } on SupplierIssue {
      await reload();
      rethrow;
    } on PostgrestException catch (e) {
      if (!mounted) return null;
      if (const {'BUNK_NO_ACCESS', 'BUNK_AUTH_REQUIRED'}.contains(e.message)) {
        clearStation(e);
        return null;
      }
      if (action == 'entry' &&
          payload['kind'] == 'SUPPLIER_PAYMENT' &&
          e.message == 'BUNK_SUPPLIER_OVERPAYMENT') {
        await reload();
        throw SupplierIssue.overpayment;
      }
      if (action == 'entry' &&
          payload['kind'] == 'PURCHASE' &&
          (e.message == 'BUNK_INVALID_QUANTITY' ||
              e.code == '23514' && e.message.contains('bunk_products'))) {
        await reload();
        throw SupplierIssue.capacity;
      }
      final issue = action == 'repay'
          ? RepaymentIssue.fromServer(e.message)
          : null;
      if (issue != null) {
        await reload();
        throw issue;
      }
      final code = RegExp(r'^BUNK_[A-Z_]+$').hasMatch(e.message)
          ? e.message
          : '';
      toast(switch (code) {
        'BUNK_VEHICLE_INVALID' => vehicleHint(te),
        'BUNK_VEHICLE_MISMATCH' => t(
          'Vehicle does not match this approval.',
          'ఈ వాహనం అనుమతితో సరిపోలలేదు.',
        ),
        'BUNK_ADVANCE_UNAVAILABLE' => t(
          'No active approval matches. Check the QR, account phone and one-time code.',
          'అనుమతి లేదు. QR, ఖాతా ఫోన్, కోడ్ తనిఖీ చేయండి.',
        ),
        'BUNK_DRIVER_LIMIT' => t(
          'This exceeds the driver’s per-fill or daily limit.',
          'డ్రైవర్ ఒక్కసారి లేదా రోజువారీ పరిమితి మించిపోయింది.',
        ),
        'BUNK_DRIVER_UNAVAILABLE' => t(
          'This driver is unavailable. Check driver access.',
          'డ్రైవర్ అనుమతి తనిఖీ చేయండి.',
        ),
        'BUNK_INVALID_MINUTES' => t(
          'Use 15–1,440 minutes.',
          '15–1,440 నిమిషాలు ఎంచుకోండి.',
        ),
        'BUNK_OVERDUE_BLOCKED' => t(
          'Credit is paused for overdue principal. Take a payment or use a paid sale.',
          'గడువు దాటిన అసలు బకాయితో అరువు ఆగింది. బకాయి చెల్లింపు లేదా నగదు అమ్మకం నమోదు చేయండి.',
        ),
        'BUNK_INSUFFICIENT_CREDIT' => t(
          'This exceeds available credit.',
          'అందుబాటులో ఉన్న అరువు మించిపోయింది.',
        ),
        'BUNK_INVALID_ADJUSTMENT' ||
        'BUNK_INVALID_LIMIT' ||
        'BUNK_INVALID_TERMS' => t(
          'Check the limit, outstanding principal and reserved credit.',
          'పరిమితి, అసలు బాకీ, నిలిపిన అరువు తనిఖీ చేయండి.',
        ),
        'BUNK_BALANCE_CHANGED' => t(
          'Balance changed. Review the latest account and try again.',
          'బాకీ మారింది. ఖాతాను తనిఖీ చేసి మళ్లీ ప్రయత్నించండి.',
        ),
        'BUNK_PRODUCT_UNAVAILABLE' => t(
          'Use the approved nozzle for this fill.',
          'ఈ అనుమతికి నిర్ణయించిన నాజిల్ వాడండి.',
        ),
        'BUNK_ACCESS_BUSY' => t(
          'Finish the open shift or active fill before pausing access.',
          'ప్రవేశం నిలిపే ముందు తెరిచిన షిఫ్ట్ లేదా ఇంధనం నింపడం పూర్తి చేయండి.',
        ),
        'BUNK_ACCESS_UNAVAILABLE' || 'BUNK_FORBIDDEN' => t(
          'Access can’t be changed for this member.',
          'ఈ సభ్యుడి అనుమతి మార్చలేరు.',
        ),
        'BUNK_PHONE_NOT_VERIFIED' => t(
          'Ask this user to verify their phone first.',
          'ముందుగా ఈ ఫోన్ నంబర్‌ను ధృవీకరించమని అడగండి.',
        ),
        'BUNK_EXISTING_MEMBERSHIP' => t(
          'This phone is already linked. Ask the owner to check station access.',
          'ఈ నంబర్ ఇప్పటికే జత అయింది. అనుమతిని తనిఖీ చేయమని యజమానిని అడగండి.',
        ),
        'BUNK_LINK_UNAVAILABLE' => t(
          'Check the role and the phone on the customer or driver record.',
          'పాత్రతో పాటు ఖాతాదారు లేదా డ్రైవర్ ఫోన్ నంబర్‌ను తనిఖీ చేయండి.',
        ),
        'BUNK_MANAGER_LIMIT' => t(
          'This credit limit exceeds the manager’s allowance.',
          'ఈ అరువు పరిమితి మేనేజర్ అనుమతిని మించిపోయింది.',
        ),
        _ =>
          '${t("Request declined. Check the details.", "వివరాలు తనిఖీ చేయండి.")} $code',
      });
      await reload();
    } on StationAccessChanged catch (error) {
      if (mounted) clearStation(error);
    } catch (e) {
      if (e is FormatException && e.message == 'BUNK_VEHICLE_INVALID') {
        toast(vehicleHint(te));
        return null;
      }
      toast(
        t(
          'Could not confirm. Check activity before retrying.',
          'నిర్ధారణ కాలేదు. మళ్లీ ప్రయత్నించే ముందు చరిత్ర చూడండి.',
        ),
      );
      await reload();
    } finally {
      if (mounted) setState(() => busy = false);
    }
    return null;
  }

  Future<bool> confirm(String title, String detail, {Json? request}) async {
    if (!mounted) return false;
    return await stationDialog<bool>(
          context: context,
          expiresIn: request == null ? null : timeLeft(request, widget.now()),
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(title),
            content: Text(detail),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(t('Cancel', 'రద్దు')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(t('Confirm', 'నిర్ధారించండి')),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> signOut() async {
    ScaffoldMessenger.of(context).clearSnackBars();
    accessEpoch++;
    widget.api.releaseStation();
    setState(() {
      busy = true;
      data = {};
      qrToken = null;
    });
    try {
      if (!widget.api.demo) {
        try {
          await push.forget().timeout(const Duration(seconds: 4));
        } catch (_) {}
      }
      await widget.signOut();
    } catch (_) {
      if (mounted) setState(() => stale = true);
      toast(t('Sign-out failed', 'నిష్క్రమించలేకపోయాము'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      ('home', Icons.grid_view_rounded, t('Home', 'మొదలు')),
      ('fills', Icons.local_gas_station_outlined, t('Fills', 'ఇంధనం')),
      ('history', Icons.receipt_long_outlined, t('History', 'చరిత్ర')),
      if (manager || role == 'CUSTOMER')
        ('accounts', Icons.people_outline, t('Accounts', 'ఖాతాలు')),
      if (staff) ('shifts', Icons.schedule_outlined, t('Shifts', 'షిఫ్ట్‌లు')),
    ];
    final index = tabs.indexWhere(
      (r) => r.$1 == (tab == 'access' ? 'accounts' : tab),
    );
    final stationCount = items('stations').length;
    final name = (data['name'] as String?) ?? 'Bunkwise';
    final initial = name
        .split(' ')
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((v) => v.characters.first)
        .join()
        .toUpperCase();
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        titleSpacing: 16,
        title: data.isEmpty
            ? const Brand()
            : InkWell(
                onTap: stationCount <= 1 || busy || refreshing
                    ? null
                    : chooseStation,
                child: Row(
                  children: [
                    if (MediaQuery.sizeOf(context).width >= 380) ...[
                      CircleAvatar(
                        backgroundColor: colors.secondaryContainer,
                        foregroundColor: colors.secondary,
                        radius: 19,
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data['station'],
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            "${widget.api.demo ? t('Demo · ', 'నమూనా · ') : ''}${roleText(role)}",
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (stationCount > 1)
                      const Icon(Icons.unfold_more, size: 18),
                  ],
                ),
              ),
        actions: [
          widget.language,
          PopupMenuButton<String>(
            tooltip: t('Menu', 'మెనూ'),
            onSelected: (s) {
              if (s == 'refresh') {
                reload();
              } else if (s == 'settings') {
                messaging();
              } else if (s == 'station') {
                chooseStation();
              } else if (s == 'access' && role == 'OWNER') {
                go('access');
              } else if (s == 'logout') {
                signOut();
              }
            },
            enabled: !busy,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'refresh',
                child: Text(t('Refresh', 'తాజా సమాచారం')),
              ),
              if (stationCount > 1)
                PopupMenuItem(
                  value: 'station',
                  child: Text(t('Switch station', 'స్టేషన్ మార్చండి')),
                ),
              if (role == 'OWNER' && data['accessMembers'] is List)
                PopupMenuItem(
                  value: 'access',
                  child: Text(t('Station access', 'స్టేషన్ అనుమతులు')),
                ),
              if (data.isNotEmpty && widget.api.notifications != null)
                PopupMenuItem(
                  value: 'settings',
                  child: Text(t('Notifications', 'నోటిఫికేషన్లు')),
                ),
              if (widget.web != null)
                PopupMenuItem(value: 'web', child: widget.web),
              PopupMenuItem(
                value: 'logout',
                child: Text(
                  widget.api.demo
                      ? t('Switch role', 'పాత్ర మార్చండి')
                      : t('Sign out', 'నిష్క్రమించండి'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(minHeight: 3),
            if (stale)
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (accessDenied) ...[
                          Text(
                            t('Station access needed', 'స్టేషన్ అనుమతి అవసరం'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          gap,
                          Text(
                            t(
                              'You’re signed in. Ask your station owner to link your account or restore access, then try again.',
                              'మీరు లాగిన్ అయ్యారు. మీ ఖాతాను జత చేయమని లేదా అనుమతి పునరుద్ధరించమని యజమానిని అడిగి మళ్లీ ప్రయత్నించండి.',
                            ),
                          ),
                        ] else
                          Text(
                            t(
                              'Cannot load your station. Check your connection and try again.',
                              'స్టేషన్ వివరాలు అందలేదు. ఇంటర్నెట్ తనిఖీ చేసి మళ్లీ ప్రయత్నించండి.',
                            ),
                          ),
                        gap,
                        FilledButton(
                          onPressed: busy ? null : reload,
                          child: Text(t('Retry', 'మళ్లీ ప్రయత్నించండి')),
                        ),
                        if (!widget.api.demo)
                          TextButton(
                            onPressed: busy ? null : signOut,
                            child: Text(t('Sign out', 'నిష్క్రమించండి')),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            else if (data.isNotEmpty)
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: AbsorbPointer(
                      absorbing: busy,
                      child: RefreshIndicator(
                        onRefresh: reload,
                        child: ListView(
                          key: ValueKey('${data['stationId']}-$tab'),
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 36),
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: switch (tab) {
                            'home' => home(),
                            'fills' => fills(),
                            'history' => history(),
                            'shifts' => shifts(),
                            'access' when role == 'OWNER' => access(),
                            _ => accounts(),
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: data.isEmpty
          ? null
          : NavigationBar(
              selectedIndex: index < 0 ? 0 : index,
              onDestinationSelected: busy ? null : (i) => go(tabs[i].$1),
              labelBehavior:
                  MediaQuery.sizeOf(context).width < 360 ||
                      MediaQuery.textScalerOf(context).scale(12) > 14
                  ? NavigationDestinationLabelBehavior.onlyShowSelected
                  : NavigationDestinationLabelBehavior.alwaysShow,
              destinations: [
                for (final d in tabs)
                  NavigationDestination(icon: Icon(d.$2), label: d.$3),
              ],
            ),
    );
  }

  Future<void> chooseStation() async {
    final result = await ask(t('Change station', 'స్టేషన్ మార్చండి'), [
      Field(
        'stationId',
        t('Station', 'బంక్'),
        options: {for (final s in items('stations')) s['id']: s['name']},
      ),
    ]);
    if (result != null && mounted) await reload(station: result['stationId']);
  }

  Widget label(String value) => Padding(
    padding: const EdgeInsets.only(top: 19, bottom: 10),
    child: Text(
      value,
      style: const TextStyle(
        fontSize: 20,
        letterSpacing: -.6,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
  Widget card(String title, String detail, {List<Widget> actions = const []}) =>
      Panel(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            if (detail.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  detail,
                  style: TextStyle(color: colors.onSurfaceVariant, height: 1.5),
                ),
              ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: actions),
              ),
          ],
        ),
        margin: 10,
      );
  Widget action(String label, VoidCallback callback, {bool primary = false}) =>
      primary
      ? FilledButton(onPressed: callback, child: Text(label))
      : OutlinedButton(onPressed: callback, child: Text(label));
  Widget metric(String title, dynamic amount) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: colors.onSurfaceVariant)),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            money(amount),
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.bold,
              letterSpacing: -.7,
            ),
          ),
        ),
      ],
    ),
  );
  List<Widget> home() {
    final bills = items('bills').where((b) => b['reversed'] != true);
    final account = items('customers').firstOrNull;
    final amount = bills.fold<int>(0, (sum, b) => sum + (b['amount'] as int));
    final now = widget.now();
    final reqs = items('requests').where(
      (r) =>
          !isExpired(r, now) &&
          {'PENDING', 'APPROVED', 'DISPENSING'}.contains(r['status']),
    );
    final daily = items('daily').toList()
      ..sort((a, b) => b['day'].compareTo(a['day']));
    final d = daily.firstOrNull;
    final due = items('customers').fold<int>(
      0,
      (sum, c) => sum + (c['principal'] as int) + (c['interest'] as int),
    );
    final fuels = products.map((p) => p['name'] as String).toSet().toList();
    final pending = role == 'CUSTOMER'
        ? reqs.where((r) => r['status'] == 'PENDING').firstOrNull
        : null;
    return [
      if (pending == null)
        Row(
          children: [
            Expanded(
              child: Text(
                role == 'DRIVER'
                    ? t('My fills', 'నా ఇంధనం')
                    : role == 'CUSTOMER'
                    ? t('My account', 'నా ఖాతా')
                    : t('Overview', 'వివరాలు'),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -1,
                ),
              ),
            ),
            if (manager && d != null)
              TextButton.icon(
                onPressed: reports,
                icon: const Icon(Icons.calendar_today_outlined, size: 17),
                label: Text(t('Today', 'ఈ రోజు')),
              ),
          ],
        ),
      gap,
      if (pending != null) ...[fillCard(pending), gap],
      if (role == 'CUSTOMER' && account != null)
        MoneyHero(
          t('Available credit', 'అందుబాటులో ఉన్న అరువు'),
          money(account['available']),
          "${t('Total due', 'మొత్తం బాకీ')}  ${money(due)}",
        )
      else
        MoneyHero(
          d != null
              ? t('Sales today', 'ఈ రోజు అమ్మకాలు')
              : t('Recent bills', 'ఇటీవలి బిల్లులు'),
          money(d?['sales'] ?? amount),
          "${d?['bills'] ?? bills.length} ${t('bills', 'బిల్లులు')}   •   ${litres(d?['volume'] ?? bills.fold<int>(0, (s, b) => s + (b['volume'] as int)))}",
        ),
      gap,
      if (manager) ...[
        Panel(
          Row(
            children: [
              metric(t('Collections', 'వసూళ్లు'), d?['collections']),
              Container(
                width: 1,
                height: 60,
                margin: const EdgeInsets.symmetric(horizontal: 14),
                color: colors.outlineVariant,
              ),
              metric(t('Outstanding', 'బాకీ'), due),
            ],
          ),
        ),
        if (products.isNotEmpty) ...[
          Row(
            children: [
              Expanded(child: label(t('Fuel stock', 'ఇంధన నిల్వ'))),
              TextButton(
                onPressed: nozzles,
                child: Text(
                  t(
                    '${products.length} nozzles →',
                    '${products.length} నాజిళ్లు →',
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            runSpacing: 12,
            children: [
              for (final f in fuels)
                FractionallySizedBox(widthFactor: .5, child: gauge(f)),
            ],
          ),
          gap,
        ],
      ],
      if (staff) ...[
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => scan(repay: true),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.wallet_outlined, size: 19),
                label: Text(t('Collect', 'వసూలు')),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => sale(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: const Icon(Icons.add),
                label: Text(t('New sale', 'కొత్త బిల్లు')),
              ),
            ),
          ],
        ),
        gap,
        OutlinedButton.icon(
          onPressed: () => scan(),
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(t('Scan QR for credit sale', 'అరువుకు QR స్కాన్ చేయండి')),
        ),
        TextButton.icon(
          onPressed: findAdvance,
          icon: const Icon(Icons.pin_outlined),
          label: Text(
            t('Use a one-time code', 'ఒక్కసారి వాడే కోడ్‌తో వెతకండి'),
          ),
        ),
      ] else ...[
        FilledButton.icon(
          onPressed: issue,
          icon: const Icon(Icons.qr_code),
          label: Text(t('Show my QR', 'నా QR చూపించు')),
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: revoke,
              child: Text(t('Revoke QR', 'QR రద్దు')),
            ),
            TextButton(
              onPressed: () => entry('DISPUTE'),
              child: Text(t('Report an issue', 'ఫిర్యాదు')),
            ),
          ],
        ),
      ],
      if (reqs.isNotEmpty)
        TextButton(
          onPressed: () => go('fills'),
          child: Text(
            t(
              'Active fills · ${reqs.length}',
              'ప్రస్తుత అభ్యర్థనలు · ${reqs.length}',
            ),
          ),
        ),
      if (role == 'CUSTOMER' && account != null) ...[
        FilledButton.icon(
          onPressed: () => preapprove(account),
          icon: const Icon(Icons.event_available_outlined),
          label: Text(t('Approve a future fill', 'ముందుగా ఇంధనానికి అనుమతి')),
        ),
        label(t('Account', 'ఖాతా')),
        statement(account),
      ],
      if (manager) ...[
        label(t('Station books', 'స్టేషన్ లెక్కలు')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            action(t('Reports', 'నివేదికలు'), reports),
            action(t('Inventory', 'నిల్వలు'), nozzles),
            for (final kind in [
              'PURCHASE',
              'SUPPLIER_PAYMENT',
              'EXPENSE',
              'DAY_CLOSE',
            ])
              action(statusText(kind), () => entry(kind)),
            if (role == 'OWNER')
              action(t('Add product', 'కొత్త ఉత్పత్తి'), addProduct),
          ],
        ),
      ],
      label(t('Latest activity', 'ఇటీవలి కార్యకలాపాలు')),
      ...history(limit: 3),
    ];
  }

  Widget gauge(String name) {
    final group = products.where((p) => p['name'] == name);
    final stock = group.fold<int>(0, (s, p) => s + (p['stock'] as int));
    final capacity = group.any((p) => p['capacity'] == null)
        ? null
        : group.fold<int>(0, (s, p) => s + (p['capacity'] as int));
    return StockGauge(fuelName(name, te), stock, capacity);
  }

  void showSheet(String title, List<Widget> children) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .84,
          ),
          child: SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [label(title), ...children],
            ),
          ),
        ),
      );
  void nozzles() => showSheet(t('Nozzle activity', 'నాజిళ్ల వివరాలు'), [
    for (final p in products)
      Panel(
        Row(
          children: [
            Pump(p['nozzle']),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    nozzleText(p),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text("${t('Stock', 'నిల్వ')} · ${litres(p['stock'])}"),
                  if (items('bills')
                          .where(
                            (b) =>
                                b['productId'] == p['id'] &&
                                b['reversed'] != true,
                          )
                          .firstOrNull
                      case final b?)
                    Text(
                      "${t('Last sale', 'చివరి అమ్మకం')}  ${money(b['amount'])} · ${b['staff'] ?? ''}",
                    ),
                  if (role == 'OWNER')
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        submitForm(
                          'price',
                          t('Set price', 'ధర మార్చండి'),
                          [price()],
                          extra: {'productId': p['id']},
                          note: fuelName(p['name'], te),
                        );
                      },
                      child: Text(t('Edit price', 'ధర మార్చండి')),
                    ),
                ],
              ),
            ),
          ],
        ),
        margin: 12,
      ),
  ]);
  void watchPush() => unawaited(
    push.restore(data, widget.api.notifications, () {
      if (mounted && visible && !busy) reload(silent: true);
    }),
  );
  Future<void> messaging() async {
    final send = widget.api.notifications;
    if (send == null) return;
    final station = {'stationId': data['stationId']};
    try {
      final prefs = await send('state', station);
      if (!mounted) return;
      final usage = prefs['usage'];
      final v = await ask(
        t('Notifications', 'నోటిఫికేషన్లు'),
        [
          Field(
            'language',
            t('Message language', 'సందేశాల భాష'),
            initial: prefs['language'] ?? (te ? 'te' : 'en'),
            options: const {'en': 'English', 'te': 'తెలుగు'},
          ),
          if (role == 'CUSTOMER')
            Field(
              'wa',
              'WhatsApp',
              initial: prefs['whatsapp'] == true ? 'yes' : 'no',
              options: {
                'yes': t('Allow paid templates', 'సందేశాలు అనుమతించండి'),
                'no': t('Off', 'వద్దు'),
              },
            ),
          if (DevicePush.configured || prefs['push'] == true)
            Field(
              'push',
              t('Push notifications', 'పుష్ సందేశాలు'),
              initial: 'keep',
              options: {
                'keep': t('No change', 'మార్పు లేదు'),
                if (DevicePush.configured)
                  'enable': t('Use this device', 'ఈ పరికరం వాడండి'),
                'clear': t('Disable', 'ఆపు'),
              },
            ),
          if (role == 'OWNER' && usage != null)
            Field(
              'alert',
              t('Spending alert ₹', 'ఖర్చు హెచ్చరిక ₹'),
              digits: 2,
              initial: decimal(usage['alertPaise']),
            ),
        ],
        note: usage == null
            ? null
            : "WhatsApp · ${usage['whatsapp']}    Push · ${usage['push']}\n${t('Estimated', 'అంచనా')} ${money(usage['estimatedPaise'])}  ·  ${t('Failed', 'విఫలం')} ${usage['failed']}",
      );
      if (v == null) return;
      final token = v['push'] == 'enable' ? await push.enable() : null;
      await send('preferences', {
        'pushToken': ?token,
        ...station,
        'language': v['language'],
        'whatsapp': v['wa'] == 'yes',
        'clearPush': v['push'] == 'clear',
      });
      if (token != null && mounted) {
        await push.remember(data);
        if (mounted) watchPush();
      }
      if (v['push'] == 'clear') await push.forget();
      if (v['alert'] != null) {
        await send('budget', {...station, 'alertPaise': v['alert']});
      }
      toast(t('Saved', 'నమోదు అయింది'));
    } catch (_) {
      toast(
        t(
          'Notification settings unavailable.',
          'సందేశాల సెట్టింగ్‌లు అందుబాటులో లేవు.',
        ),
      );
    }
  }

  void reports() {
    final days = items('daily')..sort((a, b) => b['day'].compareTo(a['day']));
    final suppliers = items('suppliers');
    showSheet(t('Sales and collections', 'అమ్మకాలు, వసూళ్లు'), [
      if (suppliers.isNotEmpty)
        label(t('Supplier balances', 'సరఫరాదారుల బాకీలు')),
      for (final supplier in suppliers)
        ValueRow(supplier['name'], money(supplier['due'])),
      for (final d in days)
        card(
          "${d['day']} · ${money(d['sales'])}",
          "${d['bills']} ${t('bills', 'బిల్లులు')} · ${litres(d['volume'])}\n${t('Collections', 'వసూళ్లు')} ${money(d['collections'])}",
        ),
    ]);
  }

  String fuel(Json r) =>
      fuelName(product(r['productId'])?['name'] ?? t('Fuel', 'ఇంధనం'), te);
  String details(Json r) => [
    if (r['customer'] != null) r['customer'],
    if (r['driver'] != null) r['driver'],
    r['vehicle'],
    fuel(r),
    money(r['amount']),
    if (r['rate'] != null) "${money(r['rate'])}/L",
  ].whereType<String>().where((v) => v.isNotEmpty).join(' · ');

  List<Widget> fills() {
    final requests = items('requests');
    return [
      label(t('Fuel requests', 'ఇంధన అభ్యర్థనలు')),
      if (role == 'CUSTOMER' && items('customers').isNotEmpty)
        FilledButton.icon(
          onPressed: () => preapprove(items('customers').first),
          icon: const Icon(Icons.event_available_outlined),
          label: Text(t('Approve a future fill', 'ముందుగా ఇంధనానికి అనుమతి')),
        ),
      if (requests.isEmpty) Text(t('No requests', 'అభ్యర్థనలు లేవు')),
      for (final r in requests) fillCard(r),
    ];
  }

  Widget fillCard(Json r) {
    final now = widget.now();
    final status = isExpired(r, now) ? 'EXPIRED' : r['status'];
    final mine = staff && r['mine'] == true;
    if (role == 'CUSTOMER' && status == 'PENDING') {
      final seconds =
          (timeLeft(r, now)!.inMicroseconds / Duration.microsecondsPerSecond)
              .ceil()
              .clamp(1, 300);
      final timer =
          '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: label(t('Fuel approval', 'ఇంధన అనుమతి'))),
              const Icon(Icons.timer_outlined),
              Text(timer),
            ],
          ),
          MoneyHero(
            t('Maximum charge', 'గరిష్ఠ మొత్తం'),
            money(r['amount']),
            r['customer'],
            nozzle: product(r['productId'])?['nozzle'],
          ),
          gap,
          Panel(
            Column(
              children: [
                if (r['driver'] != null)
                  ValueRow(t('Driver', 'డ్రైవర్'), r['driver']),
                ValueRow(t('Vehicle', 'వాహనం'), r['vehicle']),
                ValueRow(t('Station', 'బంక్'), data['station']),
                ValueRow(
                  t('Fuel', 'ఇంధనం'),
                  "${fuel(r)} · ${money(r['rate'])}/L",
                ),
                ValueRow(
                  t('Available now', 'అందుబాటులో ఉంది'),
                  money(items('customers').firstOrNull?['available']),
                  positive: true,
                ),
              ],
            ),
          ),
          gap,
          Text(
            t(
              'Valid for one fill. You’ll only be billed for the fuel dispensed.',
              'ఈ అనుమతి ఒక్కసారికే. పోసిన ఇంధనానికి మాత్రమే బిల్లు వస్తుంది.',
            ),
          ),
          gap,
          FilledButton.icon(
            onPressed: () => decide(r, true),
            icon: const Icon(Icons.check),
            label: Text(
              t(
                "Approve ${money(r['amount'])}",
                "${money(r['amount'])} అనుమతించు",
              ),
            ),
          ),
          TextButton(
            onPressed: () => decide(r, false),
            child: Text(
              t('Decline request', 'అభ్యర్థనను తిరస్కరించు'),
              style: TextStyle(color: colors.error),
            ),
          ),
        ],
      );
    }
    return card(
      "${r['advance'] == true ? t('Advance · ', 'ముందస్తు · ') : ''}${statusText(status)} · ${money(r['amount'])}",
      "${details(r)}\n${localTime(r['at'])}${status == 'PENDING' || status == 'APPROVED' ? '\n${t('Expires', 'గడువు')} ${localTime(r['expires'])}' : ''}",
      actions: [
        if (manager && ['APPROVED', 'DISPENSING', 'PENDING'].contains(status))
          action(t('Cancel fill', 'రద్దు'), () => cancelFill(r)),
        if (role == 'CUSTOMER' && r['advance'] == true && status == 'APPROVED')
          action(t('Cancel approval', 'అనుమతి రద్దు'), () => cancelAdvance(r)),
        if (mine && status == 'APPROVED' && r['advance'] != true)
          action(
            t('Start fill', 'ఇంధనం ప్రారంభించు'),
            () => start(r),
            primary: true,
          ),
        if (mine && status == 'DISPENSING')
          action(
            t('Complete bill', 'బిల్లు పూర్తి చేయండి'),
            () => sale(request: r),
            primary: true,
          ),
      ],
    );
  }

  List<Widget> history({int? limit, String? account}) {
    final all =
        [
            ...items('bills'),
            ...items('entries'),
            if (manager || role == 'CUSTOMER')
              for (final row in items('adjustments'))
                {
                  ...row,
                  'kind': 'ADJUSTMENT',
                  'label': row['reason'],
                  'amount': row['delta'],
                },
          ].where((v) => account == null || v['customerId'] == account).toList()
          ..sort((a, b) => b['at'].compareTo(a['at']));
    return [
      if (limit == null) label(t('Recent activity', 'ఇటీవలి లావాదేవీలు')),
      if (all.isEmpty) Text(t('No recent activity', 'ఇటీవలి లావాదేవీలు లేవు')),
      for (final e in all.take(limit ?? all.length))
        card(
          "${e['kind'] == 'ADJUSTMENT'
              ? t('Principal adjustment', 'అసలు బాకీ సవరణ')
              : e['kind'] == null
              ? fuel(e)
              : statusText(e['kind'])} · ${money(e['amount'])}",
          [
            if (e['reversed'] == true) t('REVERSED', 'రద్దయింది'),
            localTime(e['at']),
            if (e['method'] != null) statusText(e['method']),
            if (e['volume'] != null) litres(e['volume']),
            e['label'],
            e['customer'],
            e['vehicle'],
            e['reference'],
            if (e['principal'] != null)
              "${t('Principal', 'అసలు')} ${money(e['principal'])}",
            if (e['interest'] != null)
              "${t('Interest', 'వడ్డీ')} ${money(e['interest'])}",
            if (limit == null) "\n#${e['id']}",
          ].whereType<String>().where((v) => v.isNotEmpty).join('  '),
          actions: [
            if (e['kind'] == null || e['kind'] == 'REPAYMENT')
              action(t('Receipt', 'రసీదు'), () => openReceipt(e['id'])),
            if (manager &&
                widget.api.proofs != null &&
                ['PURCHASE', 'EXPENSE'].contains(e['kind']))
              action(
                t('Receipt photo', 'రసీదు ఫోటో'),
                () => showDialog<void>(
                  context: context,
                  builder: (_) => ProofDialog(
                    api: widget.api,
                    station: data['stationId'],
                    entry: e,
                    te: te,
                  ),
                ),
              ),
          ],
        ),
    ];
  }

  Widget statement(Json c) => card(
    c['name'],
    [
      if (c['phone'] != '') c['phone'],
      if (manager && (c['address'] ?? '') != '')
        "${t('Address', 'చిరునామా')} · ${c['address']}",
      "${t('Credit limit', 'అరువు పరిమితి')} · ${money(c['limit'])}",
      "${t('Principal', 'అసలు')} · ${money(c['principal'])}",
      "${t('Interest', 'వడ్డీ')} · ${money(c['interest'])}",
      "${t('Total due', 'మొత్తం బాకీ')} · ${money(c['principal'] + c['interest'])}",
      "${t('Available', 'అందుబాటులో')} · ${money(c['available'])}",
      if (c['dueDays'] != null)
        t(
          "Due in ${c['dueDays']} days · ${c['graceDays']} grace days",
          "గడువు ${c['dueDays']} రోజులు · మినహాయింపు ${c['graceDays']} రోజులు",
        ),
      if (c['blockAfterDays'] != null &&
          (c['daysLate'] ?? 0) > c['blockAfterDays'])
        t(
          'Credit paused for overdue principal',
          'గడువు దాటిన అసలు బకాయితో అరువు ఆగింది',
        ),
      if (c['daysLate'] != null)
        t(
          "Overdue days · ${c['daysLate']}",
          "గడువు దాటిన రోజులు · ${c['daysLate']}",
        ),
      if (c['blockAfterDays'] != null)
        t(
          "Pause after ${c['blockAfterDays']} overdue days",
          "గడువు దాటి ${c['blockAfterDays']} రోజుల తర్వాత అరువు ఆపాలి",
        ),
      if (c['rateBps'] is num)
        t(
          "Annual interest ${decimal((c['rateBps'] as num).round())}%",
          "వార్షిక వడ్డీ ${decimal((c['rateBps'] as num).round())}%",
        ),
    ].whereType<String>().join('\n'),
    actions: [
      if (manager &&
          c['loginLinked'] == false &&
          !widget.api.demo &&
          (role == 'OWNER' || c['phone'] != ''))
        action(
          t('Link verified customer', 'ధృవీకరించిన ఖాతాదారుని జత చేయండి'),
          () async {
            final station = data['stationId'];
            final phone = c['phone'] != ''
                ? c['phone']
                : (await ask(t('Verified customer phone', 'ధృవీకరించిన ఫోన్'), [
                    phoneField(),
                  ]))?['phone'];
            if (!mounted || phone == null || station != data['stationId']) {
              return;
            }
            if (await confirm(
                  t(
                    'Link verified customer?',
                    'ధృవీకరించిన ఖాతాదారుని జత చేయాలా?',
                  ),
                  "${c['name']}\n$phone",
                ) &&
                mounted &&
                manager &&
                station == data['stationId']) {
              await run(c['phone'] == '' ? 'link_paper_phone' : 'link', {
                'role': 'CUSTOMER',
                'phone': phone,
                'customerId': c['id'],
              });
            }
          },
        ),
      if (role == 'OWNER') ...[
        action(t('Edit terms', 'నిబంధనలు'), () => terms(c)),
        action(
          t('Set available credit', 'అందుబాటులో అరువు మార్చు'),
          () => setAvailable(c),
        ),
        action(
          t('Adjust outstanding principal', 'అసలు బాకీ సవరించు'),
          () => adjustPrincipal(c),
        ),
      ],
      action(
        t('History', 'చరిత్ర'),
        () => showSheet(c['name'], history(account: c['id'])),
      ),
      if (manager || role == 'CUSTOMER')
        action(
          t('Statement', 'స్టేట్‌మెంట్'),
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AccountStatement(
                api: widget.api,
                state: data,
                account: c,
                te: te,
              ),
            ),
          ),
        ),
      if (manager) action(t('Collect', 'వసూలు'), () => collectPayment(c)),
      action(t('Add driver', 'డ్రైవర్ చేర్చు'), () => addPerson(c['id'])),
    ],
  );
  List<Widget> accounts() => [
    label(t('Accounts', 'ఖాతాలు')),
    if (manager)
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          action(
            t('Add customer', 'ఖాతా తెరవండి'),
            () => addPerson(null),
            primary: true,
          ),
          if (!widget.api.demo) action(t('Link user', 'యూజర్ జతచేయండి'), link),
          if (role == 'OWNER') ...[
            if (data['accessMembers'] is List)
              action(
                t('Station access', 'స్టేషన్ అనుమతులు'),
                () => go('access'),
              ),
            action(
              t('Manager limit', 'మేనేజర్ పరిమితి'),
              () => submitForm(
                'policy',
                t('Manager limit', 'మేనేజర్ పరిమితి'),
                [Field('limit', t('Limit ₹', 'పరిమితి ₹'), digits: 2)],
              ),
            ),
          ],
        ],
      ),
    const SizedBox(height: 12),
    if (manager)
      TextFormField(
        initialValue: search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          labelText: t('Name, phone or address', 'పేరు, ఫోన్ లేదా చిరునామా'),
        ),
        onChanged: (v) => setState(() => search = v.trim().toLowerCase()),
      ),
    gap,
    for (final c in items('customers').where(
      (c) => "${c['name']} ${c['phone']} ${manager ? c['address'] ?? '' : ''}"
          .toLowerCase()
          .contains(search),
    )) ...[
      statement(c),
      for (final d in items('drivers').where((d) => d['customerId'] == c['id']))
        card(
          d['name'],
          "${c['name']}\n${driverCap(d)}",
          actions: [
            action(
              t('Edit driver limits', 'డ్రైవర్ పరిమితులు మార్చు'),
              () => editDriverLimits(d),
            ),
            action(
              d['active']
                  ? t('Disable driver', 'డ్రైవర్ అనుమతి రద్దు')
                  : t('Enable driver', 'డ్రైవర్ అనుమతించు'),
              () => toggle(d),
            ),
          ],
        ),
    ],
  ];
  String memberDetail(Json member) => [
    roleText(member['role']),
    if (member['phoneLast4'] != null) "•••• ${member['phoneLast4']}",
  ].join(' · ');

  List<Widget> access() {
    final members = items('accessMembers').where(
      (m) =>
          m['id'] != data['userId'] &&
          m['active'] is bool &&
          const {
            'MANAGER',
            'ATTENDANT',
            'CUSTOMER',
            'DRIVER',
          }.contains(m['role']) &&
          "${m['name']} ${memberDetail(m)}".toLowerCase().contains(
            accessSearch,
          ),
    );
    return [
      label(t('Station access', 'స్టేషన్ అనుమతులు')),
      Text(
        t(
          'Manage who can use this station. Pausing access keeps their records and balances.',
          'ఈ స్టేషన్‌కు ఎవరు ప్రవేశించాలో నిర్ణయించండి. అనుమతి నిలిపినా రికార్డులు, బాకీలు అలాగే ఉంటాయి.',
        ),
      ),
      gap,
      if (!widget.api.demo)
        action(t('Link user', 'యూజర్ జతచేయండి'), link, primary: true),
      gap,
      TextFormField(
        initialValue: accessSearch,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          labelText: t(
            'Name, role or last 4 digits',
            'పేరు, పాత్ర లేదా చివరి 4 అంకెలు',
          ),
        ),
        onChanged: (v) => setState(() => accessSearch = v.trim().toLowerCase()),
      ),
      gap,
      if (members.isEmpty)
        Text(t('No matching members', 'సరిపోలే సభ్యులు లేరు')),
      for (final member in members)
        card(
          member['name'],
          "${memberDetail(member)}\n${member['active'] ? t('Active', 'అనుమతి ఉంది') : t('Paused', 'అనుమతి నిలిపివేశారు')}",
          actions: [
            action(
              member['active']
                  ? t('Pause access', 'అనుమతి నిలిపివేయండి')
                  : t('Restore access', 'అనుమతి పునరుద్ధరించండి'),
              () => setMemberAccess(member),
            ),
          ],
        ),
      TextButton(
        onPressed: () => go('accounts'),
        child: Text(t('Back to accounts', 'ఖాతాలకు తిరిగి వెళ్లండి')),
      ),
    ];
  }

  Widget handover(Json s) {
    final cash = s['cash'] - s['expectedCash'];
    final meter = s['closing'] - s['expectedMeter'];
    final discrepancy = cash != 0 || meter != 0;
    final product = products
        .where((p) => p['nozzle'] == s['nozzle'])
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label(t('Shift handover', 'షిఫ్ట్ అప్పగింత')),
        Panel(
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s['staff'] ?? '—',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      "${s['nozzle']} · ${fuelName(product?['name'] ?? '', te)}",
                    ),
                    Text(
                      localTime(s['at']),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Pump(s['nozzle']),
            ],
          ),
        ),
        gap,
        Panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('Fuel sold', 'ఇంధన అమ్మకాలు'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              ValueRow(
                t('Meter change', 'మీటర్ మార్పు'),
                litres(s['closing'] - s['opening']),
              ),
              ValueRow(
                t('Billed volume', 'బిల్లు పరిమాణం'),
                litres(s['expectedMeter'] - s['opening']),
              ),
              if (meter != 0) ValueRow(t('Difference', 'తేడా'), litres(meter)),
            ],
          ),
        ),
        gap,
        Panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('Cash count', 'నగదు లెక్క'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              ValueRow(
                t('Expected cash', 'అంచనా నగదు'),
                money(s['expectedCash']),
              ),
              ValueRow(t('Counted cash', 'లెక్కించిన నగదు'), money(s['cash'])),
              if (cash != 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: colors.error.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ValueRow(
                    cash < 0
                        ? t('Cash shortage', 'నగదు కొరత')
                        : t('Cash surplus', 'అదనపు నగదు'),
                    money(cash.abs()),
                  ),
                ),
            ],
          ),
        ),
        gap,
        if (discrepancy)
          Text(
            t(
              'The owner must review this difference before closing the shift.',
              'షిఫ్ట్ ముగించే ముందు యజమాని తేడా తనిఖీ చేయాలి.',
            ),
            style: TextStyle(color: colors.error),
          ),
        if (manager && (!discrepancy || role == 'OWNER')) ...[
          gap,
          action(t('Verify', 'నిర్ధారించండి'), () => verify(s), primary: true),
        ],
        const Divider(height: 30),
      ],
    );
  }

  List<Widget> shifts() => [
    if (manager && items('team').isNotEmpty)
      OutlinedButton.icon(
        onPressed: team,
        icon: const Icon(Icons.groups_outlined),
        label: Text(t('Station team', 'స్టేషన్ సిబ్బంది')),
      ),
    for (final s in items('shifts').where((s) => s['status'] == 'SUBMITTED'))
      handover(s),
    label(t('Attendance & shifts', 'హాజరు మరియు షిఫ్ట్‌లు')),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (ownShift == null)
          action(
            t('Open shift', 'షిఫ్ట్ ప్రారంభించండి'),
            openShift,
            primary: true,
          ),
        action(t('Check in', 'హాజరు'), () => entry('CHECK_IN')),
        action(t('Check out', 'నిష్క్రమణ'), () => entry('CHECK_OUT')),
      ],
    ),
    const SizedBox(height: 12),
    for (final s in items('shifts').where((s) => s['status'] != 'SUBMITTED'))
      card(
        "${s['staff']} · ${s['nozzle']}",
        [
          statusText(s['status']),
          localTime(s['at']),
          "${litres(s['opening'])} → ${litres(s['closing'])}",
          if (s['cash'] != null) "${t('Cash', 'నగదు')} ${money(s['cash'])}",
          if (s['expectedCash'] != null)
            "${t('Expected', 'అంచనా')} ${money(s['expectedCash'])} · ${litres(s['expectedMeter'])}",
        ].join('\n'),
        actions: [
          if (s['mine'] == true && s['status'] == 'OPEN')
            action(t('Close shift', 'షిఫ్ట్ ముగించండి'), () => closeShift(s)),
        ],
      ),
  ];

  void team() => showSheet(t('Station team', 'స్టేషన్ సిబ్బంది'), [
    for (final person in items('team'))
      Panel(
        ValueRow(person['name'] ?? '—', roleText(person['role'])),
        margin: 8,
        padding: 12,
      ),
    label(t('Recent attendance', 'ఇటీవలి హాజరు')),
    for (final e in items(
      'entries',
    ).where((e) => ['CHECK_IN', 'CHECK_OUT'].contains(e['kind'])))
      card(
        e['staff'] ?? '—',
        "${statusText(e['kind'])} · ${localTime(e['at'])}",
      ),
  ]);
}
