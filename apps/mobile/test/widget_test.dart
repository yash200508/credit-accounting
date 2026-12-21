import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bunk_mobile/main.dart';
import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/demo.dart';
import 'package:bunk_mobile/fuel.dart';
import 'package:bunk_mobile/design.dart';
import 'package:bunk_mobile/proof.dart';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Demo QR codes are scoped, replaceable and revocable', () async {
    final demo = DemoStation();
    final driver = demo.session('DRIVER');
    final customer = demo.session('CUSTOMER');
    final staff = demo.session('ATTENDANT');
    final accountCode = await customer('issue_qr', {});
    final account = await staff('lookup', accountCode);
    expect(account['name'], 'Kiran Logistics');
    expect(account['driver'], isNull);
    expect(demo.requests.first['status'], 'PENDING');
    final driverCode = await driver('issue_qr', {});
    expect(demo.requests.first['status'], 'CANCELLED');
    expect((await staff('lookup', driverCode))['driver'], 'Arjun Rao');
    await expectLater(driver('lookup', accountCode), throwsStateError);
    await expectLater(staff('lookup', {}), throwsStateError);
    await expectLater(
      DemoStation().session('OWNER')('lookup', driverCode),
      throwsStateError,
    );
    final replacement = await driver('issue_qr', {});
    await expectLater(staff('lookup', driverCode), throwsStateError);
    await expectLater(
      staff('request', {...driverCode, 'vehicle': 'AP 16 AB 2486'}),
      throwsStateError,
    );
    await staff('request', {
      ...accountCode,
      'productId': 'D2',
      'vehicle': 'AP 16 AB 2486',
      'amount': 100000,
    });
    expect(rows(await driver('state', {}), 'requests'), hasLength(1));
    await driver('revoke_qr', {});
    expect(demo.requests.first['status'], 'PENDING');
    await expectLater(staff('lookup', replacement), throwsStateError);
    await customer('revoke_qr', {});
    expect(demo.requests.first['status'], 'CANCELLED');
    await expectLater(staff('lookup', accountCode), throwsStateError);
  });

  testWidgets('Demo attendant can choose a sample without opening the camera', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'te': false});
    await tester.pumpWidget(
      Bunkwise(db: null, prefs: await SharedPreferences.getInstance()),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Attendant',
      'Scan QR for credit sale',
      'Use sample driver',
    ]) {
      final choice = find.text(label);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      if (label == 'Use sample driver') {
        expect(find.text('Scan demo QR'), findsOneWidget);
      }
      await tester.tap(choice);
      await tester.pumpAndSettle();
    }
    expect(find.text('Vehicle registration'), findsOneWidget);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'AP 16 AB 2486',
    );
    await tester.enterText(find.byType(TextFormField), 'invalid');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text(vehicleHint(false)), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '  ap-16 ab 2486  ');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AP-16 AB 2486'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'AP-@@-1234');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text(vehicleHint(false)), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'Proof is a bounded JPEG and cannot overwrite an existing entry',
    () async {
      final sample = DemoStation();
      final api = BunkApi(
        sample.session('MANAGER'),
        demo: true,
        proofs: sample.proof,
      );
      await api.read();
      final image = encodeProof((32, 32, Uint8List(4096)));
      expect(image.length, lessThan(400000));
      expect(image.take(2), [255, 216]);
      await api.proof('demo', 'entry', image);
      expect(await api.proof('demo', 'entry'), image);
      await expectLater(api.proof('demo', 'entry', image), throwsStateError);
      await expectLater(api.proof('other', 'entry', image), throwsStateError);
      await expectLater(api.proof('demo', '../entry', image), throwsStateError);
      await expectLater(
        api.proof('demo', 'entry', Uint8List(400000)),
        throwsFormatException,
      );
    },
  );
  test('Exact decimal input, paise and volume conversions', () {
    expect(scaled('5000.05'), 500005);
    expect(scaled('1.001'), isNull);
    expect(scaled('.5'), isNull);
    expect(scaled('12.5', digits: 3), 12500);
    expect(scaled('11', digits: 0), 11);
    expect(scaled('2.4', digits: 0), isNull);
    expect(money(18642000), '₹1,86,420');
    expect(money(100005), '₹1,000.05');
    expect(volumeOf(500000, 9600), 52083);
    expect(costOf(50000, 9600), 480000);
  });
  test(
    'Retry retains the original key and fresh writes use new keys',
    () async {
      final keys = <String>[];
      final api = BunkApi((op, v) async {
        if (op == 'state') return {'stationId': 'demo', 'role': 'OWNER'};
        keys.add(v['key']);
        if (keys.length == 1) throw StateError('timeout');
        return {};
      });
      await api.read();
      await expectLater(api.run('sale', {'amount': 100}), throwsStateError);
      await api.run('sale', {'amount': 100});
      await api.run('sale', {'amount': 100});
      expect(keys[0], keys[1]);
      expect(keys[1], isNot(keys[2]));
    },
  );
  test(
    'Customer approves, attendant bills, driver cannot see account',
    () async {
      final demo = DemoStation();
      final customer = BunkApi(demo.session('CUSTOMER')),
          staff = BunkApi(demo.session('ATTENDANT'));
      await customer.read();
      await staff.read();
      await customer.run('decide', {'id': 'pending', 'approve': true});
      expect(
        rows(await customer.read(), 'customers').first['available'],
        2820000,
      );
      await staff.run('start_fill', {'id': 'pending'});
      await staff.run('sale', {
        'method': 'CREDIT',
        'requestId': 'pending',
        'productId': 'D2',
        'vehicle': 'AP 16 AB 2486',
        'volume': 50000,
        'amount': 480000,
      });
      expect(
        rows(await customer.read(), 'customers').first['available'],
        2840000,
      );
      expect(
        rows(await BunkApi(demo.session('DRIVER')).read(), 'customers'),
        isEmpty,
      );
    },
  );
  for (final role in demoNames.keys) {
    for (final te in [false, true]) {
      testWidgets(
        '$role loads ${te ? "Telugu dark" : "English light"} on compact screens',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(340, 760);
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({
            'te': te,
            'theme': te ? 'dark' : 'light',
          });
          final prefs = await SharedPreferences.getInstance();
          await tester.pumpWidget(Bunkwise(db: null, prefs: prefs));
          await tester.pumpAndSettle();
          final button = find.text(
            te ? demoNames[role]!.$2 : demoNames[role]!.$1,
          );
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(find.text('Lakshmi Fuels'), findsWidgets);
          expect(
            Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
            te ? Brightness.dark : Brightness.light,
          );
          if (role == 'OWNER') expect(find.text('₹1,86,420'), findsOneWidget);
          if (role == 'DRIVER') expect(find.text('₹33,200'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
  testWidgets('Credit keypad shows amount and calculated litres', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: bunkTheme(true),
        home: Keypad(
          product: DemoStation().products.last,
          te: false,
          lookup: const {
            'name': 'Kiran Logistics',
            'available': 500000,
            'driver': 'Arjun Rao',
          },
          vehicle: 'AP 16 AB 2486',
        ),
      ),
    );
    await tester.tap(find.text('₹5,000'));
    await tester.pumpAndSettle();
    expect(find.textContaining('52.083'), findsOneWidget);
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    expect(find.text('₹1'), findsOneWidget);
  });
}
