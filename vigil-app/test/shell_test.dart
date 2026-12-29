import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'dart:io';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/shell_screen.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAuthClient extends http.BaseClient {
  final List<String> paths = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    paths.add(request.url.path);
    final body = jsonEncode({
      'token': 'vigil-test-token',
      'user': {'id': 1, 'name': 'Operator', 'auth_method': 'free'},
    });
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

class _OfflineAuthClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw const SocketException('Connection refused', address: null, port: 0);
  }
}

class _FailingAuthClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream.value(utf8.encode('{}')),
      500,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<AppState> _readyState() async {
  final state = AppState(
    MockApiClient(),
    auth: AuthService('http://localhost', client: _StubAuthClient()),
  );
  await state.init();
  return state;
}

Future<void> _passPermissions(WidgetTester tester) async {
  final proceed = find.text('[ proceed ]');
  await tester.scrollUntilVisible(proceed, 120);
  await tester.ensureVisible(proceed);
  await tester.pumpAndSettle();
  await tester.tap(proceed, warnIfMissed: false);
  await tester.pumpAndSettle();
}

void main() {
  SharedPreferences.setMockInitialValues({});
  testWidgets('opens on free access and needs no account', (tester) async {
    final state = await _readyState();
    await tester.pumpWidget(
      MaterialApp(home: ShellScreen(state: state)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('free-start')), findsNothing);
    expect(find.text('FREE ACCESS'), findsNothing);
    expect(find.text('PERMISSIONS'), findsOneWidget);

    state.dispose();
  });

  testWidgets('free access fails softly when the backend is unreachable',
      (tester) async {
    final auth = AuthService('http://localhost', client: _FailingAuthClient());
    final state = AppState(MockApiClient(), auth: auth);
    await state.init();
    await tester.pumpWidget(
      MaterialApp(home: ShellScreen(state: state)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('free-error')), findsOneWidget);
    expect(find.byKey(const Key('free-start')), findsOneWidget);

    state.dispose();
  });

  testWidgets('the app opens offline when the server refuses the connection',
      (tester) async {
    final auth = AuthService('http://localhost', client: _OfflineAuthClient());
    final state = AppState(MockApiClient(), auth: auth);
    await state.init();
    await tester.pumpWidget(
      MaterialApp(home: ShellScreen(state: state)),
    );
    await tester.pumpAndSettle();

    expect(state.offlineMode, isTrue);
    expect(find.byKey(const Key('free-error')), findsNothing);
    expect(find.byKey(const Key('free-start')), findsNothing);
    expect(find.text('PERMISSIONS'), findsOneWidget);

    state.dispose();
  });

  testWidgets('the free gate asks for no account and keeps the retry',
      (tester) async {
    final auth = AuthService('http://localhost', client: _FailingAuthClient());
    final state = AppState(MockApiClient(), auth: auth);
    await state.init();
    await tester.pumpWidget(
      MaterialApp(home: ShellScreen(state: state)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('free-start')), findsOneWidget);
    expect(find.textContaining('needs no account'), findsOneWidget);
    expect(find.textContaining('operator space is in'), findsOneWidget);

    state.dispose();
  });

  testWidgets('shell mounts the bottom nav and switches screens after free access + permissions',
      (tester) async {
    final state = await _readyState();
    await tester.pumpWidget(
      MaterialApp(home: ShellScreen(state: state)),
    );
    await tester.pumpAndSettle();

    await _passPermissions(tester);

    const labels = [
      'Home',
      'Links',
      'Alerts',
      'Chat',
      'Voice',
      'Settings',
    ];

    expect(find.text('[ '), findsNothing);
    expect(find.text(' ]'), findsNothing);
    for (final label in labels) {
      expect(find.text(label), findsOneWidget);
    }

    expect(_linkColor(tester, 'Home'), AppTheme.accent);

    for (final label in labels) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(_linkColor(tester, label), AppTheme.accent);
      expect(find.text(label), findsOneWidget);
    }

    state.dispose();
  });
}

Color? _linkColor(WidgetTester tester, String label) {
  final Text link = tester.widget(find.text(label));
  return link.style?.color;
}
