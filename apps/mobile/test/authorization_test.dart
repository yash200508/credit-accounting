import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/dashboard.dart';
import 'package:bunk_mobile/demo.dart';
import 'package:bunk_mobile/design.dart';
import 'package:bunk_mobile/forms.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> station(
  WidgetTester tester,
  String role, {
  bool approved = false,
}) async {
  final clock = tester.binding.clock;
  final demo = DemoStation(now: clock.now);
  demo.requests.first['expires'] = clock
      .now()
      .add(const Duration(seconds: 5))
      .toUtc()
      .toIso8601String();
  if (approved) demo.requests.first['status'] = 'APPROVED';
  await tester.pumpWidget(
    MaterialApp(
      theme: bunkTheme(false),
      home: Dashboard(
        api: BunkApi(demo.session(role), demo: true),
        te: false,
        language: const SizedBox.shrink(),
        signOut: () async {},
        now: clock.now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'Vehicle syntax accepts grouped state and Bharat registrations only',
    () {
      for (final input in [
        'AP 16 AB 2486',
        'ts-9-z-1234',
        'AP12345',
        'AP123456',
        'DL 1 CAB 0001',
        '22 BH 1234 A',
        '24bh0042xy',
        'KA--01  ab 1234',
      ]) {
        expect(vehicleNumber('  $input  '), input.toUpperCase(), reason: input);
      }
      for (final input in [
        null,
        42,
        '',
        ' ',
        'test',
        'AP 16 AB 248',
        '12345678',
        'AP-16-AB-2486-',
        '-AP16AB2486',
        'AP 16 AB 2486\n',
        '\tAP16AB2486',
        'AP16A/2486',
        'AP16AB2486!',
        '22BH1234',
        '22BH1234ABC',
        'AP16ABCD2486',
        'AP 16 AB २४८६',
        'AP16ß2486',
        'AP${' ' * 26}162486',
      ]) {
        expect(vehicleNumber(input), isNull, reason: '$input');
      }
      expect(vehicleNumber('', optional: true), '');
      expect(vehicleNumber('   ', optional: true), '');
      expect(vehicleNumber('\t', optional: true), isNull);
    },
  );

  test('Reject invalid registrations before any network mutation', () async {
    final sent = <Json>[];
    final api = BunkApi((op, payload) async {
      if (op == 'state') return {'stationId': 'demo', 'role': 'ATTENDANT'};
      sent.add(payload);
      return {};
    });
    await api.read();
    await expectLater(
      api.run('request', {'vehicle': 'XYZ'}),
      throwsFormatException,
    );
    await expectLater(
      api.run('sale', {'method': 'CREDIT'}),
      throwsFormatException,
    );
    await expectLater(
      api.run('sale', {'method': 'CASH', 'vehicle': 'X'}),
      throwsFormatException,
    );
    expect(sent, isEmpty);
    await api.run('sale', {'method': 'UPI', 'vehicle': '   '});
    expect(sent.single.containsKey('vehicle'), isFalse);
    await api.run('request', {'vehicle': '  ap 16-AB 2486 '});
    expect(sent.last['vehicle'], 'AP 16-AB 2486');
  });

  testWidgets('Optional walk-in field rejects malformed input in Telugu', (
    t,
  ) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    final pending = collect(t.element(find.byType(Scaffold)), 'వాహనం', [
      const Field('vehicle', 'వాహన సంఖ్య', required: false),
    ], true);
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), '1234');
    await tapText(t, 'కొనసాగించండి');
    expect(find.text(vehicleHint(true)), findsOneWidget);
    await t.enterText(find.byType(TextFormField), '');
    await tapText(t, 'కొనసాగించండి');
    expect((await pending)?['vehicle'], '');
  });

  test(
    'Demo rejects stale actions and releases unused reservations at expiry',
    () async {
      var now = DateTime.utc(2026, 12, 28);
      final demo = DemoStation(now: () => now);
      final customer = demo.session('CUSTOMER');
      final staff = demo.session('ATTENDANT');
      const approval = {'id': 'pending', 'approve': true};
      await customer('decide', approval);
      expect(
        rows(await customer('state', {}), 'customers').single['available'],
        2820000,
      );
      now = now.add(const Duration(minutes: 5));
      await expectLater(staff('start_fill', approval), throwsStateError);
      await expectLater(customer('decide', approval), throwsStateError);
      await expectLater(
        demo.session('MANAGER')('cancel_fill', approval),
        throwsStateError,
      );
      expect(
        rows(await customer('state', {}), 'customers').single['available'],
        3320000,
      );
      expect(demo.requests.single['status'], 'EXPIRED');
    },
  );

  test(
    'A dispensing fill survives expiry and keeps the approved vehicle',
    () async {
      var now = DateTime.utc(2026, 12, 28);
      final demo = DemoStation(now: () => now);
      final staff = demo.session('ATTENDANT');
      await expectLater(
        staff('request', {'vehicle': 'X'}),
        throwsFormatException,
      );
      await expectLater(
        staff('sale', {'method': 'CASH', 'vehicle': 'X'}),
        throwsFormatException,
      );
      await demo.session('CUSTOMER')('decide', {
        'id': 'pending',
        'approve': true,
      });
      await staff('start_fill', {'id': 'pending'});
      now = now.add(const Duration(minutes: 6));
      final sale = {
        'requestId': 'pending',
        'method': 'CREDIT',
        'amount': 480000,
        'volume': 50000,
        'productId': 'D2',
      };
      await expectLater(
        staff('sale', {...sale, 'vehicle': 'AP16AB2486'}),
        throwsStateError,
      );
      expect(demo.requests.single['status'], 'DISPENSING');
      await staff('sale', {...sale, 'vehicle': ' ap 16 ab 2486 '});
      expect(demo.bills.first['vehicle'], 'AP 16 AB 2486');
      expect(demo.requests.single['status'], 'COMPLETED');
    },
  );

  testWidgets(
    'Customer approval and its open confirmation disappear on expiry',
    (t) async {
      await station(t, 'CUSTOMER');
      await tapText(t, 'Approve ₹5,000');
      expect(find.text('Confirm'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing);
      expect(find.text('Approve ₹5,000'), findsNothing);
      expect(find.text('Decline request'), findsNothing);
      await tapText(t, 'Fills');
      expect(find.textContaining('EXPIRED'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Staff home drops a pending fill without reloading', (t) async {
    await station(t, 'ATTENDANT');
    expect(find.text('Active fills · 1'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.text('Active fills · 1'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A manager cancellation form closes when the request expires', (
    t,
  ) async {
    await station(t, 'MANAGER');
    await tapText(t, 'Fills');
    await tapText(t, 'Cancel fill');
    expect(find.byType(TextFormField), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Cancel fill'), findsNothing);
    expect(find.textContaining('EXPIRED'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Approved fills cannot be started through an old confirmation', (
    t,
  ) async {
    await station(t, 'ATTENDANT', approved: true);
    await tapText(t, 'Fills');
    await tapText(t, 'Start fill');
    expect(find.text('Confirm'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.text('Start fill'), findsNothing);
    expect(find.text('Confirm'), findsNothing);
    expect(find.textContaining('EXPIRED'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
