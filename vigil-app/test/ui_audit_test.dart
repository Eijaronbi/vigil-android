// test/ui_audit_test.dart
//
// Layout audit: every screen is rendered at small phone sizes and checked for
// overflow, and the shell is checked for a bottom-anchored nav with bold
// labels that are all on screen.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/alerts_screen.dart';
import 'package:vigil_app/screens/capabilities_screen.dart';
import 'package:vigil_app/screens/connectors_screen.dart';
import 'package:vigil_app/screens/dashboard_screen.dart';
import 'package:vigil_app/screens/messages_screen.dart';
import 'package:vigil_app/screens/permission_onboarding_screen.dart';
import 'package:vigil_app/screens/settings_screen.dart';
import 'package:vigil_app/screens/shell_screen.dart';
import 'package:vigil_app/screens/voice_screen.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phoneSizes = [
  Size(320, 568),
  Size(360, 640),
  Size(411, 731),
];

/// Signs in without the network so the shell can be opened in a test.
/// Answers the sign-in exchange with a token so the app can move on.
class _StubAuthClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = jsonEncode({
      'token': 'vigil-test-token',
      'user': {'id': 1, 'name': 'Test User'},
    });
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<AppState> _readyState() async {
  final state = AppState(
    MockApiClient(),
    auth: AuthService('http://localhost', client: _StubAuthClient()),
  );
  await state.init();
  return state;
}

Future<void> _expectNoOverflow(WidgetTester tester) async {
  final error = tester.takeException();
  if (error != null) {
    fail('layout overflow: $error');
  }
}

void main() {
  SharedPreferences.setMockInitialValues({});
  group('screen layout audit', () {
    for (final size in _phoneSizes) {
      testWidgets('dashboard has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: DashboardScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('messages has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: MessagesScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('alerts has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: AlertsScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('voice has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: VoiceScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('settings has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: SettingsScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('connectors has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: ConnectorsScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('capabilities has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        final state = await _readyState();
        await tester.pumpWidget(MaterialApp(home: CapabilitiesScreen(state: state)));
        await tester.pump();
        await _expectNoOverflow(tester);
        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });

      testWidgets('permission onboarding has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(MaterialApp(
          home: PermissionOnboardingScreen(onComplete: () {}),
        ));
        await tester.pump();
        await _expectNoOverflow(tester);
        await tester.binding.setSurfaceSize(null);
      });
    }
  });

  group('bottom nav audit', () {
    const labels = ['Home', 'Links', 'Alerts', 'Chat', 'Voice', 'Settings'];

    Future<AppState> openShell(WidgetTester tester, Size size) async {
      await tester.binding.setSurfaceSize(size);
      final state = await _readyState();
      await tester.pumpWidget(MaterialApp(
          home: ShellScreen(state: state)));
      await tester.pumpAndSettle();
      final proceed = find.text('[ proceed ]');
      await tester.scrollUntilVisible(proceed, 120);
      await tester.ensureVisible(proceed);
      await tester.pumpAndSettle();
      await tester.tap(proceed, warnIfMissed: false);
      await tester.pumpAndSettle();
      return state;
    }

    for (final size in _phoneSizes) {
      testWidgets('nav sits at the bottom and stays bold at ${size.width.toInt()} wide',
          (tester) async {
        final state = await openShell(tester, size);

        for (final label in labels) {
          expect(find.text(label), findsOneWidget, reason: '$label missing');
          final text = tester.widget<Text>(find.text(label));
          expect(text.style?.fontWeight, FontWeight.bold,
              reason: '$label is not bold');
        }

        final navTop = tester.getTopLeft(find.text('Home')).dy;
        expect(navTop, greaterThan(size.height * 0.6),
            reason: 'nav is not anchored to the bottom');

        for (final label in labels) {
          final box = tester.getRect(find.text(label));
          expect(box.bottom, lessThanOrEqualTo(size.height),
              reason: '$label is cut off at the bottom');
          expect(box.left, greaterThanOrEqualTo(0),
              reason: '$label is cut off at the left');
          expect(box.right, lessThanOrEqualTo(size.width),
              reason: '$label is cut off at the right');
        }

        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });
    }

    testWidgets('every nav label is readable and coloured', (tester) async {
      final state = await openShell(tester, const Size(360, 640));
      for (final label in labels) {
        final text = tester.widget<Text>(find.text(label));
        expect(text.style?.color, isNotNull);
        expect(text.style?.color, isNot(AppTheme.text),
            reason: '$label should use the dim/accent nav colour');
      }
      state.dispose();
      await tester.binding.setSurfaceSize(null);
    });

    for (final size in _phoneSizes) {
      testWidgets(
          'every nav page opens clean at ${size.width.toInt()}x${size.height.toInt()}',
          (tester) async {
        final state = await openShell(tester, size);

        for (final label in labels) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();

          expect(find.text(label), findsWidgets,
              reason: '$label nav item vanished after opening');
          expect(tester.takeException(), isNull,
              reason: '$label page raised a layout error');

          final navTop = tester.getTopLeft(find.text('Home')).dy;
          expect(navTop, greaterThan(size.height * 0.6),
              reason: 'nav left the bottom after opening $label');

          for (final navLabel in labels) {
            final box = tester.getRect(find.text(navLabel));
            expect(box.bottom, lessThanOrEqualTo(size.height),
                reason: '$navLabel is cut off at the bottom on $label');
            expect(box.left, greaterThanOrEqualTo(0),
                reason: '$navLabel is cut off at the left on $label');
            expect(box.right, lessThanOrEqualTo(size.width),
                reason: '$navLabel is cut off at the right on $label');
          }
        }

        state.dispose();
        await tester.binding.setSurfaceSize(null);
      });
    }
  });
}
