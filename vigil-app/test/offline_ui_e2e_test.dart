import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/dashboard_screen.dart';
import 'package:vigil_app/screens/messages_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('offline: the app falls back to mock data and still renders',
      (tester) async {
    final dead = LiveApiClient(
      Uri.parse('http://127.0.0.1:9'),
      pollInterval: const Duration(seconds: 30),
    );
    final state = AppState.withLive(dead, fallback: () => MockApiClient());
    addTearDown(() {
      state.api.disconnectAlerts();
      state.dispose();
    });
    await state.init();

    expect(state.isLive, isFalse);
    expect(state.modeName, 'mock');
    expect(state.messages, isNotEmpty,
        reason: 'offline mode must still show content, not an empty app');

    await tester.pumpWidget(
      MaterialApp(home: MessagesScreen(state: state)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MessagesScreen), findsOneWidget);
  });

  testWidgets('offline: the dashboard renders the fallback dataset',
      (tester) async {
    final dead = LiveApiClient(
      Uri.parse('http://127.0.0.1:9'),
      pollInterval: const Duration(seconds: 30),
    );
    final state = AppState.withLive(dead, fallback: () => MockApiClient());
    addTearDown(() {
      state.api.disconnectAlerts();
      state.dispose();
    });
    await state.init();

    await tester.pumpWidget(
      MaterialApp(home: DashboardScreen(state: state)),
    );
    await tester.pumpAndSettle();

    expect(find.text('${state.messages.length}'), findsOneWidget);
    expect(state.messages.length, greaterThan(0));
  });
}
