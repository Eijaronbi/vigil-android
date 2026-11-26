// test/services/auth_service_test.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/services/auth_service.dart';

void main() {
  test('login stores a bearer token', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/api/auth/login') {
        return http.Response(jsonEncode({'token': 'the-token', 'user': {'id': 1}}), 200);
      }
      expect(req.headers['Authorization'], 'Bearer the-token');
      return http.Response(jsonEncode({'ok': true}), 200);
    });
    final auth = AuthService('http://x:8002', client: client);
    await auth.login('a@b.c', 'password');
    expect(auth.isAuthenticated, true);
    expect(auth.authHeaders['Authorization'], 'Bearer the-token');

    final followUp = await client.post(
      Uri.parse('http://x:8002/api/me'),
      headers: auth.authHeaders,
      body: '{}',
    );
    expect(followUp.statusCode, 200);
  });

  test('login failure throws AuthException', () async {
    final client = MockClient((req) async =>
        http.Response(jsonEncode({'detail': 'bad creds'}), 401));
    final auth = AuthService('http://x:8002', client: client);
    expect(() => auth.login('a@b.c', 'bad'), throwsA(isA<AuthException>()));
  });
}

