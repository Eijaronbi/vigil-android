import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/messages_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/terminal_widgets.dart';

void main() {
  testWidgets('shows all messages and filters by severity chips',
      (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: MessagesScreen(state: state)));

    expect(find.text('messages'), findsOneWidget);
    expect(find.widgetWithText(TermChip, 'all'), findsOneWidget);
    expect(find.widgetWithText(TermChip, 'high'), findsOneWidget);
    expect(find.widgetWithText(TermChip, 'medium'), findsOneWidget);
    expect(find.widgetWithText(TermChip, 'low'), findsOneWidget);

    expect(find.text('7 messages'), findsOneWidget);
    expect(find.text('@priya'), findsOneWidget);

    await tester.tap(find.widgetWithText(TermChip, 'high'));
    await tester.pump();

    expect(find.text('2 messages'), findsOneWidget);
    expect(find.text('@priya'), findsOneWidget);
    expect(find.text('good morning everyone'), findsNothing);

    state.dispose();
  });
}

