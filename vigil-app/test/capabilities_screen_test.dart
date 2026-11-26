// test/capabilities_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/capabilities_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/app_theme.dart';

void main() {
  testWidgets('lists assistant capabilities', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    // Scaffold provides the Material ancestor Card/ListTile need in the
    // standalone test; the shell wraps screen bodies in a Scaffold too.
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            backgroundColor: AppTheme.bg,
            body: CapabilitiesScreen(state: state))));
    expect(find.text('Media control'), findsOneWidget);
    expect(find.text('Locked-screen replies'), findsOneWidget);
    expect(find.text('Android-only preview'), findsOneWidget);
    // Dispose at end of body (not addTearDown): disposes MockApiClient's
    // periodic timer before the framework's invariant check runs.
    state.dispose();
  });
}

