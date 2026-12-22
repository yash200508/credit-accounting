import 'dart:async';
import 'dart:convert';
import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keep the actual Supabase Dart Auth and PostgREST SDKs. Only HTTP is fake.
/// The user metadata is intentionally wrong, even for restricted roles.
class StationFixture {
  StationFixture(this.role);
  String role;
  bool assigned = true;
  bool active = true;
  bool openShift = false;
  final auth = <String, Json>{};
  final calls = <Json>[];
  final identity = {
    'id': 'actor',
    'user_metadata': {'role': 'OWNER'},
  };
  late final db = SupabaseClient(
    'https://station.invalid',
    'sb_publishable_test',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(request),
  );
  Future<http.Response> request(http.Request req) async {
    http.Response json(Object value, [int code = 200]) => http.Response(
      jsonEncode(value),
      code,
      request: req,
      headers: {'Content-Type': 'application/json; charset=utf-8'},
    );
    final body = req.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(req.body) as Json;
    if (req.url.path.startsWith('/auth/v1/')) {
      final route = req.url.pathSegments.last;
      auth[route] = body;
      switch (route) {
        case 'token':
        case 'verify':
          return json({
            'user': identity,
            'token_type': 'bearer',
            'access_token': 'station-test',
            'refresh_token': 'fixture',
          });
        case 'user':
          return json(identity);
        case 'logout':
        case 'otp':
          return json({});
      }
    }
    if (req.url.path != '/rest/v1/rpc/bunk' ||
        req.headers['authorization'] != 'Bearer station-test') {
      throw StateError('Unexpected request');
    }
    calls.add(body);
    if (!assigned) {
      return json({'code': 'P0001', 'message': 'BUNK_NO_ACCESS'}, 400);
    }
    final payload = body['payload'] as Json;
    final station = payload['stationId'] ?? 'one';
    final current = {'userId': 'actor', 'stationId': station, 'role': role};
    switch (body['action']) {
      case 'access':
        return json(current);
      case 'state':
        return json({
          ...current,
          'name': 'Test user',
          'station': station == 'one' ? 'North station' : 'South station',
          'stations': [
            {'id': 'one', 'name': 'North station'},
            {'id': 'two', 'name': 'South station'},
          ],
          if (role == 'OWNER')
            'accessMembers': [
              {
                'id': 'other',
                'name': 'Sam',
                'role': 'ATTENDANT',
                'phoneLast4': '4321',
                'active': active,
              },
              {
                'id': 'protected',
                'name': 'Other owner',
                'role': 'OWNER',
                'active': true,
              },
            ],
        });
      case 'set_access':
        if (openShift) {
          return json({'code': 'P0001', 'message': 'BUNK_ACCESS_BUSY'}, 400);
        }
        active = payload['active'];
        return json({'id': 'other'});
      case 'link':
        return json({'id': 'new-user'});
      default:
        throw StateError('Unexpected action');
    }
  }
}

