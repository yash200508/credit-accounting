import 'package:material_ui/material_ui.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'bunk.dart';
import 'design.dart';
import 'forms.dart';

class FuelScreen extends StatelessWidget {
  const FuelScreen(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(centerTitle: true, title: const Brand()),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: children,
          ),
        ),
      ),
    ),
  );
}

class Keypad extends StatefulWidget {
  const Keypad({
    super.key,
    required this.product,
    required this.te,
    this.request,
    this.lookup,
    this.vehicle,
  });
  final Json product;
  final Json? request, lookup;
  final String? vehicle;
  final bool te;
  @override
  State<Keypad> createState() => _KeypadState();
}

class _KeypadState extends State<Keypad> {
  bool byVolume = false, replace = false;
  String raw = '';
  late String? vehicle = widget.vehicle;
  String t(String en, String te) => widget.te ? te : en;
  bool get approval => widget.lookup != null;
  int get digits => byVolume ? 3 : 2;
  int get rate => widget.request?['rate'] ?? widget.product['rate'];
  int get number =>
      scaled(
        raw.endsWith('.') ? raw.substring(0, raw.length - 1) : raw,
        digits: digits,
      ) ??
      0;
  int get amount => byVolume ? costOf(number, rate) : number;
  int get volume => byVolume ? number : volumeOf(number, rate);
  void tap(String key) {
    setState(() {
      if (key == 'delete') {
        if (raw.isNotEmpty) raw = raw.substring(0, raw.length - 1);
      } else {
        final start = replace ? '' : raw;
        final next = key == '.' && start.isEmpty ? '0.' : start + key;
        if (RegExp(r'^\d{1,7}(?:\.\d*)?$').hasMatch(next) &&
            next.split('.').last.length <= (next.contains('.') ? digits : 7)) {
          raw = next;
        }
      }
      replace = false;
    });
  }

