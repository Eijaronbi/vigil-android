import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/alerts_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('arms and fires an alert into the feed', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: AlertsScreen(state: state)));
    expect(find.text('alerts'), findsOneWidget);
    expect(find.text('${state.alerts.length} armed'), findsOneWidget);

    await tester.tap(find.textContaining('new alert'));
    await tester.pump();
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'midnight-news');
    await tester.ensureVisible(find.text('arm alert'));
    await tester.tap(find.text('arm alert'));
    await tester.pump();

    expect(state.alerts.length, greaterThan(0));

    await tester.dragUntilVisible(
        find.text('simulate alert'), find.byType(Scrollable).first,
        const Offset(0, 200));
    await tester.pump();
    await tester.tap(find.text('simulate alert'));
    await tester.pump();

    expect(state.feed.first.text, contains('UPDATE'));
    state.dispose();
  });
}

