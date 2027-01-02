// test/state/native_wiring_test.dart
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/models/models.dart';
import 'package:vigil_app/services/barge_in_service.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/services/notification_speak_service.dart';
import 'package:vigil_app/services/tts_service.dart';
import 'package:vigil_app/state/app_state.dart';

class _RecordingTtsPlugin implements TtsPlugin {
  final List<String> spoken = [];
  int stopCalls = 0;

  @override
  Future<void> init() async {}

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<bool> isSpeaking() async => false;

  @override
  Future<List<Map<String, dynamic>>> getVoices() async => [];

  @override
  Future<bool> setVoice(String name) async => true;

  @override
  void setFinishedListener(void Function() listener) {}
}

class _TestLiveApi extends LiveApiClient {
  _TestLiveApi(this.feed) : super(Uri.parse('http://localhost:1'));
  final StreamController<FeedItem> feed;

  @override
  Future<bool> health() async => true;

  @override
  Stream<FeedItem> liveFeed() => feed.stream;

  @override
  Future<List<Message>> getMessages() async => [];

  @override
  Future<List<Alert>> getAlerts() async => [];

  @override
  Future<List<Connector>> getConnectors() async => [];

  @override
  void connectAlerts() {}

  @override
  void disconnectAlerts() {}
}

Future<void> _sendNative(String method, Object? arguments) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    'com.vigil/native',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native barge_in marks the BargeInService and stops TTS', () async {
    final plugin = _RecordingTtsPlugin();
    final state = AppState(MockApiClient(), tts: TTSService(plugin: plugin));
    await state.init();
    expect(state.bargeIn.decision, BargeInDecision.none);

    await _sendNative('barge_in', {'interrupted': true});
    await Future<void>.delayed(Duration.zero);

    expect(state.bargeIn.decision, BargeInDecision.interrupt);
    expect(plugin.stopCalls, greaterThan(0));
    state.dispose();
  });

  test('FR-VOICE-01 wake_result routes exactly one authorized final command', () async {
    final plugin = _RecordingTtsPlugin();
    final auth = AuthService('https://example.invalid');
    final state = AppState(MockApiClient(), auth: auth, tts: TTSService(plugin: plugin));
    auth.loginOffline();
    await state.init();
    const wake = {'text': 'Vigil, what is the status', 'partial': false, 'locked': false};
    await _sendNative('wake_result', {...wake, 'text': 'what is the status'});
    await _sendNative('wake_result', {...wake, 'locked': true});
    await _sendNative('wake_result', {...wake, 'partial': true});
    await Future<void>.delayed(Duration.zero);
    expect(plugin.spoken, isEmpty);

    await _sendNative('wake_result', wake);
    await Future<void>.delayed(Duration.zero);
    expect(plugin.spoken.single, contains('Vigil online'));
    state.dispose();
  });

  test('empty wake transcripts are ignored', () async {
    final plugin = _RecordingTtsPlugin();
    final state = AppState(MockApiClient(), tts: TTSService(plugin: plugin));
    await state.init();

    await _sendNative('wake_result', {'text': '', 'partial': false});
    await Future<void>.delayed(Duration.zero);

    expect(plugin.spoken, isEmpty);
    state.dispose();
  });

  test('high-priority live items announce an alert through the speak service',
      () async {
    final plugin = _RecordingTtsPlugin();
    final speak = NotificationSpeakService(TTSService(plugin: plugin));
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), tts: TTSService(plugin: plugin), speak: speak);
    await state.init();
    state.setSpeakNewMessages(true);

    feed.add(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      badge: 'amber',
      text: 'urgent client ping',
      source: Source.telegram,
    ));
    await Future<void>.delayed(Duration.zero);

    expect(
      plugin.spoken.any((s) => s.contains('Alert from telegram') && s.contains('urgent client ping')),
      isTrue,
    );
    state.dispose();
    await feed.close();
  });
}