  Future<void> editVehicle() async {
    final v = await collect(context, t('Edit vehicle', 'వాహనం మార్చండి'), [
      Field('vehicle', t('Vehicle', 'వాహనం'), initial: vehicle ?? ''),
    ], widget.te);
    if (v != null && mounted) setState(() => vehicle = v['vehicle']);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final q = widget.request;
    final p = widget.product;
    final cap = approval ? widget.lookup!['available'] : q?['amount'];
    final stock = p['stock'];
    final over = cap != null && amount > cap;
    final short = stock != null && volume > stock;
    final valid =
        amount > 0 &&
        volume > 0 &&
        !over &&
        !short &&
        (!approval || vehicleNumber(vehicle) != null);
    final display = raw.isEmpty
        ? '0'
        : raw.contains('.')
        ? raw
        : indian(int.parse(raw) * (byVolume ? 1000 : 100), digits);
    return FuelScreen([
      Row(
        children: [
          Expanded(
            child: Text(
              approval
                  ? t('Credit sale', 'అరువు విక్రయం')
                  : t('New bill', 'కొత్త బిల్లు'),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
              ),
            ),
          ),
          Flexible(
            child: Container(
              decoration: BoxDecoration(
                color: c.secondaryContainer,
                borderRadius: BorderRadius.circular(24),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(
                "${p['nozzle']} · ${fuelName(p['name'], widget.te)}",
                style: TextStyle(
                  color: c.secondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
      gap,
      if (widget.lookup != null || q != null)
        Panel(
          Row(
            children: [
              Icon(Icons.qr_code_scanner, color: c.tertiary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.lookup?['name'] ?? q?['customer'] ?? '',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      [
                        widget.lookup?['driver'] ?? q?['driver'],
                        vehicle ?? q?['vehicle'],
                      ].whereType<String>().join(' · '),
                    ),
                  ],
                ),
              ),
              if (approval)
                IconButton(
                  onPressed: editVehicle,
                  icon: const Icon(Icons.edit_outlined),
                ),
            ],
          ),
        ),
      gap,
      if (approval)
        Center(
          child: Text(
            t('Maximum amount', 'గరిష్ఠ మొత్తం'),
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 15),
          ),
        )
      else
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(t('Amount', 'మొత్తం'))),
            ButtonSegment(value: true, label: Text(t('Litres', 'లీటర్లు'))),
          ],
          selected: {byVolume},
          onSelectionChanged: (n) => setState(() {
            byVolume = n.single;
            raw = '';
          }),
        ),
      Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            byVolume ? '$display L' : '₹$display',
            style: TextStyle(
              fontSize: 55,
              fontWeight: FontWeight.w700,
              letterSpacing: -2.3,
              color: c.brightness == Brightness.dark ? lime : c.onSurface,
            ),
          ),
        ),
      ),
      Text(
        "${byVolume ? money(amount) : litres(volume)}${approval ? t(' max', ' వరకు') : ''}  ·  ${money(rate)}/L",
        style: TextStyle(fontSize: 15, color: c.onSurfaceVariant),
        textAlign: TextAlign.center,
      ),
      if (q != null)
        Text(
          "${t('Approved up to', 'గరిష్ఠ అనుమతి')} ${money(cap)}",
          textAlign: TextAlign.center,
        ),
      if (over || short)
        Text(
          short
              ? t('Insufficient stock', 'నిల్వ సరిపోదు')
              : t('Above credit limit', 'పరిమితి మించింది'),
          style: TextStyle(color: c.error),
          textAlign: TextAlign.center,
        ),
      gap,
      Row(
        children: [
          for (final n
              in (byVolume ? [5, 10, 20, 50] : [500, 1000, 2000, 5000]))
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: raw == '$n'
                        ? c.secondaryContainer
                        : c.surface,
                    side: BorderSide(
                      color: raw == '$n' ? c.primary : c.outlineVariant,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: () => setState(() {
                    raw = '$n';
                    replace = true;
                  }),
                  child: FittedBox(
                    child: Text(
                      byVolume ? '$n L' : money(n * 100),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: raw == '$n' ? c.primary : c.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 10),
      for (final row in [
        ['1', '2', '3'],
        ['4', '5', '6'],
        ['7', '8', '9'],
        ['.', '0', 'delete'],
      ])
        Row(
          children: [
            for (final n in row)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 53),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: () => tap(n),
                    child: n == 'delete'
                        ? Icon(
                            Icons.backspace_outlined,
                            semanticLabel: t('Delete', 'తొలగించు'),
                          )
                        : Text(
                            n,
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ),
          ],
        ),
      gap,
      FilledButton.icon(
        onPressed: valid
            ? () => Navigator.pop(context, {
                'amount': amount,
                'volume': volume,
                if (vehicle != null) 'vehicle': vehicle,
              })
            : null,
        icon: Icon(
          approval ? Icons.send_outlined : Icons.receipt_long_outlined,
        ),
        label: Text(
          approval
              ? t('Request approval', 'అనుమతి అడగండి')
              : t('Continue', 'కొనసాగించండి'),
        ),
      ),
    ]);
  }
}

