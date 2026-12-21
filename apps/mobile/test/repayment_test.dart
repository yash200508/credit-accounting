import 'dart:convert';

import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/dashboard.dart';
import 'package:bunk_mobile/demo.dart';
import 'package:bunk_mobile/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

Json payment(int principal, [int interest = 0]) => {
  'customerId': 'k',
  'method': 'CASH',
  'principal': principal,
  'interest': interest,
};

String snapshot(DemoStation demo) => jsonEncode([
  demo.accounts,
  demo.daily,
  demo.entries,
  demo.bills,
  demo.products,
  demo.shifts,
  demo.requests,
  demo.seq,
]);

Future<void> click(WidgetTester t, String text) async {
  final choices = find.text(text);
  if (choices.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      choices,
      260,
      scrollable: find.byType(Scrollable).first,
    );
  }
  final choice = choices.first;
  await t.ensureVisible(choice);
  await t.pumpAndSettle();
  await t.tap(choice);
  await t.pumpAndSettle();
}

Finder get amounts => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextFormField),
);

Future<void> dashboard(
  WidgetTester t,
  Endpoint session, {
  bool te = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(390, 844);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: bunkTheme(te),
      home: Dashboard(
        api: BunkApi(session, demo: true),
        te: te,
        signOut: () async {},
        language: const SizedBox.shrink(),
        now: t.binding.clock.now,
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  const purchase = {
    'kind': 'PURCHASE',
    'amount': 900000,
    'label': 'Depot',
    'productId': 'P1',
    'volume': 100000,
  };
  Json payout(int amount) => {
    'kind': 'SUPPLIER_PAYMENT',
    'label': ' depot ',
    'amount': amount,
    'method': 'CASH',
  };

  test(
    'P1 receives 100 L, supplier payment reduces ₹9,000 to ₹8,000, excess has no effect',
    () async {
      final demo = DemoStation();
      demo.products.first['stock'] = 3400000;
      final manager = demo.session('MANAGER'), owner = demo.session('OWNER');
      await manager('entry', purchase);
      expect(demo.products.first['stock'], 3500000);
      expect(demo.products[1]['stock'], 3300000);
      expect(
        supplierDue(rows(await owner('state', {}), 'suppliers'), 'Depot'),
        900000,
      );
      await owner('entry', payout(100000));
      expect(
        supplierDue(rows(await manager('state', {}), 'suppliers'), 'DEPOT'),
        800000,
      );
      for (final role in ['CUSTOMER', 'DRIVER', 'ATTENDANT']) {
        final person = demo.session(role);
        final state = await person('state', {});
        expect(state['suppliers'], isNull);
        expect(rows(state, 'entries'), isEmpty);
        if (role != 'ATTENDANT') {
          expect(rows(state, 'products').first['stock'], isNull);
        }
        await expectLater(person('entry', purchase), throwsStateError);
        await expectLater(person('entry', payout(1)), throwsStateError);
      }
      final before = snapshot(demo);
      await expectLater(
        owner('entry', payout(800001)),
        throwsA(SupplierIssue.overpayment),
      );
      await expectLater(
        manager('entry', {...purchase, 'volume': 1500001}),
        throwsA(SupplierIssue.capacity),
      );
      await expectLater(
        manager('entry', {...purchase, 'volume': 0}),
        throwsStateError,
      );
      await expectLater(
        manager('entry', {...payout(1), 'label': 'Missing'}),
        throwsA(SupplierIssue.overpayment),
      );
      expect(snapshot(demo), before);
      await manager('entry', payout(800000));
      expect(demo.suppliers.single['due'], 0);
      expect(demo.products.first['stock'], 3500000);
    },
  );

  for (final variance in [false, true]) {
    test(
      '10 L shift ${variance ? "with 1 L variance and ₹100 shortage needs owner" : "matches for manager"}',
      () async {
        final demo = DemoStation();
        final staff = demo.session('ATTENDANT');
        final manager = demo.session('MANAGER'), owner = demo.session('OWNER');
        await staff('entry', {'kind': 'CHECK_IN'});
        await expectLater(
          staff('entry', {'kind': 'CHECK_IN'}),
          throwsStateError,
        );
        await staff('sale', {
          'productId': 'D2',
          'volume': 10000,
          'amount': 96000,
          'method': 'CASH',
        });
        final shift = demo.shifts.first;
        final id = {'id': shift['id']};
        await expectLater(owner('verify_shift', id), throwsStateError);
        await staff('close_shift', {
          ...id,
          'closing': shift['opening'] + (variance ? 11000 : 10000),
          'cash': variance ? 286000 : 296000,
        });
        expect(shift['expectedCash'], 296000);
        expect(shift['expectedMeter'], shift['opening'] + 10000);
        expect(demo.requests.first['status'], 'CANCELLED');
        expect(shift['status'], 'SUBMITTED');
        final before = snapshot(demo);
        await expectLater(staff('verify_shift', id), throwsStateError);
        await expectLater(
          manager('entry', {'kind': 'DAY_CLOSE'}),
          throwsStateError,
        );
        if (variance) {
          await expectLater(manager('verify_shift', id), throwsStateError);
        }
        expect(snapshot(demo), before);
        await (variance ? owner : manager)('verify_shift', id);
        expect(shift['status'], 'CLOSED');
        await expectLater(owner('verify_shift', id), throwsStateError);
        await owner('verify_shift', {'id': 'old'});
        await staff('entry', {'kind': 'CHECK_OUT'});
        await manager('entry', {'kind': 'DAY_CLOSE'});
        expect(demo.entries.first['kind'], 'DAY_CLOSE');
      },
    );
  }

  testWidgets(
    'Purchase capacity error keeps P1, amount and quantity ready to correct',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      demo.products.first['stock'] = 3400000;
      await dashboard(t, demo.session('MANAGER'));
      await click(t, 'PURCHASE');
      await t.enterText(amounts.first, 'Depot');
      await t.enterText(amounts.at(1), '9000');
      await t.tap(find.byType(DropdownButtonFormField<String>));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('P1 · Petrol').last);
      await t.pumpAndSettle();
      final before = snapshot(demo);
      await t.enterText(amounts.last, '1600.001');
      await click(t, 'Continue');
      expect(find.textContaining('Maximum 1,600 L'), findsOneWidget);
      expect(snapshot(demo), before);
      await t.enterText(amounts.last, '100');
      await click(t, 'Continue');
      expect(find.textContaining('Balance after entry ₹9,000'), findsOneWidget);
      await click(t, 'Confirm');
      expect(demo.products.first['stock'], 3500000);
      expect(demo.suppliers.single['due'], 900000);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final te in [false, true]) {
    testWidgets(
      'Full supplier balance and correction with no recent purchase (${te ? "Telugu" : "English"})',
      (t) async {
        final demo = DemoStation(now: t.binding.clock.now);
        final manager = demo.session('MANAGER');
        await manager('entry', purchase);
        await manager('entry', payout(100000));
        await dashboard(t, (action, args) async {
          final state = await manager(action, args);
          if (action == 'state') state['entries'] = [];
          return state;
        }, te: te);
        await click(t, te ? 'నివేదికలు' : 'Reports');
        expect(
          find.text(te ? 'సరఫరాదారుల బాకీలు' : 'Supplier balances'),
          findsOneWidget,
        );
        expect(find.text('₹8,000'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await click(t, te ? 'సరఫరాదారు చెల్లింపు' : 'SUPPLIER PAYMENT');
        expect(find.textContaining('₹8,000 ·'), findsWidgets);
        final before = snapshot(demo);
        await t.enterText(amounts.first, '8000.01');
        await click(t, te ? 'కొనసాగించండి' : 'Continue');
        expect(
          find.textContaining(
            te ? 'గరిష్ఠ చెల్లింపు ₹8,000' : 'Maximum payment ₹8,000',
          ),
          findsOneWidget,
        );
        expect(find.text('8000.01'), findsOneWidget);
        expect(snapshot(demo), before);
        await t.enterText(amounts.first, '8000');
        await click(t, te ? 'కొనసాగించండి' : 'Continue');
        await click(t, te ? 'నిర్ధారించండి' : 'Confirm');
        expect(demo.suppliers.single['due'], 0);
        expect(demo.entries.length, 3);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Supplier rejection refreshes balance and preserves the draft until confirmation',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      final manager = demo.session('MANAGER');
      await manager('entry', purchase);
      int attempts = 0;
      await dashboard(t, (action, args) async {
        if (action == 'entry' && ++attempts == 1) {
          await demo.session('OWNER')('entry', {
            ...payout(100000),
            'label': 'Depot',
          });
          throw const PostgrestException(
            message: 'BUNK_SUPPLIER_OVERPAYMENT',
            code: 'P0001',
          );
        }
        return manager(action, args);
      });
      await click(t, 'SUPPLIER PAYMENT');
      await t.enterText(amounts.first, '9000');
      await click(t, 'Continue');
      await click(t, 'Confirm');
      expect(attempts, 1);
      expect(find.textContaining('Maximum payment ₹8,000'), findsOneWidget);
      expect(find.text('9000.00'), findsOneWidget);
      await t.enterText(amounts.first, '8000');
      await click(t, 'Continue');
      await click(t, 'Confirm');
      expect(attempts, 2);
      expect(demo.suppliers.single['due'], 0);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'Partial payment, overpayment rejection, and exact settlement across roles',
    () async {
      final demo = DemoStation();
      final manager = demo.session('MANAGER'), owner = demo.session('OWNER');
      final customer = demo.session('CUSTOMER'),
          driver = demo.session('DRIVER');
      final invoice = await manager('repay', payment(100000));
      expect(demo.entries.single['id'], invoice['id']);
      final state = await customer('state', {});
      expect(rows(state, 'entries').single['amount'], 100000);
      expect(rows(state, 'customers').single['principal'], 1580000);
      expect(rows(state, 'customers').single['available'], 3420000);
      expect(rows(await driver('state', {}), 'entries'), isEmpty);
      final before = snapshot(demo);
      await expectLater(customer('repay', payment(1)), throwsStateError);
      await expectLater(driver('repay', payment(1)), throwsStateError);
      await expectLater(
        owner('repay', payment(1580001)),
        throwsA(RepaymentIssue.principal),
      );
      expect(snapshot(demo), before);
      await owner('repay', payment(1580000));
      expect(demo.accounts.first['principal'], 0);
      expect(demo.accounts.first['available'], 5000000);
      expect(demo.daily['collections'], 3480000 + 1680000);
      expect(demo.daily['repayments'], 14);
      final settled = snapshot(demo);
      await expectLater(
        manager('repay', payment(1)),
        throwsA(RepaymentIssue.nothingDue),
      );
      expect(snapshot(demo), settled);
    },
  );

  test(
    'Separate principal and interest caps, split UPI and duplicate references',
    () async {
      final demo = DemoStation();
      demo.accounts.first['interest'] = 10000;
      final manager = demo.session('MANAGER');
      final before = snapshot(demo);
      for (final v in [
        payment(0),
        payment(-1, 2),
        payment(1, -1),
        {...payment(1), 'interest': 0.1},
      ]) {
        await expectLater(manager('repay', v), throwsA(RepaymentIssue.invalid));
      }
      await expectLater(
        manager('repay', payment(0, 10001)),
        throwsA(RepaymentIssue.interest),
      );
      await expectLater(
        manager('repay', payment(1680001, 10001)),
        throwsA(RepaymentIssue.overpayment),
      );
      expect(snapshot(demo), before);
      await manager('repay', payment(0, 1));
      final upi = {
        ...payment(100000, 9999),
        'method': 'UPI',
        'reference': ' test-42 ',
      };
      await manager('repay', upi);
      expect(demo.accounts.first['principal'], 1580000);
      expect(demo.accounts.first['interest'], 0);
      expect(demo.entries.first['amount'], 109999);
      expect(demo.entries.first['reference'], 'TEST-42');
      final posted = snapshot(demo);
      await expectLater(
        manager('repay', {...upi, 'interest': 0, 'reference': 'TEST-42'}),
        throwsStateError,
      );
      expect(snapshot(demo), posted);
    },
  );

  test(
    'Attendant QR permits one matched collection and survives a correction',
    () async {
      var now = DateTime.utc(2026, 12, 21);
      final demo = DemoStation(now: () => now);
      final staff = demo.session('ATTENDANT');
      final code = await demo.session('CUSTOMER')('issue_qr', {});
      await expectLater(staff('repay', payment(1)), throwsStateError);
      await staff('lookup', code);
      await expectLater(
        staff('repay', {...payment(1), 'customerId': 'v'}),
        throwsStateError,
      );
      await expectLater(
        staff('repay', payment(1680001)),
        throwsA(RepaymentIssue.principal),
      );
      await staff('repay', payment(100000));
      await expectLater(staff('repay', payment(100000)), throwsStateError);
      await staff('lookup', code);
      now = now.add(const Duration(minutes: 5));
      await expectLater(staff('repay', payment(100000)), throwsStateError);
      expect(demo.entries.single['amount'], 100000);
      expect(demo.accounts.first['principal'], 1580000);
    },
  );

  test(
    'Cash and digital rejection codes use localized messages, unknown errors stay distinct',
    () {
      for (final code in [
        'RPP_PRINCIPAL_EXCEEDS_DUE',
        'RPP_INTEREST_EXCEEDS_DUE',
        'BUNK_OVERPAYMENT',
      ]) {
        final issue = RepaymentIssue.fromServer(code)!;
        expect(issue.message(false), contains('outstanding balance'));
        expect(issue.message(true), contains('బాకీ'));
      }
      expect(
        RepaymentIssue.fromServer('RPP_NOTHING_DUE'),
        RepaymentIssue.nothingDue,
      );
      expect(RepaymentIssue.fromServer('UNKNOWN'), isNull);
    },
  );

  testWidgets(
    'Attendant collection is visible to the customer and private from the driver',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      await dashboard(t, demo.session('ATTENDANT'));
      await click(t, 'Collect');
      await click(t, 'Use sample driver');
      await t.enterText(amounts.first, '1000');
      await click(t, 'Continue');
      await click(t, 'Confirm');
      expect(find.text('Payment receipt'), findsWidgets);
      expect(demo.entries.single['shiftId'], 'shift');
      await t.pumpWidget(const SizedBox.shrink());

      await dashboard(t, demo.session('CUSTOMER'));
      expect(find.text('Collect'), findsNothing);
      expect(find.text('₹34,200'), findsWidgets);
      await click(t, 'History');
      expect(find.text('REPAYMENT · ₹1,000'), findsOneWidget);
      await click(t, 'Receipt');
      expect(find.text('Payment receipt'), findsWidgets);
      await t.pumpWidget(const SizedBox.shrink());

      await dashboard(t, demo.session('DRIVER'));
      expect(find.text('Collect'), findsNothing);
      expect(find.text('₹34,200'), findsNothing);
      await click(t, 'History');
      expect(find.text('REPAYMENT · ₹1,000'), findsNothing);
      expect(find.textContaining('₹4,800'), findsWidgets);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final te in [false, true]) {
    testWidgets(
      'Partial payment then excessive amount stays editable in ${te ? "Telugu" : "English"}',
      (t) async {
        final demo = DemoStation(now: t.binding.clock.now);
        await dashboard(t, demo.session(te ? 'MANAGER' : 'OWNER'), te: te);
        final collect = te ? 'వసూలు' : 'Collect';
        final next = te ? 'కొనసాగించండి' : 'Continue';
        final confirm = te ? 'నిర్ధారించండి' : 'Confirm';
        await click(t, te ? 'ఖాతాలు' : 'Accounts');
        await click(t, collect);
        await t.enterText(amounts.first, '1000');
        await click(t, next);
        await click(t, confirm);
        expect(
          find.text(te ? 'చెల్లింపు రసీదు' : 'Payment receipt'),
          findsWidgets,
        );
        await t.pageBack();
        await t.pumpAndSettle();
        expect(demo.accounts.first['principal'], 1580000);
        await click(t, collect);
        final before = snapshot(demo);
        await t.enterText(amounts.first, '15800.01');
        await click(t, next);
        expect(
          find.textContaining(
            te ? 'గరిష్ఠ అసలు ₹15,800' : 'Maximum principal ₹15,800',
          ),
          findsOneWidget,
        );
        expect(find.text('15800.01'), findsOneWidget);
        expect(snapshot(demo), before);
        await t.enterText(amounts.first, '200');
        await t.enterText(amounts.last, '1');
        await click(t, next);
        expect(
          find.textContaining(te ? 'గరిష్ఠ వడ్డీ ₹0' : 'Maximum interest ₹0'),
          findsOneWidget,
        );
        expect(snapshot(demo), before);
        await t.enterText(amounts.last, '0');
        await click(t, next);
        await click(t, confirm);
        expect(demo.entries.length, 2);
        expect(demo.accounts.first['principal'], 1560000);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'Concurrent Supabase repayment rejection refreshes the cap without automatic retry',
    (t) async {
      final demo = DemoStation(now: t.binding.clock.now);
      final manager = demo.session('MANAGER');
      int attempts = 0;
      await dashboard(t, (action, args) async {
        if (action == 'repay' && ++attempts == 1) {
          demo.accounts.first['principal'] = 98000;
          throw const PostgrestException(
            message: 'RPP_PRINCIPAL_EXCEEDS_DUE',
            code: 'P0001',
          );
        }
        return manager(action, args);
      });
      await click(t, 'Accounts');
      await click(t, 'Collect');
      await t.enterText(amounts.first, '1000');
      await click(t, 'Continue');
      await click(t, 'Confirm');
      expect(find.textContaining('Maximum principal ₹980'), findsOneWidget);
      expect(find.text('1000.00'), findsOneWidget);
      expect(attempts, 1);
      expect(demo.entries, isEmpty);
      await t.enterText(amounts.first, '980');
      await click(t, 'Continue');
      await click(t, 'Confirm');
      expect(attempts, 2);
      expect(demo.entries.single['amount'], 98000);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
