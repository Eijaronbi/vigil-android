// test/connectors_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/connectors_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('lists every connector on its own card', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: ConnectorsScreen(state: state)));
    await tester.pumpAndSettle();

    expect(find.text('connectors'), findsOneWidget);
    expect(find.text('channels'), findsOneWidget);
    expect(find.text('agents & integrations'), findsOneWidget);
    expect(find.text('agents & integrations'), findsOneWidget);
    expect(find.text('Interactive mode'), findsOneWidget);

    for (final name in [
      'Telegram',
      'WhatsApp',
      'Gmail',
      'Instagram',
      'Facebook',
      'RSS',
      'Discord',
      'Slack',
      'X / Twitter',
      'Claude Code',
      'Codex',
      'n8n',
    ]) {
      expect(find.text(name), findsOneWidget, reason: '$name must be listed');
    }

    expect(find.text('https://t.me/Vigil_watch_bot'), findsOneWidget);
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('[ watch ]'), findsOneWidget);

    state.dispose();
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('opens the connect wizard of one connector', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: ConnectorsScreen(state: state)));
    await tester.pumpAndSettle();

    final telegram = find.text('Telegram');
    await tester.scrollUntilVisible(telegram, 200);
    await tester.ensureVisible(telegram);
    await tester.pumpAndSettle();

    final watch = find.text('[ watch ]').first;
    await tester.tap(watch);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Watch a group or person'), findsOneWidget);
    expect(find.text('Connect bot token'), findsOneWidget);
    expect(find.text('GROUP, CHANNEL OR PERSON'), findsOneWidget);
    expect(find.textContaining('Add @Vigil_watch_bot'), findsWidgets);

    await tester.tap(find.text('cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('GROUP, CHANNEL OR PERSON'), findsNothing);

    state.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
