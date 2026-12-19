import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'bunk.dart';

const cobalt = Color(0xff254ff2);
const lime = Color(0xffd2ff3d);
const ink = Color(0xff111d36);
const muted = Color(0xff5e6e87);
const white = Colors.white;
const gap = SizedBox(height: 16);

ThemeData bunkTheme(bool dark) {
  final fg = dark ? const Color(0xfff6f8ff) : ink;
  final paper = dark ? const Color(0xff141c2a) : white;
  final wash = dark ? const Color(0xff0b101a) : const Color(0xfff3f6fc);
  final accent = dark ? lime : cobalt;
  final border = dark ? const Color(0xff2a3547) : const Color(0xffdee5f0);
  final color =
      ColorScheme.fromSeed(
        seedColor: cobalt,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: accent,
        onPrimary: dark ? const Color(0xff152008) : white,
        surface: paper,
        onSurface: fg,
        onSurfaceVariant: dark ? const Color(0xffa5b2c9) : muted,
        secondary: dark ? const Color(0xff80aaff) : const Color(0xff214fdf),
        secondaryContainer: dark
            ? const Color(0xff1c305d)
            : const Color(0xffe8efff),
        tertiary: dark ? const Color(0xff54e0bb) : const Color(0xff008161),
        error: dark ? const Color(0xffff9798) : const Color(0xffbc2c42),
        outlineVariant: border,
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  final outline = OutlineInputBorder(
    borderRadius: shape.borderRadius.resolve(TextDirection.ltr),
    borderSide: BorderSide(color: border),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: color,
    fontFamily: 'DM Sans',
    fontFamilyFallback: const ['Noto Telugu', 'Bunkwise Symbols'],
    scaffoldBackgroundColor: wash,
    dividerColor: border,
    appBarTheme: AppBarTheme(backgroundColor: wash, scrolledUnderElevation: 0),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: paper,
      elevation: 0,
      height: 72,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? accent
              : color.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: s.contains(WidgetState.selected)
              ? accent
              : color.onSurfaceVariant,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: paper,
      enabledBorder: outline,
      border: outline,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 54),
        textStyle: const TextStyle(
          fontFamily: 'DM Sans',
          fontFamilyFallback: ['Noto Telugu', 'Bunkwise Symbols'],
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: paper,
        foregroundColor: fg,
        side: BorderSide(color: border),
        shape: shape,
        minimumSize: const Size(0, 52),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: color.secondary),
    ),
  );
}

