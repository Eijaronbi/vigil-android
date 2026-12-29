// test/capabilities_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/capabilities_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/app_theme.dart';

void main() {
  testWidgets('lists the real device probes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            backgroundColor: AppTheme.bg,
            body: CapabilitiesScreen(state: state))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 3));

    for (final label in [
      'Torch',
      'Microphone',
      'Notifications',
      'Notification access',
      'Accessibility',
      'Contacts',
      'Calling',
      'Battery',
      'Volume',
      'Media control',
      'Call state',
      'Clipboard',
      'App launcher',
      'Screen reading',
      'Command overlay',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '$label must be probed');
    }

    state.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
