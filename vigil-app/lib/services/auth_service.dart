// lib/services/auth_service.dart
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AuthException implements Exception {
  AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AuthService {
  AuthService(this._base, {http.Client? client}) : _client = client ?? http.Client();
  final String _base;
  final http.Client _client;
  String? _token;

  static const _tokenKey = 'vigil.session.token';

  String? get token => _token;
  bool get isAuthenticated => _token != null;
  Map<String, String> get authHeaders =>
      _token == null ? {} : {'Authorization': 'Bearer $_token'};

  Uri _u(String p) => Uri.parse('$_base$p');

  /// Loads a token saved by an earlier run and checks it against the backend.
  /// A stale token is discarded so the app falls back to the free session.
  Future<bool> restoreSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = prefs.getString(_tokenKey);
      if (encoded == null) return false;
      // Legacy bare tokens have no trustworthy server binding. Require login.
      if (!encoded.startsWith('{')) {
        await prefs.remove(_tokenKey);
        return false;
      }
      final session = jsonDecode(encoded) as Map<String, dynamic>;
      if (session['server'] != _base) return false;
      final saved = session['token'] as String?;
      if (saved == null || saved.isEmpty || saved.startsWith('offline-')) {
        return false;
      }
      final res = await _client
          .get(_u('/api/auth/me'), headers: {'Authorization': 'Bearer $saved'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        await prefs.remove(_tokenKey);
        return false;
      }
      _token = saved;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> login(String email, String password) async =>
      _exchange('/api/auth/login', {'email': email, 'password': password});

  Future<void> register(String name, String email, String password) async =>
      _exchange('/api/auth/register', {'name': name, 'email': email, 'password': password});

  /// Takes a free local session: no account, no external sign-in. The backend
  /// answers with a normal Vigil token for the local operator account.
  Future<void> loginFree() => _exchange('/api/auth/free', {});

  /// Opens a session that lives only on this phone. Used when the server
  /// cannot be reached, so the device tools keep working.
  void loginOffline() {
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    _token = 'offline-$stamp';
  }

  /// True when the failure was a broken connection rather than a rejected
  /// request.
  static bool isConnectionProblem(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('socketexception') ||
        text.contains('connection refused') ||
        text.contains('connection closed') ||
        text.contains('connection reset') ||
        text.contains('failed host lookup') ||
        text.contains('network is unreachable') ||
        text.contains('timeoutexception') ||
        text.contains('handshakeexception') ||
        text.contains('clientexception');
  }

  /// Opens the operator space with the local admin password. The backend
  /// answers with an admin token that carries the larger share of the model
  /// pool.
  Future<void> loginAdmin(String password) =>
      _exchange('/api/auth/admin-login', {'password': password});

  /// The signed-in identity as the backend sees it.
  Map<String, dynamic>? identity;

  Future<void> refreshIdentity() async {
    final sessionToken = _token;
    if (sessionToken == null) return;
    try {
      final res = await _client
          .get(_u('/api/auth/me'), headers: authHeaders)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return;
      final body = jsonDecode(res.body);
      if (_token == sessionToken && body is Map) identity = body.cast<String, dynamic>();
    } catch (_) {}
  }

  Future<void> _exchange(String path, Map<String, dynamic> body) async {
    final res = await _client
        .post(_u(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      String msg = 'Auth failed (${res.statusCode})';
      try {
        final d = jsonDecode(res.body) as Map<String, dynamic>;
        if (d['detail'] != null) msg = d['detail'].toString();
      } catch (_) {}
      throw AuthException(msg);
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    _token = data['token'] as String?;
    if (_token == null) throw AuthException('No token returned');
    await _saveToken(_token!);
    final user = data['user'];
    if (user is Map) identity = user.cast<String, dynamic>();
    unawaited(refreshIdentity());
  }

  Future<void> _saveToken(String token) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, jsonEncode({'server': _base, 'token': token}));
    } catch (_) {}
  }

  Future<void> logout() async {
    _token = null;
    identity = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
    } catch (_) {}
  }
}

