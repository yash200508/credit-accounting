import 'dart:convert';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import 'bunk.dart';

const demoNames = {
  'OWNER': ('Owner', 'యజమాని', 'Yash Reddy'),
  'MANAGER': ('Manager', 'మేనేజర్', 'Anitha'),
  'ATTENDANT': ('Attendant', 'అటెండెంట్', 'Ravi Sharma'),
  'CUSTOMER': ('Customer', 'ఖాతాదారు', 'Kiran Logistics'),
  'DRIVER': ('Driver', 'డ్రైవర్', 'Arjun Rao'),
};

/// Isolated training data. This adapter has no credentials or network client.
class DemoStation {
  DemoStation({this.now = DateTime.now});
  final DateTime Function() now;
  ({String token, String shiftId, DateTime expires})? _collection;
  final _codes = {'DRIVER': 'BUNKWISE-DEMO-${const Uuid().v4()}'};

  void _revoke(String role) {
    _codes.remove(role);
    final driverId = role == 'DRIVER' ? 'arjun' : null;
    for (final r in requests) {
      if (r['driverId'] == driverId &&
          ['PENDING', 'APPROVED'].contains(r['status'])) {
        r['status'] = 'CANCELLED';
      }
    }
  }

  final _attachments = <String, Uint8List>{};
  Future<Uint8List?> proof(String path, Uint8List? image) async {
    if (image != null) {
      if (_attachments.containsKey(path)) {
        throw StateError('Proof already attached');
      }
      _attachments[path] = image;
    }
    return _attachments[path];
  }

  final products = <Json>[
    for (final x in [
      ('P1', 'Petrol', 10600, 3500000, 5000000),
      ('P2', 'Petrol', 10600, 3300000, 5000000),
      ('D1', 'Diesel', 9600, 2100000, 7500000),
      ('D2', 'Diesel', 9600, 2100000, 7500000),
    ])
      {
        'id': x.$1,
        'name': x.$2,
        'nozzle': x.$1,
        'rate': x.$3,
        'stock': x.$4,
        'capacity': x.$5,
      },
  ];
  final accounts = <Json>[
    {
      'name': 'Kiran Logistics',
      'id': 'k',
      'limit': 5000000,
      'principal': 1680000,
      'interest': 0,
      'available': 3320000,
      'rateBps': 0,
      'dueDays': 30,
      'graceDays': 5,
    },
    {
      'name': 'Veda Transport',
      'id': 'v',
      'limit': 60000000,
      'principal': 41170000,
      'interest': 0,
      'available': 18830000,
      'rateBps': 0,
      'dueDays': 30,
      'graceDays': 5,
    },
  ];
  final drivers = <Json>[
    {'customerId': 'k', 'name': 'Arjun Rao', 'id': 'arjun', 'active': true},
  ];
  int managerLimit = 2000000;
  String at([int minutes = 0]) =>
      now().toUtc().subtract(Duration(minutes: minutes)).toIso8601String();
  late final daily = <String, dynamic>{
    'day': at().substring(0, 10),
    'sales': 18642000,
    'volume': 1894700,
    'bills': 162,
    'collections': 3480000,
    'repayments': 12,
  };
  late final bills = <Json>[
    {
      'id': '0162',
      'at': at(3),
      'staff': 'Ravi Sharma',
      'nozzle': 'D2',
      'productId': 'D2',
      'rate': 9600,
      'method': 'CREDIT',
      'customerId': 'k',
      'customer': 'Kiran Logistics',
      'driverId': 'arjun',
      'vehicle': 'AP 16 AB 2486',
      'volume': 50000,
      'approvedAmount': 500000,
      'amount': 480000,
    },
    for (final b in [
      ('0161', 'P1', 10000, 10600, 'UPI', 'Anil'),
      ('0160', 'D1', 12500, 9600, 'CASH', 'Ram'),
      ('0159', 'P2', 20000, 10600, 'CASH', 'Meena'),
    ])
      {
        'id': b.$1,
        'at': at(7 + int.parse('0161') - int.parse(b.$1)),
        'staff': b.$6,
        'nozzle': b.$2,
        'productId': b.$2,
        'rate': b.$4,
        'volume': b.$3,
        'method': b.$5,
        'amount': costOf(b.$3, b.$4),
      },
  ];
  late final shifts = <Json>[
    {
      'id': 'shift',
      'staff': 'Ravi Sharma',
      'nozzle': 'D2',
      'opening': 25225000,
      'float': 200000,
      'status': 'OPEN',
      'at': at(2),
    },
    {
      'id': 'old',
      'staff': 'Meena',
      'nozzle': 'P2',
      'opening': 24650000,
      'status': 'SUBMITTED',
      'expectedCash': 1850000,
      'cash': 1830000,
      'closing': 25225000,
      'expectedMeter': 25225000,
      'at': at(120),
    },
  ];
  final entries = <Json>[];
  List<Json> get suppliers {
    final totals = <String, Json>{};
    for (final row in entries) {
      final purchase = row['kind'] == 'PURCHASE';
      if (!purchase && row['kind'] != 'SUPPLIER_PAYMENT') continue;
      final name = (row['label'] as String).trim();
      final key = name.toLowerCase();
      final supplier = totals[key] ??= {'name': name, 'due': 0};
      supplier['due'] += (purchase ? 1 : -1) * row['amount'];
    }
    return totals.values.toList();
  }

