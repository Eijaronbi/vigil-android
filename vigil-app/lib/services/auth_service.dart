// lib/services/auth_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;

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

  String? get token => _token;
  bool get isAuthenticated => _token != null;
  Map<String, String> get authHeaders =>
      _token == null ? {} : {'Authorization': 'Bearer $_token'};

  Uri _u(String p) => Uri.parse('$_base$p');

  Future<void> login(String email, String password) async =>
      _exchange('/api/auth/login', {'email': email, 'password': password});

  Future<void> register(String name, String email, String password) async =>
      _exchange('/api/auth/register', {'name': name, 'email': email, 'password': password});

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
  }

  void logout() => _token = null;
}

