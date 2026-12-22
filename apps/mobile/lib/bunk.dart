import 'dart:convert';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
typedef Endpoint = Future<Json> Function(String action, Json payload);
typedef ProofStore = Future<Uint8List?> Function(String path, Uint8List? jpeg);

List<Json> rows(Json data, String name) =>
    (data[name] as List? ?? const []).cast<Json>();

// Parse decimal text directly into paise or millilitres.
int? scaled(String input, {int digits = 2}) {
  final raw = input.trim();
  if (!RegExp(r'^\d{1,10}(?:\.\d+)?$').hasMatch(raw)) return null;
  final parts = raw.split('.');
  final fraction = parts.length == 2 ? parts[1] : '';
  if (fraction.length > digits) return null;
  return int.tryParse(parts.first + fraction.padRight(digits, '0'));
}

String decimal(int value, [int digits = 2]) {
  final str = value.abs().toString().padLeft(digits + 1, '0');
  final point = str.length - digits;
  return '${value < 0 ? '-' : ''}${str.substring(0, point)}.${str.substring(point)}';
}

String indian(int value, [int digits = 2]) {
  final parts = decimal(value.abs(), digits).split('.');
  final n = parts.first;
  var result = n.length > 3 ? n.substring(n.length - 3) : n;
  for (int end = n.length - 3; end > 0; end -= 2) {
    result = '${n.substring(end > 1 ? end - 2 : 0, end)},$result';
  }
  if (int.parse(parts.last) != 0) {
    final fraction = digits == 3
        ? parts.last.replaceFirst(RegExp(r'0+$'), '')
        : parts.last;
    result += '.$fraction';
  }
  return value < 0 ? '−$result' : result;
}

String money(dynamic value) => value is int ? '₹${indian(value)}' : '—';
String litres(dynamic value) => value is int ? '${indian(value, 3)} L' : '—';

/// Cash and digital posting have distinct server codes. Neither a failed
/// business check nor a stale balance should trigger an automatic payment.
enum RepaymentIssue implements Exception {
  invalid,
  nothingDue,
  principal,
  interest,
  overpayment;

  static RepaymentIssue? fromServer(String code) => switch (code) {
    'RPP_PRINCIPAL_EXCEEDS_DUE' => principal,
    'RPP_INTEREST_EXCEEDS_DUE' => interest,
    'RPP_NOTHING_DUE' => nothingDue,
    'BUNK_OVERPAYMENT' => overpayment,
    'RPP_INVALID_AMOUNT' ||
    'RPP_ALLOCATION_MISMATCH' ||
    'BUNK_INVALID_REPAYMENT' => invalid,
    _ => null,
  };

  static RepaymentIssue? check(Json account, Json payment) {
    final p = payment['principal'], i = payment['interest'];
    final dueP = account['principal'], dueI = account['interest'];
    if (p is! int ||
        i is! int ||
        p < 0 ||
        i < 0 ||
        p + i <= 0 ||
        dueP is! int ||
        dueI is! int) {
      return invalid;
    }
    if (dueP + dueI == 0) return nothingDue;
    if (p > dueP && i > dueI) return overpayment;
    if (p > dueP) return principal;
    if (i > dueI) return interest;
    return null;
  }

  String message(bool te, [Json? account]) {
    if (this == invalid) {
      return te
          ? 'అసలు లేదా వడ్డీకి సున్నా కంటే ఎక్కువ మొత్తం నమోదు చేయండి.'
          : 'Enter a positive amount for principal or interest.';
    }
    if (this == nothingDue) {
      return te
          ? 'ఈ ఖాతాలో బాకీ లేదు. చెల్లింపు నమోదు కాలేదు.'
          : 'Nothing is due on this account. No payment was recorded.';
    }
    if (account == null) {
      return te
          ? 'చెల్లింపు బాకీ కంటే ఎక్కువ. తాజా బాకీ కోసం మళ్లీ QR స్కాన్ చేయండి.'
          : 'Payment exceeds the outstanding balance. Scan the QR again to check the latest balance.';
    }
    final p = money(account['principal']), i = money(account['interest']);
    return switch (this) {
      principal =>
        te
            ? 'చెల్లింపు అసలు బాకీ కంటే ఎక్కువ. గరిష్ఠ అసలు $p.'
            : 'Payment exceeds the outstanding principal. Maximum principal $p.',
      interest =>
        te
            ? 'చెల్లింపు వడ్డీ బాకీ కంటే ఎక్కువ. గరిష్ఠ వడ్డీ $i.'
            : 'Payment exceeds the outstanding interest. Maximum interest $i.',
      _ =>
        te
            ? 'చెల్లింపు బాకీ కంటే ఎక్కువ. గరిష్ఠ అసలు $p, వడ్డీ $i.'
            : 'Payment exceeds the outstanding balance. Maximum principal $p and interest $i.',
    };
  }
}

