import 'dart:convert';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'bunk.dart';
import 'fuel.dart';

/// Only return a complete, reconciled set of pages for one ledger revision.
/// The RPC rechecks station, account and membership on every request.
Future<Json> readStatement(
  String month,
  Future<Json> Function(String, int) fetch,
) async {
  final lines = <Json>[];
  final ids = <String>{};
  Json? report;
  void check(bool ok) {
    if (!ok) throw const FormatException('Incomplete or changed statement');
  }

  do {
    final page = await fetch(report?['month'] ?? month, lines.length);
    final chunk = rows(page, 'rows');
    check(page['month'] == (month == 'current' ? page['currentMonth'] : month));
    check(
      page['count'] >= 0 &&
          page['version'] >= page['count'] &&
          (page['count'] == 0 || chunk.isNotEmpty),
    );
    if (report != null) {
      check(
        report['version'] == page['version'] &&
            report['count'] == page['count'] &&
            report['month'] == page['month'],
      );
    }
    report ??= page;
    for (final line in chunk) {
      check(
        ids.add(line['id']) &&
            line['p'] is int &&
            line['i'] is int &&
            (page['month'] == 'all' ||
                page['month'] == 'paper' ||
                line['date'].substring(0, 7) == page['month']),
      );
      lines.add(line);
    }
  } while (lines.length < report['count']);
  int p = report['openingP'], i = report['openingI'];
  for (final line in lines) {
    p += line['p'] as int;
    i += line['i'] as int;
  }
  check(
    lines.length == report['count'] &&
        p == report['closingP'] &&
        i == report['closingI'],
  );
  return {...report, 'rows': lines};
}

// The offline sample station is in India. Connected statements always use
// the server's immutable business dates, even on a phone in another zone.
Json sampleStatement(Json state, Json account, String period, DateTime now) {
  String date(DateTime t) => t
      .toUtc()
      .add(const Duration(hours: 5, minutes: 30))
      .toIso8601String()
      .substring(0, 10);
  final current = date(now).substring(0, 7);
  final month = period == 'current' ? current : period;
  final lines = <Json>[];
  int op = account['principal'], oi = account['interest'], cp = op, ci = oi;
  for (final source in ['bills', 'entries', 'adjustments']) {
    for (final row in rows(state, source)) {
      if (row['customerId'] != account['id'] || row['reversed'] == true) {
        continue;
      }
      if (source == 'bills' && row['method'] != 'CREDIT' ||
          source == 'entries' && row['kind'] != 'REPAYMENT') {
        continue;
      }
      final day = date(DateTime.parse(row['at']));
      final m = day.substring(0, 7);
      final int p = source == 'bills'
          ? row['amount']
          : source == 'entries'
          ? -(row['principal'] ?? row['amount'])
          : row['delta'];
      final int i = source == 'entries' ? -(row['interest'] ?? 0) : 0;
      if (month == 'all' || m.compareTo(month) >= 0) {
        op -= p;
        oi -= i;
      }
      if (month != 'all' && m.compareTo(month) > 0) {
        cp -= p;
        ci -= i;
      }
      if (month != 'all' && m != month) continue;
      final kind = source == 'bills'
          ? 'FUEL_CREDIT'
          : source == 'entries'
          ? 'CUSTOMER_REPAYMENT'
          : p > 0
          ? 'PRINCIPAL_INCREASE'
          : 'PRINCIPAL_DECREASE';
      lines.add({...row, 'kind': kind, 'p': p, 'i': i, 'date': day});
    }
  }
  lines.sort((a, b) => a['at'].compareTo(b['at']));
  return {
    'month': month,
    'currentMonth': current,
    'count': lines.length,
    'version': lines.length,
    'openingP': op,
    'openingI': oi,
    'closingP': cp,
    'closingI': ci,
    'rows': lines,
  };
}

String postingName(String kind, bool te) {
  final pair = switch (kind) {
    'CREDIT' => ('Credit purchase', 'అరువు కొనుగోలు'),
    'PAYMENT' => ('Principal payment', 'అసలు చెల్లింపు'),
    'INTEREST' => ('Interest charged', 'వడ్డీ విధింపు'),
    'INTEREST_PAYMENT' => ('Interest payment', 'వడ్డీ చెల్లింపు'),
    'WAIVER' => ('Interest waived', 'వడ్డీ మాఫీ'),
    'RATE' => ('Rate change', 'వడ్డీ రేటు మార్పు'),
    'OPENING_PRINCIPAL' => ('Opening principal', 'ప్రారంభ అసలు'),
    'OPENING_INTEREST' => ('Opening interest', 'ప్రారంభ వడ్డీ'),
    'FUEL_CREDIT' => ('Fuel purchase', 'ఇంధన కొనుగోలు'),
    'CUSTOMER_REPAYMENT' => ('Payment received', 'చెల్లింపు'),
    'FINANCIAL_REVERSAL' => ('Reversal', 'రివర్సల్'),
    'INTEREST_CHARGE' => ('Interest charged', 'వడ్డీ విధింపు'),
    'PRINCIPAL_INCREASE' => ('Principal increase', 'అసలు పెంపు'),
    'PRINCIPAL_DECREASE' => ('Principal decrease', 'అసలు తగ్గింపు'),
    _ => (kind, kind),
  };
  return te ? pair.$2 : pair.$1;
}

