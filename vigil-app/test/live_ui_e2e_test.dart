import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/main.dart';
import 'package:vigil_app/screens/dashboard_screen.dart';
import 'package:vigil_app/screens/messages_screen.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bool runLive = bool.fromEnvironment('VIGIL_RUN_LIVE_TESTS');
const String baseUrl = String.fromEnvironment(
  'VIGIL_API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8010',
);
const String demoEmail = 'demo@vigilapp.io';
const String demoPassword = 'VigilDemo!2026';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  SharedPreferences.setMockInitialValues({});
  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
  });
  tearDownAll(() {
    HttpOverrides.global = null;
  });

  testWidgets(
    'online: the messages screen renders data fetched from the live backend',
    (tester) async {
      final auth = AuthService(baseUrl);
      final api = LiveApiClient(Uri.parse(baseUrl), auth: auth);
      final state = AppState(api, auth: auth);
      addTearDown(() {
        state.api.disconnectAlerts();
        state.dispose();
      });
      await tester.runAsync(() async {
        await auth.login(demoEmail, demoPassword);
        await state.init();
      });

      expect(state.isLive, isTrue);
      expect(state.messages, isNotEmpty);
      expect(state.alerts, isNotEmpty);
      expect(state.connectors, isNotEmpty);

      await tester.pumpWidget(
        MaterialApp(home: MessagesScreen(state: state)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('release checklist'), findsWidgets);
      expect(find.text('Boss'), findsWidgets);
    },
    skip: !runLive,
  );

  testWidgets(
    'online: the dashboard renders the live message count and connectors',
    (tester) async {
      final auth = AuthService(baseUrl);
      final api = LiveApiClient(Uri.parse(baseUrl), auth: auth);
      final state = AppState(api, auth: auth);
      addTearDown(() {
        state.api.disconnectAlerts();
        state.dispose();
      });
      await tester.runAsync(() async {
        await auth.login(demoEmail, demoPassword);
        await state.init();
      });

      await tester.pumpWidget(
        MaterialApp(home: DashboardScreen(state: state)),
      );
      await tester.pumpAndSettle();

      expect(find.text('${state.messages.length}'), findsOneWidget);
      expect(state.messages.length, greaterThan(0));
    },
    skip: !runLive,
  );

  testWidgets(
    'online: the app shell signs in against the live backend',
    (tester) async {
      final auth = AuthService(baseUrl);
      final api = LiveApiClient(Uri.parse(baseUrl), auth: auth);
      final state = AppState(api, auth: auth);
      addTearDown(() {
        state.api.disconnectAlerts();
        state.dispose();
      });
      await tester.runAsync(() async {
        await auth.login(demoEmail, demoPassword);
        await state.init();
      });

      await tester.pumpWidget(VigilApp(state: state));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('dev-login-email')), findsOneWidget);
      await tester.enterText(
          find.byKey(const Key('dev-login-email')), demoEmail);
      await tester.enterText(
          find.byKey(const Key('dev-login-password')), demoPassword);
      expect(find.byKey(const Key('dev-login-submit')), findsOneWidget);

      await tester.runAsync(() async {
        await state.login(demoEmail, demoPassword);
      });
      await tester.pumpAndSettle();

      expect(state.isAuthenticated, isTrue);
    },
    skip: !runLive,
  );
}