/// Supplier totals are station-wide. Recent activity may contain only the
/// latest payment, with the corresponding purchase on an older page.
int supplierDue(List<Json> suppliers, String name) {
  final key = name.trim().toLowerCase();
  return suppliers
          .where((s) => (s['name'] as String).toLowerCase() == key)
          .firstOrNull?['due'] ??
      0;
}

int freeCapacity(Json product) =>
    (product['capacity'] ?? 10000000000) - product['stock'];

enum SupplierIssue implements Exception {
  overpayment,
  capacity;

  String message(bool te, int maximum) {
    if (this == capacity) {
      return te
          ? 'ట్యాంకులో ఖాళీ కంటే పరిమాణం ఎక్కువ. గరిష్ఠ పరిమాణం ${litres(maximum)}.'
          : 'Quantity exceeds the space left in this tank. Maximum ${litres(maximum)}.';
    }
    return te
        ? 'చెల్లింపు సరఫరాదారు బాకీ కంటే ఎక్కువ. గరిష్ఠ చెల్లింపు ${money(maximum)}.'
        : 'Payment exceeds the supplier balance. Maximum payment ${money(maximum)}.';
  }
}

int costOf(int ml, int rate) => (ml * rate + 500) ~/ 1000;
int volumeOf(int paise, int rate) => (paise * 1000 + rate ~/ 2) ~/ rate;

String localTime(dynamic stamp) {
  final time = DateTime.tryParse('$stamp')?.toLocal();
  if (time == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.day)}/${two(time.month)}/${time.year}  ${two(time.hour)}:${two(time.minute)}';
}

/// Only waiting requests expire. A fill already in progress can still be billed.
Duration? timeLeft(Json item, DateTime now) {
  if (item['status'] != 'PENDING' && item['status'] != 'APPROVED') {
    return null;
  }
  final expiry = DateTime.tryParse('${item['expires']}');
  return expiry?.difference(now) ?? Duration.zero;
}

bool isExpired(Json item, DateTime now) {
  final left = timeLeft(item, now);
  return item['status'] == 'EXPIRED' || left != null && left <= Duration.zero;
}

final _plateCharacters = RegExp(r'^[A-Za-z0-9]+(?:[ -]+[A-Za-z0-9]+)*$');
final _plateFormat = RegExp(
  r'^(?:[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$',
);

/// Syntax only. Keep the displayed separators for exact approval matching.
String? vehicleNumber(Object? input, {bool optional = false}) {
  if (input == null && optional) return '';
  if (input is! String) return null;
  final value = input.replaceAll(RegExp(r'^ +| +$'), '');
  if (value.isEmpty && optional) return '';
  if (value.length > 32 || !_plateCharacters.hasMatch(value)) return null;
  final plate = value.toUpperCase();
  final compact = plate.replaceAll(RegExp(r'[ -]'), '');
  return _plateFormat.hasMatch(compact) ? plate : null;
}

String vehicleHint(bool te) => te
    ? 'సరైన వాహన సంఖ్య నమోదు చేయండి. ఉదా. AP 16 AB 2486'
    : 'Enter a vehicle registration such as AP 16 AB 2486';

void checkVehicle(String action, Json args) {
  if (!const {'request', 'sale', 'preapprove', 'redeem'}.contains(action)) {
    return;
  }
  final optional = action == 'sale' && args['method'] != 'CREDIT';
  final plate = vehicleNumber(args['vehicle'], optional: optional);
  if (plate == null) throw const FormatException('BUNK_VEHICLE_INVALID');
  if (plate.isEmpty) {
    args.remove('vehicle');
  } else {
    args['vehicle'] = plate;
  }
}

String? advanceCode(String text) {
  final normalized = text.toUpperCase().replaceAll(RegExp(r'[ -]'), '');
  return RegExp(r'^[0-9A-F]{16}$').hasMatch(normalized) ? normalized : null;
}

int limitForAvailable(Json account, int target) =>
    target + (account['limit'] as int) - (account['available'] as int);

bool validDriverLimits(Json fields) =>
    ['transactionLimit', 'dailyLimit'].every((name) {
      final v = fields[name];
      return fields.containsKey(name) &&
          (v == null || v is int && v >= 0 && v <= 100000000000);
    });

