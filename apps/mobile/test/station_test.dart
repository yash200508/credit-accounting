import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bunk_mobile/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

const capture = bool.fromEnvironment('BUNKWISE_CAPTURE');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final f in [
      'DM Sans',
      'Noto Telugu',
      'MaterialIcons',
      'Bunkwise Symbols',
    ]) {
      final loader = FontLoader(f);
      if (f == 'MaterialIcons') {
        loader.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      } else if (f == 'Bunkwise Symbols') {
        for (final w in [400, 700]) {
          loader.addFont(rootBundle.load('assets/bunkwise-symbols-$w.otf'));
        }
      } else {
        for (final w
            in f == 'DM Sans' ? [400, 500, 600, 700, 800] : [400, 700]) {
          loader.addFont(
            rootBundle.load(
              'assets/${f == 'DM Sans' ? 'dm-sans' : 'noto-sans-telugu'}-$w.ttf',
            ),
          );
        }
      }
      await loader.load();
    }
  });
  testWidgets('Role switch follows the approval through billing and receipt', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(392, 832);
    addTearDown(t.view.reset);
    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({'te': false, 'theme': 'light'});
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: Bunkwise(db: null, prefs: await SharedPreferences.getInstance()),
      ),
    );
    await t.pumpAndSettle();
    Future<void> click(String text, {bool tooltip = false}) async {
      final field = tooltip ? find.byTooltip(text) : find.text(text);
      expect(field, findsOneWidget);
      await t.ensureVisible(field);
      await t.pumpAndSettle();
      await t.tap(field);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    Future<void> shot(String name) async {
      if (!capture) return;
      await t.runAsync(() async {
        final rect =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await rect.toImage();
        final pixels = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('build/review').create(recursive: true);
        await File(
          'build/review/$name.png',
        ).writeAsBytes(pixels!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> changeRole(String role) async {
      await click('Menu', tooltip: true);
      await click('Switch role');
      await click(role);
    }

    await click('Owner');
    await shot('owner');
    await click('Theme', tooltip: true);
    await click('Dark');
    await shot('night');
    await click('తెలుగు', tooltip: true);
    await shot('telugu');
    expect(find.text('పెట్రోల్'), findsOneWidget);
    expect(find.text('డీజిల్'), findsOneWidget);
    await click('English', tooltip: true);
    await changeRole('Customer');
    await shot('approval');
    await click('Approve ₹5,000');
    await click('Confirm');
    await changeRole('Attendant');
    await click('Fills');
    await click('Start fill');
    await click('Confirm');
    await click('Complete bill');
    await click('Litres');
    await click('50 L');
    await shot('keypad');
    await click('Continue');
    await click('Confirm');
    await shot('receipt');
    expect(find.text('₹4,800'), findsOneWidget);
    expect(find.text('₹200'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await changeRole('Manager');
    await click('Shifts');
    await shot('manager');
    expect(find.text('Verify'), findsNothing);
    await click('Station team');
    expect(find.text('Ravi Sharma'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await changeRole('Driver');
    await click('Show my QR');
    await click('Confirm');
    await shot('qr');
    expect(find.text('My driver QR'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
