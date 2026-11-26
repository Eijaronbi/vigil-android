import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/models/models.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/services/tts_service.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/state/settings_store.dart';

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

FeedItem _wsItem(String text) => FeedItem(
    ts: DateTime.now(), type: 'alert', text: text, source: Source.telegram);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('init loads seed data from mock client and isLive=false', () async {
    final s = AppState(MockApiClient());
    await s.init();
    expect(s.isLive, isFalse);
    expect(s.messages.length, 7);
    expect(s.alerts.length, 2);
    expect(s.connectors.length, 9);
  });

  test('modeName reflects chosen client', () {
    expect(AppState(MockApiClient()).modeName, 'mock');
  });

  test('resolve from url builds live and loads stats without auth headers',
      () async {
    final api = LiveApiClient(Uri.parse('http://localhost:1')); // unreachable
    final state = AppState(api);
    await state.init();
    expect(state.modeName, 'live');
    expect(state.messages, isEmpty); // no server -> no data
    state.dispose();
  });

  test('setLiveEnabled persists the live preference', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    final state = AppState(MockApiClient(), settings: store);
    await state.init(settings: store);
    expect(state.liveEnabled, isTrue);
    await state.setLiveEnabled(false);
    expect(state.liveEnabled, isFalse);
    expect(store.isLivePreference, isFalse);
  });

  test('login authenticates and logout clears the session', () async {
    final client = MockClient(
        (req) async => http.Response(jsonEncode({'token': 'tkn'}), 200));
    final auth = AuthService('http://x:8002', client: client);
    final state = AppState(MockApiClient(), auth: auth);
    await state.init(auth: auth);
    expect(state.isAuthenticated, isFalse);
    await state.login('a@b.c', 'pw');
    expect(state.isAuthenticated, isTrue);
    state.logout();
    expect(state.isAuthenticated, isFalse);
  });

  test('init with live preference off does not subscribe the live feed',
      () async {
    SharedPreferences.setMockInitialValues({'vigil.live': false});
    final store = SettingsStore();
    await store.load();
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), settings: store);
    await state.init(settings: store);
    expect(state.liveEnabled, isFalse);
    feed.add(_wsItem('off-pref item'));
    expect(state.messages, isEmpty);
    expect(state.feed, isEmpty);
    state.dispose();
  });

  test('toggling live on repeatedly does not duplicate the live subscription',
      () async {
    SharedPreferences.setMockInitialValues({'vigil.live': true});
    final store = SettingsStore();
    await store.load();
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), settings: store);
    await state.init(settings: store);
    expect(state.liveEnabled, isTrue);
    await state.setLiveEnabled(false);
    await state.setLiveEnabled(true);
    await state.setLiveEnabled(true);
    feed.add(_wsItem('single'));
    expect(state.messages, hasLength(1));
    expect(state.feed, hasLength(1));
    state.dispose();
  });

  test('logout cancels the live feed so ws items do not merge after logout',
      () async {
    SharedPreferences.setMockInitialValues({'vigil.live': true});
    final store = SettingsStore();
    await store.load();
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), settings: store);
    await state.init(settings: store);
    feed.add(_wsItem('pre-logout'));
    expect(state.messages, hasLength(1));
    state.logout();
    feed.add(_wsItem('post-logout'));
    expect(state.messages, isEmpty);
    expect(state.feed, isEmpty);
    state.dispose();
  });

  test('speaks new live messages when speak-new-messages is enabled', () async {
    SharedPreferences.setMockInitialValues({'vigil.live': true});
    final store = SettingsStore();
    await store.load();
    final plugin = _RecordingTtsPlugin();
    final tts = TTSService(plugin: plugin);
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), settings: store, tts: tts);
    await state.init(settings: store);
    state.setSpeakNewMessages(true);
    feed.add(_wsItem('urgent update'));
    await pumpEventQueue();
    expect(plugin.spoken, isNotEmpty);
    expect(plugin.spoken.first, contains('urgent update'));
    state.dispose();
  });

  test('does not speak live messages when speak-new-messages is disabled',
      () async {
    SharedPreferences.setMockInitialValues({'vigil.live': true});
    final store = SettingsStore();
    await store.load();
    final plugin = _RecordingTtsPlugin();
    final tts = TTSService(plugin: plugin);
    final feed = StreamController<FeedItem>.broadcast(sync: true);
    final state = AppState(_TestLiveApi(feed), settings: store, tts: tts);
    await state.init(settings: store);
    feed.add(_wsItem('quiet item'));
    await pumpEventQueue();
    expect(plugin.spoken, isEmpty);
    state.dispose();
  });

  test('handleVoiceCommand status returns and speaks a status line', () async {
    final plugin = _RecordingTtsPlugin();
    final state = AppState(MockApiClient(), tts: TTSService(plugin: plugin));
    await state.init();
    final res = await state.handleVoiceCommand('what is the status');
    expect(res, isNotNull);
    expect(res, contains('Vigil online'));
    expect(plugin.spoken, contains(res));
    state.dispose();
  });

  test('handleVoiceCommand logout clears the session', () async {
    final client = MockClient(
        (req) async => http.Response(jsonEncode({'token': 'tkn'}), 200));
    final auth = AuthService('http://x:8002', client: client);
    final state = AppState(MockApiClient(), auth: auth);
    await state.init(auth: auth);
    await state.login('a@b.c', 'pw');
    expect(state.isAuthenticated, isTrue);
    final res = await state.handleVoiceCommand('please logout');
    expect(res, 'Logged out.');
    expect(state.isAuthenticated, isFalse);
    state.dispose();
  });

  test('handleVoiceCommand mute and resume toggle live', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    final state = AppState(MockApiClient(),
        settings: store, tts: TTSService(plugin: _RecordingTtsPlugin()));
    await state.init(settings: store);
    await state.handleVoiceCommand('mute the live feed');
    expect(state.liveEnabled, isFalse);
    await state.handleVoiceCommand('resume live');
    expect(state.liveEnabled, isTrue);
    state.dispose();
  });

  test('unrecognized voice command returns null', () async {
    final state = AppState(MockApiClient());
    await state.init();
    expect(await state.handleVoiceCommand('hello random chatter'), isNull);
    state.dispose();
  });
}