class Brand extends StatelessWidget {
  const Brand({super.key});
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(27, 32),
          painter: _Mark(Theme.of(context).colorScheme.secondary),
        ),
        const SizedBox(width: 6),
        const Text(
          'Bunkwise',
          style: TextStyle(
            fontSize: 24,
            letterSpacing: -1.2,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

class _Mark extends CustomPainter {
  const _Mark(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size size) {
    c.scale(.8);
    c.drawPath(
      Path()
        ..moveTo(1, 19)
        ..lineTo(16, 3)
        ..quadraticBezierTo(19, 0, 22, 3)
        ..lineTo(31, 12)
        ..lineTo(22, 21)
        ..lineTo(17, 16)
        ..lineTo(10, 24)
        ..close(),
      Paint()..color = color,
    );
    c.drawPath(
      Path()
        ..moveTo(1, 28)
        ..lineTo(10, 20)
        ..lineTo(17, 27)
        ..lineTo(29, 15)
        ..quadraticBezierTo(38, 25, 27, 35)
        ..quadraticBezierTo(16, 44, 6, 35)
        ..close(),
      Paint()..color = const Color(0xff6699ff),
    );
  }

  @override
  bool shouldRepaint(_Mark old) => old.color != color;
}

class Panel extends StatelessWidget {
  const Panel(this.child, {super.key, this.padding = 18, this.margin = 0});
  final Widget child;
  final double padding, margin;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      margin: EdgeInsets.only(bottom: margin),
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08172957),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

class MoneyHero extends StatelessWidget {
  const MoneyHero(this.title, this.amount, this.foot, {super.key, this.nozzle});
  final String title, amount, foot;
  final String? nozzle;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(21),
    child: ColoredBox(
      color: cobalt,
      child: CustomPaint(
        painter: _Wave(Theme.of(context).brightness == Brightness.dark),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 21),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: white,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        amount,
                        style: const TextStyle(
                          color: white,
                          fontSize: 42,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -1.6,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      foot,
                      style: const TextStyle(
                        color: white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              if (nozzle != null) Pump(nozzle!),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Wave extends CustomPainter {
  const _Wave(this.dark);
  final bool dark;
  @override
  void paint(Canvas c, Size s) {
    final rect = Offset.zero & s;
    c.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xff1d36b5), Color(0xff2d54ef), Color(0xff487dfa)]
              : const [Color(0xff213fec), Color(0xff335afb), Color(0xff5a8afd)],
        ).createShader(rect),
    );
    c.scale(s.width / 400, s.height / 188);
    c.translate(-62, 0);
    final paint = Paint()
      ..strokeWidth = .9
      ..style = PaintingStyle.stroke;
    for (int i = 0; i < 44; i++) {
      final z = 3.1 * i;
      paint.color = const Color(0xffccefff).withValues(alpha: .19 + i * .008);
      c.drawPath(
        Path()
          ..moveTo(160, 220 + z * .14)
          ..cubicTo(346, 169 + z, 287, 109 - z * .6, 429, 99 - z * .35)
          ..cubicTo(571, 89 - z * .1, 571, 70 - z * 1.3, 615, -30),
        paint,
      );
    }
    paint.color = const Color(0x40cdf1ff);
    for (double i = 0; i < 32; i++) {
      c.drawPath(
        Path()
          ..moveTo(155, 190 + i * 3)
          ..cubicTo(360, 180 - i * 3.5, 342, 54 + i * 3, 463, 96 + i * 1.6),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Wave old) => old.dark != dark;
}

class Pump extends StatelessWidget {
  const Pump(this.nozzle, {super.key});
  final String nozzle;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 78,
    height: 96,
    child: Stack(
      children: [
        const Positioned(
          left: 0,
          top: 2,
          child: Icon(
            Icons.local_gas_station_rounded,
            size: 88,
            color: Color(0xff48556b),
          ),
        ),
        Positioned(
          left: 12,
          top: 14,
          child: Container(
            width: 42,
            height: 25,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: const Color(0xff070f1a),
              border: Border.all(color: const Color(0xff85f2ff)),
              borderRadius: BorderRadius.circular(3),
            ),
            child: FittedBox(
              child: Text(
                nozzle,
                style: const TextStyle(
                  color: Color(0xff85f2ff),
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
        const Positioned(
          left: 24,
          top: 53,
          child: Icon(
            Icons.water_drop_outlined,
            color: Color(0xff85f2ff),
            size: 18,
          ),
        ),
      ],
    ),
  );
}

class StockGauge extends StatelessWidget {
  const StockGauge(this.name, this.stock, this.capacity, {super.key});
  final String name;
  final int stock;
  final int? capacity;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final filled = capacity == null || capacity == 0 ? null : stock / capacity!;
    final alert = filled != null && filled < .3;
    final accent = alert ? const Color(0xffff9040) : c.primary;
    return Column(
      children: [
        SizedBox.square(
          dimension: 136,
          child: CustomPaint(
            painter: _Gauge(filled, accent, c.outlineVariant),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      filled == null ? '—' : '${(filled * 100).round()}%',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.1,
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      name.toUpperCase(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: alert
                            ? (c.brightness == Brightness.dark
                                  ? accent
                                  : const Color(0xffa94506))
                            : c.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            litres(stock),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
        ),
      ],
    );
  }
}

class _Gauge extends CustomPainter {
  const _Gauge(this.filled, this.color, this.track);
  final double? filled;
  final Color color, track;
  @override
  void paint(Canvas c, Size s) {
    final r = s.shortestSide / 2;
    c.translate(s.width / 2, s.height / 2);
    final pen = Paint()..strokeWidth = r * .056;
    for (int i = 0; i < 45; i++) {
      final a = (140 + 260 * i / 44) * math.pi / 180;
      pen.color = (i + .5) / 45 < (filled ?? 0) ? color : track;
      final p = Offset(math.cos(a), math.sin(a)) * r;
      c.drawLine(p * (i % 4 == 0 ? .79 : .85), p * .98, pen);
    }
    c.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * .71),
      140 * math.pi / 180,
      260 * math.pi / 180,
      false,
      pen
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_Gauge old) =>
      old.filled != filled || old.color != color || old.track != track;
}

class ValueRow extends StatelessWidget {
  const ValueRow(this.label, this.value, {super.key, this.positive = false});
  final String label, value;
  final bool positive;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: c.onSurfaceVariant, fontSize: 15),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: positive ? c.tertiary : c.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