String statementCsv(Json v, String station, Json account, bool te) {
  String t(String en, String telugu) => te ? telugu : en;
  String field(Object? value) {
    var s = value?.toString() ?? '';
    if (RegExp(r'^\s*[=+@-]').hasMatch(s)) s = "'$s";
    return '"${s.replaceAll('"', '""')}"';
  }

  String amount(int n) => n > 0 ? decimal(n) : '';
  final paper = v['month'] == 'paper';
  int running = v['openingP'] + v['openingI'];
  final table = <List<Object?>>[
    [
      t('Station', 'స్టేషన్'),
      station,
      t('Account', 'ఖాతా'),
      account['name'],
      account['id'],
    ],
    [
      t('Period', 'కాలం'),
      paper
          ? t('Paper register', 'పాత ఖాతా పుస్తకం')
          : v['month'] == 'all'
          ? t('Full ledger', 'పూర్తి ఖాతా పుస్తకం')
          : v['month'],
      t('Transactions', 'లావాదేవీలు'),
      v['count'],
    ],
    [
      '',
      t('Principal INR', 'అసలు INR'),
      t('Interest INR', 'వడ్డీ INR'),
      t('Total INR', 'మొత్తం INR'),
    ],
    // Opening principal and interest already have their own dated archive rows.
    if (!paper)
      [
        t('Opening balance', 'ప్రారంభ బకాయి'),
        decimal(v['openingP']),
        decimal(v['openingI']),
        decimal(running),
      ],
    [
      paper
          ? t('Balance at transfer', 'బదిలీ సమయానికి బకాయి')
          : t('Closing balance', 'ముగింపు బకాయి'),
      decimal(v['closingP']),
      decimal(v['closingI']),
      decimal(v['closingP'] + v['closingI']),
    ],
    [],
    [
      t('Business date', 'వ్యాపార తేదీ'),
      t('Transaction', 'లావాదేవీ'),
      t('Principal debit', 'అసలు డెబిట్'),
      t('Principal credit', 'అసలు క్రెడిట్'),
      t('Interest debit', 'వడ్డీ డెబిట్'),
      t('Interest credit', 'వడ్డీ క్రెడిట్'),
      t('Balance INR', 'బకాయి INR'),
      t('Method', 'పద్ధతి'),
      t('Vehicle', 'వాహనం'),
      t('Receipt ID', 'రసీదు ID'),
      paper
          ? t('Entry number', 'నమోదు సంఖ్య')
          : t('Transaction ID', 'లావాదేవీ ID'),
      t('Reverses ID', 'రివర్సల్ ID'),
      paper ? t('Reference', 'వివరం') : t('Reason', 'కారణం'),
    ],
    for (final r in rows(v, 'rows'))
      [
        r['date'],
        postingName(r['kind'], te),
        amount(r['p']),
        amount(-r['p']),
        amount(r['i']),
        amount(-r['i']),
        decimal(running += (r['p'] as int) + (r['i'] as int)),
        r['method'],
        r['vehicle'],
        r['receipt'],
        r['id'],
        r['original'],
        r['reason'],
      ],
  ];
  return '\uFEFF${table.map((row) => row.map(field).join(',')).join('\r\n')}';
}

class AccountStatement extends StatefulWidget {
  const AccountStatement({
    super.key,
    required this.api,
    required this.state,
    required this.account,
    required this.te,
  });
  final BunkApi api;
  final Json state, account;
  final bool te;
  @override
  State<AccountStatement> createState() => _AccountStatementState();
}

class _AccountStatementState extends State<AccountStatement> {
  String month = 'current';
  int limit = 10;
  Json? report;
  bool loading = true;
  String t(String en, String te) => widget.te ? te : en;
  @override
  void initState() {
    super.initState();
    load('current');
  }

