// test/dashboard_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/models/models.dart';
import 'package:vigil_app/screens/dashboard_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('renders overview header, stat cards and live feed',
      (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    state.addFeedItem(
        FeedItem(ts: DateTime.now(), type: 'alert', text: 'Incoming alert'));
    await tester.pumpWidget(MaterialApp(home: DashboardScreen(state: state)));
    expect(find.text('overview'), findsOneWidget);
    expect(find.textContaining('SOURCES LIVE'), findsWidgets);
    expect(find.text('Incoming alert'), findsOneWidget);
    state.dispose();
  });
}

