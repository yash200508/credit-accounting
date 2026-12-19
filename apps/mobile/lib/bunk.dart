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

int costOf(int ml, int rate) => (ml * rate + 500) ~/ 1000;
int volumeOf(int paise, int rate) => (paise * 1000 + rate ~/ 2) ~/ rate;

String localTime(dynamic stamp) {
  final time = DateTime.tryParse('$stamp')?.toLocal();
  if (time == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.day)}/${two(time.month)}/${time.year}  ${two(time.hour)}:${two(time.minute)}';
}

bool isExpired(Json item, DateTime now) {
  final expiry = DateTime.tryParse('${item['expires']}');
  return {'PENDING', 'APPROVED'}.contains(item['status']) &&
      (expiry == null || !expiry.isAfter(now));
}

bool canManage(String role) => {'OWNER', 'MANAGER'}.contains(role);
bool canBill(String role) => canManage(role) || role == 'ATTENDANT';
bool canPresent(String role) => role == 'CUSTOMER' || role == 'DRIVER';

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
  BunkApi(this._endpoint, {this.demo = false, this.notifications, this.proofs});
  final ProofStore? proofs;
  final bool demo;
  final Endpoint? notifications;
  final Endpoint _endpoint;
  String? _station;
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
    final result = await _endpoint('state', {
      if (station != null || _station != null) 'stationId': station ?? _station,
      'before': ?before,
    });
    if (result['stationId'] is! String ||
        !(canBill(result['role']) || canPresent(result['role']))) {
      throw const FormatException('No station access');
    }
    _station = result['stationId'];
    return result;
  }

  Future<Json> run(String action, Json payload) async {
    if (_station == null) throw StateError('No station selected');
    final args = {...payload, 'stationId': _station};
    final fingerprint = jsonEncode([action, args]);
    if (action != 'lookup') {
      args['key'] = action == 'issue_qr'
          ? const Uuid().v4()
          : _keys.putIfAbsent(fingerprint, () => const Uuid().v4());
    }
    final res = await _endpoint(action, args);
    _keys.remove(fingerprint);
    return res;
  }
}