Future<void> tap(WidgetTester t, String label) async {
  final button = find.text(label);
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

Future<void> open(
  WidgetTester t,
  StationFixture site, {
  bool login = true,
  bool phone = false,
}) async {
  // Supabase creates a JSON isolate that must initialize outside fake time.
  await t.runAsync(() async => site.db);
  addTearDown(() => site.db.dispose());
  await t.pumpWidget(Bunkwise(db: site.db));
  await t.pumpAndSettle();
  expect(find.text('Explore the demo'), findsNothing);
  if (!login) return;
  await t.enterText(
    find.byType(TextField).first,
    phone ? '90000 00001' : 'test@example.invalid',
  );
  await t.enterText(find.byType(TextField).last, 'sample password');
  await tap(t, 'Sign in');
}

Future<void> menu(WidgetTester t) async {
  await t.tap(find.byTooltip('Menu'));
  await t.pumpAndSettle();
}

void main() {
  for (final role in ['OWNER', 'MANAGER', 'ATTENDANT', 'CUSTOMER', 'DRIVER']) {
    testWidgets('Connected $role is selected by the RPC, then signs out', (
      t,
    ) async {
      final site = StationFixture(role);
      final phone = role == 'CUSTOMER';
      await open(t, site, phone: phone);
      expect(
        site.auth['token']?[phone ? 'phone' : 'email'],
        phone ? '+919000000001' : 'test@example.invalid',
      );
      expect(site.calls.first, {'action': 'state', 'payload': {}});
      expect(find.text(role), findsOneWidget);
      expect(
        find.text('New sale'),
        canBill(role) ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Accounts'),
        canManage(role) || role == 'CUSTOMER' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Shifts'),
        canBill(role) ? findsOneWidget : findsNothing,
      );
      await menu(t);
      expect(find.text('Switch role'), findsNothing);
      expect(
        find.text('Station access'),
        role == 'OWNER' ? findsOneWidget : findsNothing,
      );
      await tap(t, 'Sign out');
      expect(site.db.auth.currentSession, isNull);
      expect(find.text('North station'), findsNothing);
      expect(find.text('Sign in'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final create in [false, true]) {
    testWidgets(
      'Phone ${create ? 'first access' : 'recovery'} requires a password before station data',
      (t) async {
        final site = StationFixture('DRIVER')..assigned = false;
        await open(t, site, login: false);
        await tap(t, create ? 'Register mobile number' : 'Forgot password?');
        await t.enterText(find.byType(TextField).first, '90000 00001');
        await tap(t, 'Send code');
        expect(site.auth['otp']?['create_user'], create);
        expect(site.auth['otp']?['phone'], '+919000000001');
        await t.enterText(find.byType(TextField).last, '123456');
        await tap(t, 'Verify');
        expect(find.text('New password'), findsOneWidget);
        expect(site.calls, isEmpty);
        await t.enterText(find.byType(TextField), 'Test-Access-1234');
        await tap(t, 'Save password');
        expect(site.auth['user']?['password'], 'Test-Access-1234');
        expect(find.text('Station access needed'), findsOneWidget);
        expect(find.text('North station'), findsNothing);
        site.assigned = true;
        await tap(t, 'Retry');
        expect(find.text('DRIVER'), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'A manager can link a verified customer without granting staff access',
    (t) async {
      final site = StationFixture('MANAGER');
      await open(t, site);
      await tap(t, 'Accounts');
      await tap(t, 'Link user');
      await t.tap(find.byType(DropdownButtonFormField<String>));
      await t.pumpAndSettle();
      expect(find.text('ATTENDANT'), findsNothing);
      expect(find.text('OWNER'), findsNothing);
      await t.tap(find.text('CUSTOMER').last);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextFormField).last, '90000 00001');
      await tap(t, 'Continue');
      expect(find.text('Grant station access?'), findsOneWidget);
      await tap(t, 'Confirm');
      final link =
          site.calls.singleWhere((r) => r['action'] == 'link')['payload']
              as Json;
      expect(link['phone'], '+919000000001');
      expect(link['role'], 'CUSTOMER');
      expect(link.containsKey('name'), isFalse);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Owner confirms access changes, handles active shift and restores access in Telugu',
    (t) async {
      final site = StationFixture('OWNER');
      await open(t, site);
      await menu(t);
      await tap(t, 'Station access');
      expect(find.textContaining('4321'), findsOneWidget);
      expect(find.text('Other owner'), findsNothing);
      await tap(t, 'Pause access');
      await tap(t, 'Cancel');
      expect(site.calls, hasLength(1));
      site.openShift = true;
      await tap(t, 'Pause access');
      await tap(t, 'Confirm');
      expect(find.textContaining('Finish the open shift'), findsOneWidget);
      expect(site.active, isTrue);
      site.openShift = false;
      await tap(t, 'Pause access');
      await tap(t, 'Confirm');
      expect(site.active, isFalse);
      final writes = site.calls.where((r) => r['action'] == 'set_access');
      final payload = writes.last['payload'] as Json;
      expect(payload, {
        'id': 'other',
        'active': false,
        'stationId': 'one',
        'key': isA<String>(),
      });
      expect(find.text('Restore access'), findsOneWidget);
      await t.tap(find.byTooltip('తెలుగు'));
      await t.pumpAndSettle();
      await tap(t, 'అనుమతి పునరుద్ధరించండి');
      await tap(t, 'నిర్ధారించండి');
      expect(site.active, isTrue);
      expect(writes.last['payload']['key'], isNot(payload['key']));
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Access checks close forms on suspension and retry without a stale station',
    (t) async {
      final site = StationFixture('MANAGER');
      await open(t, site);
      await tap(t, 'Accounts');
      await tap(t, 'Add customer');
      expect(find.byType(AlertDialog), findsOneWidget);
      site.assigned = false;
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(site.calls.last, {
        'action': 'access',
        'payload': {'stationId': 'one'},
      });
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('North station'), findsNothing);
      expect(find.text('Station access needed'), findsOneWidget);
      site.assigned = true;
      site.role = 'DRIVER';
      await tap(t, 'Retry');
      expect(site.calls.last['payload'], isEmpty);
      expect(find.text('DRIVER'), findsOneWidget);
      expect(find.text('Accounts'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Background hides the station and resume checks changes before revealing it',
    (t) async {
      final site = StationFixture('OWNER');
      await open(t, site);
      // The inactive transition is the last rendered frame before pause.
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(find.text('North station'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      site.role = 'ATTENDANT';
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('Station access needed'), findsOneWidget);
      expect(find.text('OWNER'), findsNothing);
      await tap(t, 'Retry');
      expect(find.text('ATTENDANT'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Station switch clears old controls and checks the new station', (
    t,
  ) async {
    final site = StationFixture('OWNER');
    await open(t, site);
    await menu(t);
    await tap(t, 'Station access');
    await menu(t);
    await tap(t, 'Switch station');
    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('South station').last);
    await t.pumpAndSettle();
    site.role = 'DRIVER';
    await tap(t, 'Continue');
    expect(find.text('DRIVER'), findsOneWidget);
    expect(find.text('North station'), findsNothing);
    expect(find.text('Pause access'), findsNothing);
    expect(find.text('South station'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
    await t.pumpAndSettle();
    expect(site.calls.last, {
      'action': 'access',
      'payload': {'stationId': 'two'},
    });
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Signing out of OTP setup never requests station data', (
    t,
  ) async {
    final site = StationFixture('MANAGER');
    await open(t, site, login: false);
    await tap(t, 'Register mobile number');
    await t.enterText(find.byType(TextField).first, '90000 00001');
    await tap(t, 'Send code');
    await t.enterText(find.byType(TextField).last, '123456');
    await tap(t, 'Verify');
    await tap(t, 'Sign out');
    expect(find.text('Sign in'), findsOneWidget);
    expect(site.db.auth.currentSession, isNull);
    expect(site.calls, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  test(
    'Reject a late station response, wrong subject and wrong station',
    () async {
      final response = Completer<Json>();
      final api = BunkApi((op, payload) => response.future, userId: 'actor');
      final delayed = api.read();
      api.releaseStation();
      response.complete({
        'stationId': 'one',
        'role': 'OWNER',
        'userId': 'actor',
      });
      await expectLater(delayed, throwsA(isA<StationAccessChanged>()));
      await expectLater(
        api.read(station: 'two'),
        throwsA(isA<StationAccessChanged>()),
      );
      final wrong = BunkApi(
        (op, payload) async => {
          'stationId': 'one',
          'role': 'OWNER',
          'userId': 'another',
        },
        userId: 'actor',
      );
      await expectLater(wrong.read(), throwsA(isA<StationAccessChanged>()));
      await expectLater(wrong.run('sale', {}), throwsStateError);
    },
  );
}
