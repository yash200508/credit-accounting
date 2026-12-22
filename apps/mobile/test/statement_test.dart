import 'package:bunk_mobile/bunk.dart';
import 'package:bunk_mobile/statement.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final account = <String, dynamic>{
    'name': '=unsafe',
    'id': 'a',
    'principal': 80000,
    'interest': 31,
    'paperHistory': true,
  };
  final state = <String, dynamic>{
    'stationId': 's',
    'station': 'Bunkwise',
    'role': 'CUSTOMER',
    'userId': 'u',
  };
  final report = <String, dynamic>{
    ...state,
    'accountId': 'a',
    'month': '2026-12',
    'currentMonth': '2026-12',
    'version': 806,
    'count': 3,
    'openingP': 100000,
    'openingI': 50,
    'closingP': 80000,
    'closingI': 31,
    'rows': <Json>[
      {
        'id': '1',
        'date': '2026-12-01',
        'kind': 'INTEREST_CHARGE',
        'p': 0,
        'i': 25,
      },
      {
        'id': '2',
        'date': '2026-12-02',
        'kind': 'CUSTOMER_REPAYMENT',
        'p': -25000,
        'i': -44,
      },
      {
        'id': '3',
        'date': '2026-12-03',
        'kind': 'PRINCIPAL_INCREASE',
        'p': 5000,
        'i': 0,
        'reason': ' @formula',
      },
    ],
  };
  test(
    'all pages reconcile both receivables and escape spreadsheet formula cells',
    () async {
      final v = await readStatement('current', (month, offset) async {
        expect(month, offset == 0 ? 'current' : '2026-12');
        return {
          ...report,
          'rows': rows(report, 'rows').skip(offset).take(2).toList(),
        };
      });
      final csv = statementCsv(v, 'Station', account, false);
      expect(csv, contains('800.31'));
      expect(csv, contains('750.31'));
      expect(csv, contains("'=unsafe"));
      expect(csv, contains("' @formula"));
      expect(
        statementCsv(v, 'Station', account, true),
        contains('ముగింపు బకాయి'),
      );
    },
  );
  test(
    'reject a racing post, missing page, duplicate and incorrect closing balance',
    () async {
      for (final invalid in <Json>[
        {'version': 807},
        {'rows': <Json>[]},
        {
          'rows': [rows(report, 'rows').first],
        },
        {
          'rows': [
            {...rows(report, 'rows').last, 'p': 5001},
          ],
        },
      ]) {
        await expectLater(
          readStatement(
            'current',
            (_, offset) async => offset == 0
                ? {...report, 'rows': rows(report, 'rows').take(2).toList()}
                : {
                    ...report,
                    'rows': rows(report, 'rows').skip(2).toList(),
                    ...invalid,
                  },
          ),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'carried amounts occur once and an interest waiver reduces the archived balance',
    () async {
      final archive = <Json>[
        {
          'id': '1',
          'date': '2023-09-01',
          'kind': 'OPENING_PRINCIPAL',
          'p': 100000,
          'i': 0,
        },
        {
          'id': '2',
          'date': '2023-09-01',
          'kind': 'OPENING_INTEREST',
          'p': 0,
          'i': 325,
        },
        {
          'id': '3',
          'date': '2023-09-02',
          'kind': 'PAYMENT',
          'p': -2500,
          'i': 0,
        },
        {
          'id': '4',
          'date': '2023-09-02',
          'kind': 'WAIVER',
          'p': 0,
          'i': -75,
          'reason': 'Page 8',
        },
      ];
      final v = await readStatement(
        'paper',
        (_, offset) async => {
          ...report,
          'month': 'paper',
          'count': 4,
          'openingP': 0,
          'openingI': 0,
          'closingP': 97500,
          'closingI': 250,
          'rows': archive.skip(offset).take(2).toList(),
        },
      );
      final csv = statementCsv(v, 'Station', account, false);
      expect(csv, contains('"Balance at transfer","975.00","2.50","977.50"'));
      expect(csv, contains('"Opening principal"'));
      expect(csv, contains('"Opening interest"'));
      expect(csv, contains('"Interest waived","","","","0.75","977.50"'));
      expect(csv, contains('"Page 8"'));
      final telugu = statementCsv(v, 'Station', account, true);
      expect(telugu, contains('బదిలీ సమయానికి బకాయి'));
      expect(telugu, contains('వడ్డీ మాఫీ'));
    },
  );

  test('query response cannot silently switch account', () async {
    final api = BunkApi(
      (_, _) async => state,
      userId: 'u',
      statements: (_) async => {...report, 'accountId': 'other'},
    );
    await api.read();
    await expectLater(
      api.statementPage('s', 'a', 'all', 0),
      throwsA(isA<StationAccessChanged>()),
    );
  });
  testWidgets('only owner and linked customer have a paper register button', (
    tester,
  ) async {
    for (final role in [
      'OWNER',
      'MANAGER',
      'CUSTOMER',
      'DRIVER',
      'ATTENDANT',
    ]) {
      final view = {...state, 'role': role};
      final api = BunkApi(
        (_, _) async => view,
        userId: 'u',
        statements: (_) async => report,
      );
      await api.read();
      await tester.pumpWidget(
        MaterialApp(
          home: AccountStatement(
            key: ValueKey(role),
            api: api,
            state: view,
            account: account,
            te: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('పాత ఖాతా పుస్తకం'),
        role == 'OWNER' || role == 'CUSTOMER' ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets(
    'customer opens the separate paper archive and returns to posted transactions',
    (tester) async {
      final api = BunkApi(
        (_, _) async => state,
        userId: 'u',
        statements: (args) async {
          if (args['p_month'] != 'paper') return report;
          return {
            ...report,
            'month': 'paper',
            'count': 1,
            'openingP': 0,
            'openingI': 0,
            'closingP': 300,
            'closingI': 0,
            'rows': <Json>[
              {
                'id': '1',
                'date': '2024-04-01',
                'kind': 'CREDIT',
                'p': 300,
                'i': 0,
              },
            ],
          };
        },
      );
      await api.read();
      await tester.pumpWidget(
        MaterialApp(
          home: AccountStatement(
            api: api,
            state: state,
            account: account,
            te: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2026-12'), findsOneWidget);
      await tester.tap(find.text('Paper register'));
      await tester.pumpAndSettle();
      expect(find.textContaining('old entries'), findsOneWidget);
      expect(find.text('Balance at transfer'), findsOneWidget);
      expect(find.text('Closing balance'), findsNothing);
      expect(find.text('2026-12'), findsNothing);
      await tester.tap(find.text('Monthly statement'));
      await tester.pumpAndSettle();
      expect(find.text('2026-12'), findsOneWidget);
    },
  );
}
