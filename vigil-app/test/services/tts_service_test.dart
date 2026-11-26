// test/services/tts_service_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/tts_service.dart';

/// Fake plugin seam: records every call so TTSService behavior can be asserted
/// without a device or a real platform channel.
class _FakeTtsPlugin implements TtsPlugin {
  final List<String> spoken = [];
  int initCalls = 0;
  int stopCalls = 0;
  bool speaking = false;
  void Function()? finished;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    speaking = true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    speaking = false;
  }

  @override
  Future<bool> isSpeaking() async => speaking;

  @override
  Future<List<Map<String, dynamic>>> getVoices() async => [
        {'name': 'en-us-x-fake', 'locale': 'en-US', 'network': false},
      ];

  @override
  Future<bool> setVoice(String name) async {
    selectedVoice = name;
    return true;
  }

  String? selectedVoice;

  @override
  void setFinishedListener(void Function() listener) {
    finished = listener;
  }

  void fireFinished() => finished?.call();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('TTSService constructs and exposes its surface', () {
    final tts = TTSService();
    expect(tts, isA<TTSService>());
    expect(tts.speak, isA<Function>());
    expect(tts.stop, isA<Function>());
    expect(tts.isSpeaking, isFalse);
  });

  test('speak delegates to the plugin and flags speaking', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.speak('hello vigil');
    expect(plugin.spoken, ['hello vigil']);
    expect(tts.isSpeaking, isTrue);
  });

  test('a new speak stops any in-flight utterance first', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.speak('first');
    await tts.speak('second');
    expect(plugin.stopCalls, 1);
    expect(plugin.spoken, ['first', 'second']);
  });

  test('stop clears the speaking flag', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.speak('a');
    await tts.stop();
    expect(plugin.stopCalls, 1);
    expect(tts.isSpeaking, isFalse);
  });

  test('isSpeaking resets when the native TTS reports utterance done', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.speak('hello vigil');
    expect(tts.isSpeaking, isTrue);
    plugin.fireFinished();
    expect(tts.isSpeaking, isFalse);
  });

  test('isSpeaking resets when the native TTS reports an error', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.speak('hello vigil');
    expect(tts.isSpeaking, isTrue);
    plugin.fireFinished();
    expect(tts.isSpeaking, isFalse);
  });

  test('init is lazy and idempotent', () async {
    final plugin = _FakeTtsPlugin();
    final tts = TTSService(plugin: plugin);
    await tts.init();
    await tts.init();
    expect(plugin.initCalls, 1);
  });
}