bool canManage(String role) => {'OWNER', 'MANAGER'}.contains(role);
bool canBill(String role) => canManage(role) || role == 'ATTENDANT';
bool canPresent(String role) => role == 'CUSTOMER' || role == 'DRIVER';

String? stationPhone(String input) {
  final raw = input.trim().replaceAll(RegExp(r'[ ()-]'), '');
  if (RegExp(r'^\d{10}$').hasMatch(raw)) return '+91$raw';
  return RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(raw) ? raw : null;
}

class StationAccessChanged implements Exception {
  const StationAccessChanged();
}

String fuelName(String name, bool te) => te
    ? switch (name.trim().toUpperCase()) {
        'PETROL' || 'GASOLINE' => 'పెట్రోల్',
        'DIESEL' => 'డీజిల్',
        'PREMIUM PETROL' => 'ప్రీమియం పెట్రోల్',
        'PREMIUM DIESEL' => 'ప్రీమియం డీజిల్',
        _ => name,
      }
    : name;

String paymentName(String method, bool te) => te
    ? switch (method) {
        'CREDIT' => 'అరువు',
        'BANK' => 'బ్యాంక్',
        'CASH' => 'నగదు',
        'CARD' => 'కార్డు',
        _ => method,
      }
    : method;

/// Keep the original idempotency key through a network retry, even if the
/// first call timed out after committing. Never add client-supplied roles.
class BunkApi {
  BunkApi(
    this._endpoint, {
    this.userId,
    this.demo = false,
    this.notifications,
    this.statements,
    this.proofs,
  });
  final String? userId;
  final ProofStore? proofs;
  final bool demo;
  final Endpoint? notifications;
  final Future<Json> Function(Json)? statements;
  final Endpoint _endpoint;
  String? _station;
  int _scope = 0;
  void releaseStation() {
    _scope++;
    _station = null;
  }

  Future<Json> statementPage(
    String station,
    String account,
    String month,
    int offset,
  ) async {
    final generation = _scope;
    if (statements == null || _station != station || userId == null) {
      throw const StationAccessChanged();
    }
    final result = await statements!({
      'p_station': station,
      'p_account': account,
      'p_month': month,
      'p_offset': offset,
    });
    if (generation != _scope ||
        _station != station ||
        result['userId'] != userId ||
        result['stationId'] != station ||
        result['accountId'] != account) {
      throw const StationAccessChanged();
    }
    return result;
  }

  /// This read has no command key, grants no permissions and carries no ledger data.
  Future<void> checkAccess(String role) async {
    final station = _station;
    if (station == null || userId == null) throw const StationAccessChanged();
    final current = await _endpoint('access', {'stationId': station});
    if (current['stationId'] != station ||
        current['userId'] != userId ||
        current['role'] != role) {
      throw const StationAccessChanged();
    }
  }

  final _keys = <String, String>{};
  Future<Uint8List?> proof(
    String stationId,
    String entryId, [
    Uint8List? jpeg,
  ]) async {
    if (_station != stationId ||
        proofs == null ||
        ![
          stationId,
          entryId,
        ].every((v) => RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(v))) {
      throw StateError('Station unavailable');
    }
    if (jpeg != null &&
        (jpeg.length >= 400000 ||
            jpeg.length < 4 ||
            jpeg[0] != 255 ||
            jpeg[1] != 216)) {
      throw const FormatException('Invalid JPEG');
    }
    return proofs!('$stationId/$entryId.jpg', jpeg);
  }

  Future<Json> read({String? station, String? before}) async {
    final target = station ?? _station;
    final scope = _scope;
    final result = await _endpoint('state', {
      'stationId': ?target,
      'before': ?before,
    });
    if (scope != _scope ||
        result['stationId'] is! String ||
        (target != null && target != result['stationId']) ||
        (userId != null && result['userId'] != userId) ||
        result['role'] is! String ||
        !(canBill(result['role']) || canPresent(result['role']))) {
      throw const StationAccessChanged();
    }
    _station = result['stationId'];
    return result;
  }

  Future<Json> run(String action, Json payload) async {
    if (_station == null) throw StateError('No station selected');
    final scope = _scope;
    final args = {...payload, 'stationId': _station};
    checkVehicle(action, args);
    final fingerprint = jsonEncode([action, args]);
    if (action != 'lookup' && action != 'find_advance') {
      args['key'] = action == 'issue_qr'
          ? const Uuid().v4()
          : _keys.putIfAbsent(fingerprint, () => const Uuid().v4());
    }
    final res = await _endpoint(action, args);
    _keys.remove(fingerprint);
    if (scope != _scope) throw const StationAccessChanged();
    return res;
  }
}
