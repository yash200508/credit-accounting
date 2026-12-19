import 'dart:async';
import 'dart:io' show Platform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'bunk.dart';

/// Only public, platform-specific Firebase client options belong in the app.
class DevicePush {
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _sender = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const _project = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static bool get configured =>
      [_apiKey, _appId, _sender, _project].every((v) => v.isNotEmpty);
  static const _pref = 'bunkwise.push';
  StreamSubscription<String>? _tokens;
  StreamSubscription<RemoteMessage>? _foreground;
  String? _scope;
  bool _closed = false;

  Future<FirebaseMessaging> _client() async {
    if (!configured) throw StateError('Push not configured');
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: FirebaseOptions(
          apiKey: _apiKey,
          appId: _appId,
          messagingSenderId: _sender,
          projectId: _project,
          iosBundleId: Platform.isIOS ? 'in.bunkoffice.bunkMobile' : null,
        ),
      );
    }
    return FirebaseMessaging.instance;
  }

  Future<String> _token(FirebaseMessaging client) async {
    if (Platform.isIOS && await client.getAPNSToken() == null) {
      throw StateError('APNs token not ready');
    }
    // The shared FCM sender and SQL constraint accept registration tokens.
    // The installation-ID API requires a coordinated schema and sender migration.
    // ignore: deprecated_member_use
    final token = await client.getToken();
    if (token == null) throw StateError('Device token unavailable');
    return token;
  }

  Future<String> enable() async {
    final client = await _client();
    final permission = await client.requestPermission();
    if (permission.authorizationStatus != AuthorizationStatus.authorized) {
      throw StateError('Permission required');
    }
    return _token(client);
  }

  String _id(Json data) => "${data['userId']}:${data['stationId']}";
  Future<void> remember(Json data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pref, _id(data));
    _scope = null;
  }

  Future<void> restore(
    Json data,
    Endpoint? send,
    void Function() refresh,
  ) async {
    if (!configured ||
        send == null ||
        _closed ||
        data.isEmpty ||
        _scope == _id(data)) {
      return;
    }
    final scope = _id(data);
    _scope = scope;
    final station = data['stationId'];
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_pref) != scope || _closed) return;
      final state = await send('state', {'stationId': station});
      if (state['push'] != true) {
        await forget();
        return;
      }
      final client = await _client();
      Future<void> register(String token) async {
        if (_closed || _scope != scope || prefs.getString(_pref) != scope) {
          return;
        }
        try {
          await send('preferences', {'stationId': station, 'pushToken': token});
        } catch (_) {}
      }

      final token = await _token(client);
      if (_closed || _scope != scope) return;
      await _tokens?.cancel();
      await _foreground?.cancel();
      if (_closed) return;
      // Registration-token mode, see _token.
      // ignore: deprecated_member_use
      _tokens = client.onTokenRefresh.listen(register, onError: (_) {});
      _foreground = FirebaseMessaging.onMessage.listen((_) {
        if (!_closed && _scope == scope) refresh();
      });
      await register(token);
    } catch (_) {
      /* A failed notification refresh must not block billing. */
    }
  }

  Future<void> forget() async {
    if (!configured) return;
    _scope = null;
    await _tokens?.cancel();
    await _foreground?.cancel();
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_pref) != null) {
      await prefs.remove(_pref);
      // Registration-token mode, see _token.
      // ignore: deprecated_member_use
      await (await _client()).deleteToken();
    }
  }

  void dispose() {
    _closed = true;
    _tokens?.cancel();
    _foreground?.cancel();
  }
}
