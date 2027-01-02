// test/permission_onboarding_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/screens/permission_onboarding_screen.dart';

void main() {
  testWidgets('grant semantics target the button and not the entire row', (tester) async {
    final semantics = tester.ensureSemantics();
    const channel = MethodChannel('com.vigil/permissions');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final requested = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      requested.add(call.arguments['kind'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(home: PermissionOnboardingScreen(onComplete: () {})));
    await tester.pumpAndSettle();
    final button = find.bySemanticsLabel('Grant Microphone');
    expect(button, findsOneWidget);
    expect(tester.getSemantics(button).rect.width, lessThan(140));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(requested, ['microphone']);
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });
  testWidgets('shows mic and notification requests', (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: PermissionOnboardingScreen(onComplete: () {})));
    expect(find.textContaining('Microphone'), findsWidgets);
    expect(find.textContaining('Notifications'), findsWidgets);
    await tester.scrollUntilVisible(find.textContaining('proceed'), 150);
    expect(find.textContaining('proceed'), findsOneWidget);
  });
}

