// test/connectors_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/connectors_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('shows 9 connectors and opens the connect wizard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: ConnectorsScreen(state: state)));

    expect(find.text('connectors'), findsOneWidget);
    for (final name in [
      'Telegram',
      'WhatsApp',
      'Gmail',
      'Instagram',
      'Facebook',
      'RSS',
      'Discord',
      'Slack',
      'X / Web',
    ]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('[ connect ]'), findsNWidgets(6));
    expect(find.text('[ connected ]'), findsNWidgets(3));

    await tester.tap(find.text('[ connect ]').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('connect gmail'), findsOneWidget);
    expect(find.text('save'), findsOneWidget);

    await tester.tap(find.text('cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('save'), findsNothing);

    state.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}

