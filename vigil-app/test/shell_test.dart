import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/shell_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/app_theme.dart';

void main() {
  testWidgets('shows FREE bandwidth login gate first', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: ShellScreen(state: state)));
    expect(find.text('FREE ACCESS'), findsWidgets);
    state.dispose();
  });

  testWidgets('shell mounts top nav and switches screens after login + permissions',
      (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: ShellScreen(state: state)));

    expect(find.text('[ proceed ]'), findsNothing);
    await tester.tap(find.text('Google'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('[ proceed ]'), 150);
    expect(find.text('[ proceed ]'), findsOneWidget);
    await tester.tap(find.text('[ proceed ]'));
    await tester.pumpAndSettle();

    const labels = [
      'Dashboard',
      'Connectors',
      'Alerts',
      'Messages',
      'Voice',
      'Settings',
    ];

    // The top nav renders the logo and all six bracketed links.
    expect(find.text('[ '), findsNWidgets(6));
    expect(find.text(' ]'), findsNWidgets(6));
    for (final label in labels) {
      expect(find.text(label), findsOneWidget);
    }

    // Dashboard is the default selection.
    expect(_linkColor(tester, 'Dashboard'), AppTheme.accent);

    // Tapping each link switches the selection without crashing.
    for (final label in labels) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(_linkColor(tester, label), AppTheme.accent);
      expect(find.text('Dashboard'), findsOneWidget);
    }

    state.dispose();
  });
}

Color? _linkColor(WidgetTester tester, String label) {
  final Text link = tester.widget(find.text(label));
  return link.style?.color;
}

