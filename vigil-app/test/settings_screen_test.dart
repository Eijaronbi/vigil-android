// test/settings_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/settings_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/state/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows settings header, live mode, server url and mode',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    final state = AppState(MockApiClient(), settings: store);
    await state.init(settings: store);
    // SettingsScreen supplies its own Material background, so no Scaffold
    // wrapper is needed in the standalone test.
    await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(state: state, store: store)));
    expect(find.text('settings'), findsOneWidget);
    expect(find.text('Live mode'), findsOneWidget);
    expect(find.textContaining('http'), findsOneWidget);
    expect(find.textContaining('MOCK'), findsOneWidget);
    // Dispose at end of body (not addTearDown): disposes MockApiClient's
    // periodic timer before the framework's invariant check runs.
    state.dispose();
  });

  testWidgets('shows persisted server url from store', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'vigil.base_url': 'http://192.168.1.10:8002'});
    final store = SettingsStore();
    await store.load();
    final state = AppState(MockApiClient(), settings: store);
    await state.init(settings: store);
    await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(state: state, store: store)));
    expect(find.text('http://192.168.1.10:8002'), findsOneWidget);
    state.dispose();
  });

  testWidgets('editing url and toggling live persist to store', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    final state = AppState(MockApiClient(), settings: store);
    await state.init(settings: store);
    await tester.pumpWidget(
        MaterialApp(home: SettingsScreen(state: state, store: store)));
    await tester.enterText(
        find.byType(TextField).first, 'http://10.0.0.5:8002');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(store.getBaseUrl(), 'http://10.0.0.5:8002');
    expect(state.liveEnabled, isTrue);
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey('live-mode-toggle')),
      matching: find.byType(Switch),
    ));
    await tester.pump();
    expect(store.isLivePreference, isFalse);
    state.dispose();
  });
}

