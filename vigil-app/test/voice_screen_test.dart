// test/voice_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/screens/voice_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/api/mock_api_client.dart';

void main() {
  testWidgets('renders wake word presets and test voice', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: VoiceScreen(state: state)));
    expect(find.text('voice'), findsWidgets);
    expect(find.text('VIGIL'), findsWidgets);
    expect(find.text('Hey Vigil'), findsWidgets);
    expect(find.text('Jarvis'), findsWidgets);
    expect(find.text('Commander'), findsWidgets);
    expect(find.text('Dude'), findsWidgets);
    expect(find.text('Computer'), findsWidgets);
    expect(find.text('Boss'), findsWidgets);
    expect(find.text('Morning Star'), findsWidgets);
    expect(find.textContaining('test voice'), findsWidgets);
    expect(find.text('voice engine'), findsWidgets);
    // Dispose at end of body (not addTearDown): disposes MockApiClient's
    // periodic timer before the framework's invariant check runs.
    state.dispose();
  });
}

