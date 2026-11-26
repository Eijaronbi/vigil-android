// test/permission_onboarding_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/screens/permission_onboarding_screen.dart';

void main() {
  testWidgets('shows mic and notification requests', (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: PermissionOnboardingScreen(onComplete: () {})));
    expect(find.textContaining('Microphone'), findsWidgets);
    expect(find.textContaining('Notifications'), findsWidgets);
    await tester.scrollUntilVisible(find.textContaining('proceed'), 150);
    expect(find.textContaining('proceed'), findsOneWidget);
  });
}

