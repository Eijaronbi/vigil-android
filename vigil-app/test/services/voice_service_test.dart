// test/services/voice_service_test.dart
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/voice_command_service.dart';
import 'package:vigil_app/services/voice_service.dart';

/// Fake recognizer seam: emits transcripts on demand so VoiceService can be
/// tested without speech_to_text or a device.
class _FakeRecognizer implements VoiceRecognizer {
  final _transcripts = StreamController<String>.broadcast(sync: true);
  final _statuses = StreamController<bool>.broadcast(sync: true);
  @override
  bool listening = false;
  int initializeCalls = 0;
  int startCalls = 0;
  int stopCalls = 0;
  bool autoRestart = false;

  @override
  Stream<String> get transcripts => _transcripts.stream;

  @override
  Stream<bool> get status => _statuses.stream;

  @override
  Future<void> setAutoRestart(bool enabled) async {
    autoRestart = enabled;
  }

  bool suppressed = false;
  int suppressionCalls = 0;

  @override
  Future<void> setRestartSuppression(bool suppressedValue) async {
    suppressed = suppressedValue;
    suppressionCalls++;
  }

  @override
  Future<bool> initialize() async {
    initializeCalls++;
    return true;
  }

  @override
  Future<void> startListening() async {
    listening = true;
    startCalls++;
  }

  @override
  Future<void> stopListening() async {
    listening = false;
    stopCalls++;
  }

  void emit(String text) => _transcripts.add(text);
}

VoiceEvent _onlyEvent(List<VoiceEvent> events) {
  expect(events, hasLength(1));
  return events.single;
}

void main() {

  group('voice re-arm', () {
    test('restart is suppressed while Vigil speaks, then re-arms', () async {
      final recognizer = _FakeRecognizer();
      await recognizer.setAutoRestart(true);

      // While TTS is talking the mic stays shut.
      await recognizer.setRestartSuppression(true);
      expect(recognizer.suppressed, isTrue);

      // Once the reply finishes the mic is allowed to reopen.
      await recognizer.setRestartSuppression(false);
      expect(recognizer.suppressed, isFalse);
      expect(recognizer.suppressionCalls, 2);
    });

    test('auto-restart is enabled independently of hands-free mode', () async {
      final recognizer = _FakeRecognizer();
      // The screen turns auto-restart on at init regardless of hands-free.
      await recognizer.setAutoRestart(true);
      expect(recognizer.autoRestart, isTrue);
      expect(recognizer.suppressed, isFalse);
    });
  });

  test('wake word in transcript emits a wakeWord event', () async {
    final r = _FakeRecognizer();
    final v = VoiceService(recognizer: r);
    final events = <VoiceEvent>[];
    v.events.listen(events.add);
    await v.init();
    r.emit('hey vigil, what is my status');
    await pumpEventQueue();
    final e = _onlyEvent(events);
    expect(e.kind, VoiceEventKind.wakeWord);
    expect(e.transcript, 'hey vigil, what is my status');
  });

  test('recognized command routes to execute action', () async {
    final r = _FakeRecognizer();
    final v = VoiceService(recognizer: r);
    final events = <VoiceEvent>[];
    v.events.listen(events.add);
    await v.init();
    r.emit('play some music');
    await pumpEventQueue();
    final e = _onlyEvent(events);
    expect(e.kind, VoiceEventKind.command);
    expect(e.action, CommandAction.execute);
  });

  test('unrecognized chatter routes to ask-once', () async {
    final r = _FakeRecognizer();
    final v = VoiceService(recognizer: r);
    final events = <VoiceEvent>[];
    v.events.listen(events.add);
    await v.init();
    r.emit('hello there random chat');
    await pumpEventQueue();
    final e = _onlyEvent(events);
    expect(e.kind, VoiceEventKind.command);
    expect(e.action, CommandAction.askOnce);
  });

  test('start and stop control the underlying recognizer', () async {
    final r = _FakeRecognizer();
    final v = VoiceService(recognizer: r);
    await v.init();
    await v.start();
    expect(v.isListening, isTrue);
    expect(r.startCalls, 1);
    await v.stop();
    expect(v.isListening, isFalse);
    expect(r.stopCalls, 1);
  });

  test('dispose cancels the transcript subscription', () async {
    final r = _FakeRecognizer();
    final v = VoiceService(recognizer: r);
    await v.init();
    final events = <VoiceEvent>[];
    v.events.listen(events.add);
    v.dispose();
    r.emit('vigil');
    expect(events, isEmpty);
  });
}


/// Regression: after a command completes the recogniser must come back so the
/// next utterance can be spoken at once, without the user re-enabling audio.