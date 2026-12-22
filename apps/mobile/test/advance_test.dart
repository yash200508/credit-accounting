import 'dart:convert';

import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/dashboard.dart';
import 'package:bunk_mobile/demo.dart';
import 'package:bunk_mobile/design.dart';
import 'package:bunk_mobile/fuel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const plate = 'AP 16 AB 3333';
const firstFill = <String, dynamic>{
  'driverId': 'arjun',
  'vehicle': plate,
  'amount': 50000,
  'productId': 'D2',
  'minutes': 60,
};

Future<void> station(
  WidgetTester t,
  DemoStation demo,
  String role, {
  bool te = false,
}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: bunkTheme(te),
      home: Dashboard(
        key: ValueKey(role),
        api: BunkApi(demo.session(role), demo: true),
        te: te,
        language: const SizedBox.shrink(),
        signOut: () async {},
        now: t.binding.clock.now,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, String label) async {
  final f = find.text(label);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'Advance validation and keyless lookup never send malformed plates',
    () async {
      final calls = <Json>[];
      final api = BunkApi((op, v) async {
        if (op == 'state') return {'role': 'ATTENDANT', 'stationId': 's'};
        calls.add(v);
        return {};
      });
      await api.read();
      for (final action in ['preapprove', 'redeem']) {
        await expectLater(
          api.run(action, {'vehicle': 'X'}),
          throwsFormatException,
        );
      }
      expect(calls, isEmpty);
      await api.run('find_advance', {
        'phone': '+12025550123',
        'code': '0123ABCD4567EF89',
      });
      expect(calls.single.containsKey('key'), isFalse);
      expect(advanceCode('0123 abcd-4567 ef89'), '0123ABCD4567EF89');
      expect(advanceCode('ZZZZZZZZZZZZZZZZ'), isNull);
      await api.run('redeem', {'vehicle': ' ap 16 ab 3333 '});
      expect(calls.last['vehicle'], plate);
      expect(calls.last['key'], isNotNull);
    },
  );

  test(
    'Only customer can reserve. Staff can redeem once against matching QR and bill below maximum',
    () async {
      final demo = DemoStation();
      final account = demo.session('CUSTOMER'),
          staff = demo.session('ATTENDANT'),
          driver = demo.session('DRIVER');
      for (final role in ['OWNER', 'MANAGER', 'DRIVER', 'ATTENDANT']) {
        final other = demo.session(role);
        await expectLater(other('preapprove', firstFill), throwsStateError);
        await expectLater(
          other('decide', {'id': 'pending', 'approve': true}),
          throwsStateError,
        );
      }
      final advance = await account('preapprove', firstFill);
      final id = advance['id'];
      expect(advance['code'], matches(RegExp('^[A-F0-9]{16}\$')));
      for (final role in demoNames.keys) {
        final state = await demo.session(role)('state', {});
        expect(jsonEncode(state), isNot(contains(advance['code'])));
      }
      expect(demo.accounts.first['available'], 3270000);
      final qr = await driver('issue_qr', {});
      final self = await account('issue_qr', {});
      expect(rows(await staff('lookup', self), 'advances'), isEmpty);
      expect(rows(await staff('lookup', qr), 'advances').single['id'], id);
      final proof = {'id': id, 'vehicle': plate};
      await expectLater(staff('redeem', {...proof, ...self}), throwsStateError);
      await expectLater(staff('start_fill', proof), throwsStateError);
      await expectLater(
        staff('redeem', {...proof, ...qr, 'vehicle': 'AP16AB3333'}),
        throwsStateError,
      );
      await staff('redeem', {...proof, ...qr});
      await expectLater(staff('redeem', {...proof, ...qr}), throwsStateError);
      await expectLater(account('cancel_advance', proof), throwsStateError);
      final sale = {
        'requestId': id,
        'vehicle': plate,
        'method': 'CREDIT',
        'productId': 'D2',
        'amount': 48000,
        'volume': 5000,
      };
      await expectLater(
        staff('sale', {...sale, 'amount': 96000, 'volume': 10000}),
        throwsStateError,
      );
      await expectLater(
        staff('sale', {...sale, 'productId': 'D1'}),
        throwsStateError,
      );
      await staff('sale', sale);
      await expectLater(staff('sale', sale), throwsStateError);
      final customer = rows(await account('state', {}), 'customers').single;
      expect(customer['principal'], 1728000);
      expect(customer['available'], 3272000);
      expect(demo.products.last['stock'], 2095000);
      expect(rows(await staff('lookup', qr), 'advances'), isEmpty);
    },
  );

  test(
    'No phone requires the exact phone and one-time code. New driver and self can both use it',
    () async {
      final demo = DemoStation();
      final c = demo.session('CUSTOMER'), a = demo.session('ATTENDANT');
      final d = await c('driver', {
        'name': 'Second Driver',
        'phone': '+12025550122',
        'customerId': 'k',
        'transactionLimit': null,
        'dailyLimit': null,
      });
      for (final driverId in [null, d['id']]) {
        final h = await c('preapprove', {...firstFill, 'driverId': driverId});
        final proof = {
          'phone': demo.accounts.first['phone'],
          'code': h['code'],
        };
        for (final invalid in [
          {'phone': proof['phone']},
          {...proof, 'phone': '+12025550101'},
          {...proof, 'code': 'FFFF'},
        ]) {
          await expectLater(a('find_advance', invalid), throwsStateError);
        }
        await expectLater(c('find_advance', proof), throwsStateError);
        expect(
          rows(await a('find_advance', proof), 'advances').single['driverId'],
          driverId,
        );
        await a('redeem', {...proof, 'id': h['id'], 'vehicle': plate});
        await expectLater(a('find_advance', proof), throwsStateError);
      }
    },
  );

  test(
    'Expired, cancelled or revoked approvals cannot be redeemed and release credit',
    () async {
      var now = DateTime.utc(2026, 12, 28);
      final demo = DemoStation(now: () => now);
      final c = demo.session('CUSTOMER'), a = demo.session('ATTENDANT');
      for (final cause in ['expiry', 'cancel', 'disable']) {
        final advance = await c('preapprove', firstFill);
        final proof = {
          'id': advance['id'],
          'phone': demo.accounts.first['phone'],
          'code': advance['code'],
          'vehicle': plate,
        };
        if (cause == 'expiry') now = now.add(const Duration(minutes: 60));
        if (cause == 'cancel') await c('cancel_advance', {'id': advance['id']});
        if (cause == 'disable') {
          await c('toggle_driver', {'id': 'arjun', 'active': false});
        }
        await expectLater(a('redeem', proof), throwsStateError);
        expect(
          rows(await c('state', {}), 'customers').single['available'],
          3320000,
        );
      }
    },
  );

  test(
    'Customer, manager and owner edit driver limits. Daily reservations and new limits checked on use',
    () async {
      final demo = DemoStation();
      final c = demo.session('CUSTOMER'), a = demo.session('ATTENDANT');
      const limits = {
        'id': 'arjun',
        'transactionLimit': 50000,
        'dailyLimit': 530000,
      };
      for (final role in ['CUSTOMER', 'MANAGER', 'OWNER']) {
        final actor = demo.session(role);
        await actor('driver_limits', limits);
        expect(
          rows(await actor('state', {}), 'drivers').first['dailyLimit'],
          530000,
        );
      }
      for (final role in ['ATTENDANT', 'DRIVER']) {
        await expectLater(
          demo.session(role)('driver_limits', limits),
          throwsStateError,
        );
      }
      await expectLater(c('driver_limits', {'id': 'arjun'}), throwsStateError);
      final other = await demo.session('OWNER')('driver', {
        'name': 'Others',
        'phone': '+12025550120',
        'customerId': 'v',
      });
      await expectLater(
        c('driver_limits', {...limits, 'id': other['id']}),
        throwsStateError,
      );
      await expectLater(
        c('preapprove', {...firstFill, 'amount': 50001}),
        throwsStateError,
      );
      final approved = await c('preapprove', firstFill);
      await expectLater(
        c('preapprove', {...firstFill, 'amount': 1}),
        throwsStateError,
      );
      await c('driver_limits', {
        ...limits,
        'dailyLimit': null,
        'transactionLimit': 0,
      });
      final redeem = {
        ...approved,
        'phone': demo.accounts.first['phone'],
        'vehicle': plate,
      };
      await expectLater(a('redeem', redeem), throwsStateError);
      await c('driver_limits', {
        ...limits,
        'dailyLimit': null,
        'transactionLimit': null,
      });
      await a('redeem', redeem);
    },
  );

  test(
    'Principal corrections are separate from collections, stale adjustments and terms fail',
    () async {
      final demo = DemoStation();
      final o = demo.session('OWNER');
      final terms = {
        'customerId': 'k',
        'targetAvailable': 100000,
        'limit': 1780000,
        'dueDays': 34,
        'graceDays': 7,
        'rateBps': 825,
      };
      final edit = {
        'customerId': 'k',
        'expectedPrincipal': 1680000,
        'principal': 1500000,
        'reason': 'Opening correction',
      };
      for (final role in ['CUSTOMER', 'MANAGER', 'ATTENDANT', 'DRIVER']) {
        await expectLater(
          demo.session(role)('adjust_principal', edit),
          throwsStateError,
        );
        await expectLater(demo.session(role)('terms', terms), throwsStateError);
      }
      final before = demo.daily['collections'];
      await demo.session('CUSTOMER')('preapprove', firstFill);
      await expectLater(o('terms', terms), throwsStateError);
      await expectLater(
        o('adjust_principal', {...edit, 'principal': 5000000}),
        throwsStateError,
      );
      await expectLater(
        o('adjust_principal', {...edit, 'reason': 'no'}),
        throwsStateError,
      );
      await o('adjust_principal', edit);
      await expectLater(o('adjust_principal', edit), throwsStateError);
      await o('terms', {
        ...terms,
        'limit': limitForAvailable(demo.accounts.first, 100000),
      });
      for (final role in [
        'OWNER',
        'MANAGER',
        'CUSTOMER',
        'DRIVER',
        'ATTENDANT',
      ]) {
        final state = await demo.session(role)('state', {});
        if (role == 'DRIVER' || role == 'ATTENDANT') {
          expect(rows(state, 'adjustments'), isEmpty);
        } else {
          expect(rows(state, 'adjustments').single['delta'], -180000);
          expect(rows(state, 'customers').first['available'], 100000);
        }
      }
      expect(demo.daily['collections'], before);
      expect(demo.entries, isEmpty);
    },
  );

  testWidgets(
    'Customer can issue and cancel a future fill. Code is shown once',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      demo.drivers.clear();
      demo.products.removeRange(0, 3);
      demo.requests.clear();
      await station(t, demo, 'CUSTOMER');
      await tap(t, 'Approve a future fill');
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(0), plate);
      await t.enterText(fields.at(1), '500');
      await tap(t, 'Continue');
      await tap(t, 'Confirm');
      expect(find.text('One-time code'), findsOneWidget);
      await tap(t, 'Done');
      expect(find.text('One-time code'), findsNothing);
      await tap(t, 'Cancel approval');
      await tap(t, 'Confirm');
      expect(demo.requests.single['status'], 'CANCELLED');
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'An unused advance can carry over day close but dispensing blocks it',
    () async {
      for (final dispensing in [true, false]) {
        final demo = DemoStation();
        demo.shifts.clear();
        demo.requests.clear();
        final grant = await demo.session('CUSTOMER')('preapprove', firstFill);
        final owner = demo.session('OWNER');
        if (dispensing) {
          await owner('redeem', {
            ...grant,
            'vehicle': plate,
            'phone': demo.accounts.first['phone'],
          });
          await expectLater(
            owner('entry', {'kind': 'DAY_CLOSE'}),
            throwsStateError,
          );
        } else {
          await owner('entry', {'kind': 'DAY_CLOSE'});
          expect(demo.requests.single['status'], 'APPROVED');
        }
      }
    },
  );

  testWidgets(
    'Owner can set available credit and correct principal with a reason',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      demo.accounts.removeLast();
      await station(t, demo, 'OWNER');
      await tap(t, 'Accounts');
      await tap(t, 'Set available credit');
      final inputs = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await t.enterText(inputs, '1500');
      await tap(t, 'Continue');
      await tap(t, 'Confirm');
      expect(demo.accounts.first['limit'], 1830000);
      await tap(t, 'Adjust outstanding principal');
      await t.enterText(inputs.first, '15000');
      await t.enterText(inputs.last, 'Opening correction');
      await tap(t, 'Continue');
      await tap(t, 'Confirm');
      expect(demo.adjustments.single['delta'], -180000);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Customer can edit limits and view future fills in Telugu', (
    t,
  ) async {
    final demo = DemoStation(now: t.binding.clock.now);
    demo.requests.clear();
    await station(t, demo, 'CUSTOMER', te: true);
    await tap(t, 'ఖాతాలు');
    expect(find.text('అసలు బాకీ సవరించు'), findsNothing);
    await tap(t, 'డ్రైవర్ పరిమితులు మార్చు');
    await t.enterText(find.byType(TextFormField).first, '2500');
    await t.enterText(find.byType(TextFormField).last, '');
    await tap(t, 'కొనసాగించండి');
    await tap(t, 'నిర్ధారించండి');
    expect(demo.drivers.first['transactionLimit'], 250000);
    expect(demo.drivers.first['dailyLimit'], isNull);
    await tap(t, 'ఇంధనం');
    expect(find.text('ముందుగా ఇంధనానికి అనుమతి'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final useQr in [true, false]) {
    testWidgets(
      'Attendant can use an existing approval via ${useQr ? 'QR' : 'saved code'} and validate the vehicle',
      (t) async {
        final demo = DemoStation(now: t.binding.clock.now);
        final grant = await demo.session('CUSTOMER')('preapprove', firstFill);
        await station(t, demo, 'ATTENDANT');
        expect(find.text('Approve a future fill'), findsNothing);
        if (useQr) {
          await tap(t, 'Scan QR for credit sale');
          await tap(t, 'Use sample driver');
        } else {
          await tap(t, 'Use a one-time code');
          await t.enterText(
            find.byType(TextFormField).first,
            demo.accounts.first['phone'],
          );
          await t.enterText(find.byType(TextFormField).last, grant['code']);
          await tap(t, 'Continue');
        }
        expect(find.text('Preapproved fills'), findsOneWidget);
        await tap(t, '₹500 · D2 · Diesel');
        expect(
          t.widget<EditableText>(find.byType(EditableText)).controller.text,
          isEmpty,
        );
        await t.enterText(find.byType(TextFormField), 'AP16AB3334');
        await tap(t, 'Continue');
        expect(
          find.text('Vehicle does not match this approval.'),
          findsOneWidget,
        );
        await t.enterText(find.byType(TextFormField), plate);
        await tap(t, 'Continue');
        await tap(t, 'Confirm');
        expect(find.byType(Keypad), findsOneWidget);
        expect(demo.requests.first['status'], 'DISPENSING');
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
