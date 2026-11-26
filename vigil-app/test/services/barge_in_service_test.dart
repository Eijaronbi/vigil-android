// test/services/barge_in_service_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/barge_in_service.dart';
import 'package:vigil_app/services/voice_command_service.dart';

void main() {
  test('single low-level frame does not barge in', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.9, ttsRefRms: 0.9, frameMs: 100);
    expect(b.decision, BargeInDecision.none);
  });

  test('loud user above TTS, sustained long enough, barges in', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.7, ttsRefRms: 0.1, frameMs: 260);
    expect(b.decision, BargeInDecision.interrupt);
  });

  test('soft user under TTS does not stop Vigil', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.05, ttsRefRms: 0.5, frameMs: 260);
    expect(b.decision, BargeInDecision.none);
  });

  test('command text routes to execute; unrecognized routes to ask-once', () {
    final v = VoiceCommandService();
    expect(v.handle('play some music'), CommandAction.execute);
    expect(v.handle('hello there random chat'), CommandAction.askOnce);
  });
}