  void _checkEntry(String role, Json v, Json? product) {
    final label = (v['label'] as String?)?.trim() ?? '';
    final kind = v['kind'];
    if (label.length > 200) throw StateError('Invalid label');
    switch (kind) {
      case 'PURCHASE':
      case 'SUPPLIER_PAYMENT':
      case 'EXPENSE':
        final amount = v['amount'];
        if (!canManage(role) ||
            label.isEmpty ||
            amount is! int ||
            amount <= 0) {
          throw StateError('Invalid entry');
        }
        if (kind == 'PURCHASE') {
          final volume = v['volume'];
          if (volume is! int || volume <= 0 || product == null) {
            throw StateError('Invalid quantity or product');
          }
          if (volume > freeCapacity(product)) throw SupplierIssue.capacity;
        } else {
          if (!const {
            'CASH',
            'UPI',
            'CARD',
            'BANK',
          }.contains(v['method'] ?? 'CASH')) {
            throw StateError('Invalid payment method');
          }
          if (kind == 'SUPPLIER_PAYMENT' &&
              amount > supplierDue(suppliers, label)) {
            throw SupplierIssue.overpayment;
          }
        }
      case 'CHECK_IN':
      case 'CHECK_OUT':
        final last = entries
            .where(
              (e) =>
                  e['staff'] == demoNames[role]!.$3 &&
                  const {'CHECK_IN', 'CHECK_OUT'}.contains(e['kind']),
            )
            .firstOrNull;
        if (!canBill(role) ||
            (last?['kind'] == 'CHECK_IN') == (kind == 'CHECK_IN')) {
          throw StateError('Attendance out of order');
        }
      case 'DAY_CLOSE':
        if (!canManage(role) ||
            shifts.any((s) => s['status'] != 'CLOSED') ||
            requests.any(
              (r) =>
                  r['status'] == 'DISPENSING' ||
                  (const {'PENDING', 'APPROVED'}.contains(r['status']) &&
                      !isExpired(r, now())),
            )) {
          throw StateError('Pending shifts or approvals');
        }
      case 'DISPUTE':
        if (label.isEmpty) throw StateError('Description required');
      default:
        throw StateError('Unsupported entry');
    }
  }