  Future<void> load(String period) async {
    setState(() {
      month = period;
      loading = true;
      limit = 10;
      report = null;
    });
    try {
      final v = await readStatement(period, (m, offset) async {
        if (!mounted) throw const StationAccessChanged();
        if (widget.api.demo) {
          return sampleStatement(
            widget.state,
            widget.account,
            m,
            DateTime.now(),
          );
        }
        return widget.api.statementPage(
          widget.state['stationId'],
          widget.account['id'],
          m,
          offset,
        );
      });
      if (mounted) {
        setState(() {
          report = v;
          month = v['month'];
        });
      }
    } catch (_) {
      // Never share an incomplete ledger or fall back to the sample station.
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void change(int delta) {
    final m = DateTime.parse('$month-01');
    load(
      DateTime.utc(m.year, m.month + delta).toIso8601String().substring(0, 7),
    );
  }

  Future<void> save(BuildContext anchor, Json v) async {
    try {
      final origin = anchor.findRenderObject() as RenderBox;
      final csv = statementCsv(
        v,
        widget.state['station'],
        widget.account,
        widget.te,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(utf8.encode(csv)),
              mimeType: 'text/csv',
            ),
          ],
          fileNameOverrides: ['Bunkwise-${widget.account['id']}-$month.csv'],
          sharePositionOrigin: origin.localToGlobal(Offset.zero) & origin.size,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              t('Could not share the file.', 'ఫైల్ పంచుకోలేకపోయాం.'),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = report;
    final all = month == 'all';
    final paper = month == 'paper';
    final hasPaper =
        widget.account['paperHistory'] == true &&
        ['OWNER', 'CUSTOMER'].contains(widget.state['role']);
    return FuelScreen([
      Text(
        widget.account['name'],
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      Text(
        paper
            ? t('Paper register', 'పాత ఖాతా పుస్తకం')
            : all
            ? t('Full ledger', 'పూర్తి ఖాతా పుస్తకం')
            : t('Monthly statement', 'నెలవారీ స్టేట్‌మెంట్'),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (loading)
        const LinearProgressIndicator()
      else if (v == null) ...[
        Text(
          t(
            'The ledger changed or could not be loaded.',
            'ఖాతా మారింది లేదా లోడ్ కాలేదు.',
          ),
        ),
        OutlinedButton(
          onPressed: () => load(month),
          child: Text(t('Try again', 'మళ్లీ ప్రయత్నించండి')),
        ),
      ] else ...[
        if (!all && !paper)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: t('Previous month', 'గత నెల'),
                onPressed: month == '1000-01' ? null : () => change(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(child: Text(month)),
              IconButton(
                tooltip: t('Next month', 'తరువాతి నెల'),
                onPressed: month == v['currentMonth'] ? null : () => change(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        OutlinedButton(
          onPressed: () => load(all || paper ? 'current' : 'all'),
          child: Text(
            all || paper
                ? t('Monthly statement', 'నెలవారీ స్టేట్‌మెంట్')
                : t('Full ledger', 'పూర్తి ఖాతా పుస్తకం'),
          ),
        ),
        if (hasPaper && !paper)
          OutlinedButton(
            onPressed: () => load('paper'),
            child: Text(t('Paper register', 'పాత ఖాతా పుస్తకం')),
          ),
        if (paper)
          Text(
            t(
              'These old entries explain the opening balance. For amounts due today, open the monthly statement.',
              'ఈ పాత లావాదేవీలు ప్రారంభ బకాయిలో ఉన్నాయి. ప్రస్తుత బకాయి కోసం నెలవారీ స్టేట్‌మెంట్ చూడండి.',
            ),
          ),
        const SizedBox(height: 8),
        for (final item in [
          if (paper) ...[
            (t('Principal at transfer', 'బదిలీ సమయానికి అసలు'), v['closingP']),
            (t('Interest at transfer', 'బదిలీ సమయానికి వడ్డీ'), v['closingI']),
            (
              t('Balance at transfer', 'బదిలీ సమయానికి బకాయి'),
              v['closingP'] + v['closingI'],
            ),
          ] else ...[
            (
              t('Opening balance', 'ప్రారంభ బకాయి'),
              v['openingP'] + v['openingI'],
            ),
            (
              t('Net principal change', 'అసలులో మార్పు'),
              v['closingP'] - v['openingP'],
            ),
            (
              t('Net interest change', 'వడ్డీలో మార్పు'),
              v['closingI'] - v['openingI'],
            ),
            (
              t('Closing balance', 'ముగింపు బకాయి'),
              v['closingP'] + v['closingI'],
            ),
          ],
        ])
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [Text(item.$1), Text(money(item.$2))],
            ),
          ),
        const SizedBox(height: 8),
        Builder(
          builder: (anchor) => FilledButton.icon(
            onPressed: () => save(anchor, v),
            icon: const Icon(Icons.ios_share),
            label: Text(
              t('Save or share CSV', 'CSV భద్రపరచండి లేదా పంచుకోండి'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(t("${v['count']} transactions", "${v['count']} లావాదేవీలు")),
        for (final r in rows(v, 'rows').take(limit))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${postingName(r['kind'], widget.te)} · ${money(r['p'] + r['i'])}',
            ),
            subtitle: Text(
              [
                r['date'],
                r['vehicle'],
                r['reason'],
              ].whereType<String>().join(' · '),
            ),
          ),
        if (limit < v['count'])
          OutlinedButton(
            onPressed: () => setState(() => limit += 30),
            child: Text(t('Show more transactions', 'మరిన్ని లావాదేవీలు')),
          ),
      ],
    ]);
  }
}
