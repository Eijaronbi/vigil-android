// test/services/auth_service_test.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/services/auth_service.dart';

import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('FR-AUTH: a server change never forwards a saved session', () async {
    final client = MockClient((req) async => http.Response(
        jsonEncode({'token': 'test-session', 'user': {'id': 1}}), 200));
    final first = AuthService('https://first.invalid', client: client);
    await first.loginFree();
    var requests = 0;
    final other = AuthService('https://other.invalid', client: MockClient((req) async {
      requests++;
      return http.Response('{}', 200);
    }));
    expect(await other.restoreSession(), isFalse);
    expect(requests, 0);
    expect(await first.restoreSession(), isTrue);
    await first.logout();
    expect(first.identity, isNull);
    expect(await first.restoreSession(), isFalse);
  });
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