  late final requests = <Json>[
    {
      'id': 'pending',
      'customerId': 'k',
      'customer': 'Kiran Logistics',
      'driver': 'Arjun Rao',
      'driverId': 'arjun',
      'vehicle': 'AP 16 AB 2486',
      'amount': 500000,
      'rate': 9600,
      'productId': 'D2',
      'status': 'PENDING',
      'at': at(),
      'expires': at(-5),
      'staff': 'Ravi Sharma',
      'shiftId': 'shift',
    },
  ];
  int seq = 163;
  Endpoint session(String role) => (action, v) async {
    final staff = demoNames[role]!.$3;
    final admin = canManage(role),
        customer = role == 'CUSTOMER',
        driver = role == 'DRIVER';
    final mine = shifts
        .where((s) => s['staff'] == staff && s['status'] == 'OPEN')
        .firstOrNull;
    final account = accounts.first;
    // Check the whole allocation before changing any balances, receipts or
    // counters. A failed entry must leave the sample QR available to correct.
    Json? payer;
    if (action == 'repay') {
      if (!canBill(role)) throw StateError('Payment not permitted');
      payer = accounts.where((c) => c['id'] == v['customerId']).firstOrNull;
      if (payer == null) throw StateError('Account unavailable');
      if (!admin) {
        final match = _collection;
        if (match == null ||
            mine?['id'] != match.shiftId ||
            payer['id'] != account['id'] ||
            !match.expires.isAfter(now()) ||
            !_codes.containsValue(match.token)) {
          throw StateError('Scan the account QR again');
        }
      }
      final issue = RepaymentIssue.check(payer, v);
      if (issue != null) throw issue;
      if (!const {'CASH', 'UPI', 'CARD', 'BANK'}.contains(v['method'])) {
        throw StateError('Invalid payment method');
      }
    }
    final digital =
        const {'UPI', 'CARD', 'BANK'}.contains(v['method']) &&
        (action == 'sale' || action == 'repay');
    final ref = digital
        ? (v['reference'] as String?)?.trim().toUpperCase()
        : null;
    if (digital &&
        (ref == null ||
            ref.isEmpty ||
            bills
                .followedBy(entries)
                .any(
                  (e) => e['method'] == v['method'] && e['reference'] == ref,
                ))) {
      throw StateError('Missing or duplicate payment reference');
    }
    final p = products.where((p) => p['id'] == v['productId']).firstOrNull;
    if (action == 'entry') _checkEntry(role, v, p);
    if (action == 'verify_shift') {
      final shift = shifts.where((s) => s['id'] == v['id']).firstOrNull;
      if (!admin ||
          shift == null ||
          shift['status'] != 'SUBMITTED' ||
          role != 'OWNER' &&
              (shift['cash'] != shift['expectedCash'] ||
                  shift['closing'] != shift['expectedMeter'])) {
        throw StateError('Shift unavailable or owner review required');
      }
    }
    if (action == 'close_shift' &&
        (mine == null ||
            mine['id'] != v['id'] ||
            v['closing'] is! int ||
            v['closing'] < mine['opening'] ||
            v['cash'] is! int ||
            v['cash'] < 0 ||
            requests.any(
              (r) => r['shiftId'] == mine['id'] && r['status'] == 'DISPENSING',
            ))) {
      throw StateError('Shift unavailable or fuel still dispensing');
    }
    final id = (seq++).toString().padLeft(4, '0');
    final q = requests
        .where((q) => q['id'] == (v['id'] ?? v['requestId']))
        .firstOrNull;
    final m = <String, dynamic>{
      'id': id,
      'at': at(),
      'staff': staff,
      'shiftId': mine?['id'],
    };
    final detail = {...v}
      ..remove('key')
      ..remove('token')
      ..remove('stationId');
    if (ref != null) detail['reference'] = ref;
    checkVehicle(action, detail);
    final currentTime = now();
    for (final r in requests) {
      if (isExpired(r, currentTime)) r['status'] = 'EXPIRED';
    }
    final reserved = requests
        .where((r) => ['DISPENSING', 'APPROVED'].contains(r['status']))
        .fold<int>(0, (a, b) => a + (b['amount'] as int));
    for (final c in accounts) {
      c['available'] =
          c['limit'] - c['principal'] - (c == account ? reserved : 0);
    }
    switch (action) {
      case 'state':
        return jsonDecode(
              jsonEncode({
                'role': role,
                'name': staff,
                'station': 'Lakshmi Fuels',
                'stationId': 'demo',
                if (canBill(role)) ...{
                  'demoDriverToken': _codes['DRIVER'],
                  'demoCustomerToken': _codes['CUSTOMER'],
                },
                'managerLimit': managerLimit,
                'products': canBill(role)
                    ? products
                    : [
                        for (final p in products)
                          {...p, 'stock': null, 'capacity': null},
                      ],
                if (admin) 'suppliers': suppliers,
                'customers': admin
                    ? accounts
                    : customer
                    ? [account]
                    : [],
                'drivers': admin
                    ? drivers
                    : customer
                    ? drivers.where((d) => d['customerId'] == 'k').toList()
                    : driver
                    ? [drivers.first]
                    : [],
                'daily': admin ? [daily] : [],
                if (admin)
                  'team': [
                    for (final r in ['ATTENDANT', 'MANAGER'])
                      {'id': r, 'role': r, 'name': demoNames[r]!.$3},
                  ],
                'requests': [
                  for (final r in requests)
                    if (admin ||
                        customer ||
                        (driver && r['driverId'] == 'arjun') ||
                        r['staff'] == staff)
                      {...r, 'mine': staff == r['staff']},
                ],
                'bills': bills
                    .where(
                      (b) =>
                          admin ||
                          (customer && b['customerId'] == 'k') ||
                          (driver && b['driverId'] == 'arjun') ||
                          b['staff'] == staff,
                    )
                    .toList(),
                'entries': entries
                    .where(
                      (b) =>
                          admin ||
                          b['staff'] == staff ||
                          (customer && b['customerId'] == 'k'),
                    )
                    .toList(),
                'shifts': [
                  for (final s in shifts)
                    if (admin || staff == s['staff'])
                      {...s, 'mine': s['staff'] == staff},
                ],
              }),
            )
            as Json;
      case 'issue_qr':
      case 'revoke_qr':
        if (!canPresent(role) || (driver && drivers.first['active'] != true)) {
          throw StateError('Cannot issue a QR for this role');
        }
        _revoke(role);
        if (action == 'issue_qr') {
          _codes[role] = 'BUNKWISE-DEMO-${const Uuid().v4()}';
          return {'token': _codes[role]};
        }
      case 'lookup':
      case 'request':
        final token = v['token'];
        final fromDriver =
            token == _codes['DRIVER'] && drivers.first['active'] == true;
        if (!canBill(role) ||
            token is! String ||
            (!fromDriver && token != _codes['CUSTOMER'])) {
          throw StateError('Invalid demo QR');
        }
        final name = fromDriver ? drivers.first['name'] : null;
        if (action == 'lookup') {
          if (role == 'ATTENDANT' && mine != null) {
            _collection = (
              token: token,
              shiftId: mine['id'] as String,
              expires: now().add(const Duration(minutes: 5)),
            );
          }
          return {...account, 'driver': name};
        }
        requests.insert(0, {
          ...m,
          ...detail,
          'customerId': 'k',
          'customer': account['name'],
          'driver': name,
          'driverId': fromDriver ? 'arjun' : null,
          'rate': p!['rate'],
          'status': 'PENDING',
          'expires': at(-5),
        });
      case 'decide':
        if (!customer ||
            q?['status'] != 'PENDING' ||
            v['approve'] && q!['amount'] > account['available']) {
          throw StateError('Invalid approval');
        }
        q!['status'] = v['approve'] ? 'APPROVED' : 'REJECTED';
      case 'start_fill':
        if (q?['status'] != 'APPROVED' || q?['staff'] != staff) {
          throw StateError('Approval missing');
        }
        q!['status'] = 'DISPENSING';
      case 'cancel_fill':
        if (!admin ||
            !['PENDING', 'APPROVED', 'DISPENSING'].contains(q?['status'])) {
          throw StateError('Cannot cancel fill');
        }
        q!['status'] = 'CANCELLED';
      case 'sale':
        if (v['method'] == 'CREDIT') {
          if (q?['status'] != 'DISPENSING' ||
              q?['staff'] != staff ||
              detail['vehicle'] != q?['vehicle'] ||
              v['amount'] > q?['amount']) {
            throw StateError('Approval missing');
          }
          q!['status'] = 'COMPLETED';
          account['principal'] += v['amount'];
          detail.addAll({
            'customerId': 'k',
            'customer': account['name'],
            'driverId': q['driverId'],
            'approvedAmount': q['amount'],
          });
        }
        p!['stock'] -= v['volume'];
        daily['sales'] += v['amount'];
        daily['volume'] += v['volume'];
        daily['bills']++;
        bills.insert(0, {...m, ...detail, 'rate': q?['rate'] ?? p['rate']});
      case 'repay':
        final c = payer!;
        if (!admin) _collection = null;
        c['principal'] -= v['principal'];
        c['interest'] -= v['interest'];
        c['available'] += v['principal'];
        final amt = v['principal'] + v['interest'];
        daily['collections'] += amt;
        daily['repayments']++;
        entries.insert(0, {
          ...m,
          ...detail,
          'label': c['name'],
          'amount': amt,
          'kind': 'REPAYMENT',
        });
      case 'entry':
        final purchase = v['kind'] == 'PURCHASE';
        final paid = v['kind'] == 'EXPENSE' || v['kind'] == 'SUPPLIER_PAYMENT';
        if (purchase) p!['stock'] += v['volume'];
        entries.insert(0, {
          ...m,
          'kind': v['kind'],
          'label': (v['label'] as String?)?.trim() ?? v['kind'],
          'amount': purchase || paid ? v['amount'] : 0,
          if (purchase) ...{'productId': p!['id'], 'volume': v['volume']},
          if (paid) 'method': v['method'] ?? 'CASH',
          if (customer) 'customerId': account['id'],
        });
      case 'open_shift':
        if (mine != null) throw StateError('Shift already open');
        shifts.insert(0, {...m, ...detail, 'status': 'OPEN'});
      case 'close_shift':
        for (final r in requests) {
          if (r['shiftId'] == v['id'] &&
              const {'PENDING', 'APPROVED'}.contains(r['status'])) {
            r['status'] = 'CANCELLED';
          }
        }
        int sum(String field) => bills
            .where(
              (b) =>
                  b['shiftId'] == v['id'] &&
                  (field != 'amount' || b['method'] == 'CASH'),
            )
            .fold<int>(0, (n, b) => n + (b[field] as int));
        final cash = entries
            .where((e) => e['shiftId'] == v['id'] && e['method'] == 'CASH')
            .fold<int>(
              0,
              (n, e) =>
                  n +
                  (e['kind'] == 'REPAYMENT' ? 1 : -1) * (e['amount'] as int),
            );
        mine!.addAll({
          'cash': v['cash'],
          'closing': v['closing'],
          'status': 'SUBMITTED',
          'expectedMeter': mine['opening'] + sum('volume'),
          'expectedCash': mine['float'] + sum('amount') + cash,
        });
      case 'verify_shift':
        shifts.firstWhere((s) => s['id'] == v['id'])['status'] = 'CLOSED';
      case 'price':
        p!['rate'] = v['rate'];
      case 'product':
        products.add({...m, ...detail});
      case 'customer':
        accounts.add({
          ...m,
          ...detail,
          'principal': 0,
          'interest': 0,
          'rateBps': 0,
          'dueDays': 30,
          'graceDays': 0,
        });
      case 'driver':
        drivers.add({...m, ...detail, 'active': true});
      case 'policy':
        managerLimit = v['limit'];
      case 'terms':
        accounts.firstWhere((c) => c['id'] == v['customerId']).addAll(detail);
      case 'toggle_driver':
        drivers.firstWhere((d) => d['id'] == v['id'])['active'] = v['active'];
        if (v['id'] == 'arjun' && v['active'] == false) _revoke('DRIVER');
      default:
        throw UnsupportedError(action);
    }
    return {'id': id};
  };
}