class QrScreen extends StatelessWidget {
  const QrScreen({
    super.key,
    required this.te,
    required this.driver,
    required this.token,
    required this.name,
    required this.station,
  });
  final bool te, driver;
  final String token, name, station;
  String t(String en, String te) => this.te ? te : en;
  @override
  Widget build(BuildContext context) => FuelScreen([
    Text(
      driver
          ? t('My driver QR', 'నా డ్రైవర్ QR')
          : t('My account QR', 'నా ఖాతా QR'),
      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
    ),
    gap,
    Text(t('Show this code to the attendant.', 'ఈ కోడ్ అటెండెంట్‌కు చూపండి.')),
    gap,
    Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff2445e6), Color(0xff4279fb)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          Text(
            station,
            style: const TextStyle(
              color: white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          gap,
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: white,
              borderRadius: BorderRadius.circular(15),
            ),
            child: QrImageView(data: token, size: 214, backgroundColor: white),
          ),
          gap,
          Text(
            name,
            style: const TextStyle(
              color: white,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
    gap,
    Text(
      t(
        'This code identifies you. Every credit purchase requires approval from the account holder.',
        'ఈ కోడ్ మిమ్మల్ని గుర్తిస్తుంది. ప్రతి అరువు కొనుగోలుకు ఖాతాదారు అనుమతి అవసరం.',
      ),
    ),
  ]);
}

class Receipt extends StatelessWidget {
  const Receipt({
    super.key,
    required this.te,
    required this.b,
    required this.station,
    required this.fuel,
    this.driver,
    this.available,
  });
  final Json b;
  final bool te;
  final String station, fuel;
  final String? driver;
  final int? available;
  String t(String en, String te) => this.te ? te : en;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final paid = b['kind'] == 'REPAYMENT';
    final values = [
      (t('Station', 'బంక్'), station),
      if (b['customer'] != null || paid)
        (t('Account', 'ఖాతా'), ' ${b['customer'] ?? b['label']}'),
      if (driver != null) (t('Driver', 'డ్రైవర్'), driver!),
      if (b['vehicle'] != null) (t('Vehicle', 'వాహనం'), '${b['vehicle']}'),
      if (!paid) (fuel, '${litres(b['volume'])} × ${money(b['rate'])}/L'),
      if (b['principal'] != null)
        (t('Principal', 'అసలు'), money(b['principal'])),
      if (b['interest'] != null) (t('Interest', 'వడ్డీ'), money(b['interest'])),
      if (b['approvedAmount'] != null) ...[
        (t('Approved limit', 'గరిష్ఠ అనుమతి'), money(b['approvedAmount'])),
        (
          t('Unused limit released', 'విడుదలైన మొత్తం'),
          money(b['approvedAmount'] - b['amount']),
        ),
      ],
      (t('Payment', 'చెల్లింపు'), paymentName(b['method'], te)),
      (t('Receipt ID', 'రసీదు సంఖ్య'), '${b['id']}'),
    ];
    final title = paid
        ? t('Payment receipt', 'చెల్లింపు రసీదు')
        : t('Fuel receipt', 'ఇంధన రసీదు');
    final reversed = b['reversed'] == true;
    final status = reversed ? t('Reversed', 'రద్దయింది') : title;
    final capture = GlobalKey();
    Future<void> export() async {
      final root = capture.currentContext?.findRenderObject();
      if (root is! RenderRepaintBoundary) return;
      try {
        final anchor = root.localToGlobal(Offset.zero) & root.size;
        final image = await root.toImage(pixelRatio: 2.5);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data == null || !context.mounted) return;
        await SharePlus.instance.share(
          ShareParams(
            title: title,
            files: [
              XFile.fromData(data.buffer.asUint8List(), mimeType: 'image/png'),
            ],
            fileNameOverrides: ['Bunkwise-${b['id']}.png'],
            sharePositionOrigin: anchor,
          ),
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                t(
                  'Export unavailable. Use Copy receipt.',
                  'రసీదు కాపీ చేయండి.',
                ),
              ),
            ),
          );
        }
      }
    }

    return FuelScreen([
      Text(
        title,
        style: const TextStyle(fontSize: 27, fontWeight: FontWeight.w700),
      ),
      gap,
      RepaintBoundary(
        key: capture,
        child: ColoredBox(
          color: c.surface,
          child: Panel(
            Column(
              children: [
                const Brand(),
                gap,
                Icon(
                  reversed ? Icons.undo : Icons.check_circle_outline,
                  color: reversed ? c.error : c.tertiary,
                  size: 46,
                ),
                if (reversed) Text(status, style: TextStyle(color: c.error)),
                gap,
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    money(b['amount']),
                    style: const TextStyle(
                      fontSize: 45,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.8,
                    ),
                  ),
                ),
                Text(localTime(b['at'])),
                gap,
                const Divider(),
                for (final v in values) ValueRow(v.$1, v.$2),
              ],
            ),
          ),
        ),
      ),
      if (available != null) ...[
        const Divider(),
        ValueRow(
          t('Available now', 'ఇప్పుడు అందుబాటులో'),
          money(available),
          positive: true,
        ),
      ],
      gap,
      FilledButton.icon(
        icon: const Icon(Icons.ios_share),
        label: Text(
          t('Save or share receipt', 'రసీదు భద్రపరచండి లేదా పంచుకోండి'),
        ),
        onPressed: export,
      ),
      TextButton.icon(
        icon: const Icon(Icons.copy),
        label: Text(t('Copy receipt', 'రసీదు కాపీ చేయండి')),
        onPressed: () async {
          await Clipboard.setData(
            ClipboardData(
              text: [
                status,
                money(b['amount']),
                localTime(b['at']),
                for (final v in values) '${v.$1}  ${v.$2}',
              ].join('\n'),
            ),
          );
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(t('Receipt copied', 'కాపీ అయింది'))),
            );
          }
        },
      ),
    ]);
  }
}
