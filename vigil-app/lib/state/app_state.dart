import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/barge_in_service.dart';
import '../services/native_event_bus.dart';
import '../services/notification_speak_service.dart';
import '../services/tts_service.dart';
import 'settings_store.dart';

class AppState extends ChangeNotifier {
  AppState(this.api,
      {AuthService? auth,
      SettingsStore? settings,
      TTSService? tts,
      NotificationSpeakService? speak,
      ApiClient Function()? fallback})
      : _auth = auth,
        _settings = settings,
        _tts = tts,
        _speak = speak,
        _fallback = fallback;

  factory AppState.resolve(Uri baseUrl) => AppState(LiveApiClient(baseUrl));

  factory AppState.configuredApi(LiveApiClient api,
      {AuthService? auth, SettingsStore? settings}) {
    return AppState(api, auth: auth, settings: settings);
  }

  factory AppState.withLive(ApiClient live,
      {ApiClient Function()? fallback, NotificationSpeakService? speak}) {
    return AppState(live, fallback: fallback, speak: speak);
  }

  ApiClient api;
  final ApiClient Function()? _fallback;
  AuthService? _auth;
  SettingsStore? _settings;
  TTSService? _tts;
  NotificationSpeakService? _speak;
  final BargeInService bargeIn = BargeInService();
  StreamSubscription<FeedItem>? _liveSub;
  StreamSubscription<NativeEvent>? _wakeSub;
  StreamSubscription<NativeEvent>? _bargeSub;

  List<Message> messages = [];
  List<Alert> alerts = [];
  List<Connector> connectors = [];
  List<FeedItem> feed = [];
  bool _isLive = false;
  bool _liveEnabled = true;
  bool _speakNewMessages = false;

  bool get isLive => _isLive;
  bool get liveEnabled => _liveEnabled;
  bool get isAuthenticated => _auth?.isAuthenticated ?? false;
  String get modeName => api.modeName();
  bool get speakNewMessages => _speakNewMessages;

  void setSpeakNewMessages(bool value) {
    if (_speakNewMessages == value) return;
    _speakNewMessages = value;
    notifyListeners();
  }

  Future<void> speakMessage(Message message) async {
    final tts = _tts;
    if (tts == null) return;
    final sender =
        message.senderName.isEmpty ? 'unknown sender' : message.senderName;
    await tts.speak('New message from $sender. ${message.text}');
  }

  Future<void> init({AuthService? auth, SettingsStore? settings}) async {
    if (auth != null) _auth = auth;
    if (settings != null) _settings = settings;
    _liveEnabled = _settings?.isLivePreference ?? true;
    final reachable = await api.health();
    if (!reachable && _fallback != null) {
      api = _fallback!();
      _isLive = false;
    } else {
      _isLive = api.modeName() == 'live' && reachable;
    }
    messages = await _safe(api.getMessages);
    alerts = await _safe(api.getAlerts);
    connectors = await _safe(api.getConnectors);
    api.alertsFeed().listen(addFeedItem);
    api.connectAlerts();
    _subscribeLive();
    _wireNative();
    notifyListeners();
  }

  /// Subscribes the Dart layer to native events pushed by VigilVoicePlugin:
  /// wake transcripts route into voice-command handling; barge-in stops TTS and
  /// marks the BargeInService decision.
  void _wireNative() {
    if (_wakeSub != null || _bargeSub != null) return;
    _wakeSub = NativeEventBus.instance.forMethod('wake_result').listen((e) {
      final text = e.args['text']?.toString() ?? '';
      if (text.isEmpty) return;
      unawaited(handleVoiceCommand(text));
    });
    _bargeSub = NativeEventBus.instance.forMethod('barge_in').listen((_) {
      bargeIn.handleNativeInterrupt();
      unawaited(_tts?.stop());
      notifyListeners();
    });
  }

  /// Speaks a new high-priority message and surfaces a heads-up alert
  /// notification, via [NotificationSpeakService.announceAlert].
  Future<void> _announceAlert(Message message) async {
    final speakSvc = _speak;
    if (speakSvc == null) {
      await speakMessage(message);
      return;
    }
    final alert = Alert(
      platform: message.source.name,
      title: message.text,
      target: message.groupName,
    );
    await speakSvc.announceAlert(alert);
  }

  Future<List<T>> _safe<T>(Future<List<T>> Function() fetch) async {
    try {
      return await fetch();
    } catch (_) {
      return <T>[];
    }
  }

  void _subscribeLive() {
    final live = api;
    if (!_liveEnabled || !_isLive || live is! LiveApiClient) return;
    if (_liveSub != null) return;
    _liveSub = live.liveFeed().listen(_onLiveItem);
  }

  void _onLiveItem(FeedItem item) {
    if (_liveSub == null) return;
    Message? message;
    if (item.source != null) {
      message = Message(
        source: item.source!,
        groupName: item.source!.name,
        senderName: 'live',
        text: item.text,
        timestamp: item.ts.toIso8601String(),
      );
      messages = List.of(messages)..insert(0, message);
    }
    addFeedItem(item);
    if (_speakNewMessages && message != null) {
      if (item.badge == 'amber') {
        unawaited(_announceAlert(message));
      } else {
        unawaited(speakMessage(message));
      }
    }
  }

  /// Routes a recognized voice command to an app action. Returns the spoken
  /// confirmation, or null when the transcript is not a known command.
  Future<String?> handleVoiceCommand(String transcript) async {
    final lower = transcript.toLowerCase();
    String? confirmation;
    if (lower.contains('logout') || lower.contains('sign out')) {
      logout();
      confirmation = 'Logged out.';
    } else if (lower.contains('mute')) {
      await setLiveEnabled(false);
      confirmation = 'Live updates muted.';
    } else if (lower.contains('resume') ||
        lower.contains('unmute') ||
        lower.contains('go live')) {
      await setLiveEnabled(true);
      confirmation = 'Live updates resumed.';
    } else if (lower.contains('repeat') || lower.contains('last message')) {
      confirmation = messages.isEmpty
          ? 'No messages yet.'
          : 'Last message from ${messages.first.senderName}: ${messages.first.text}.';
    } else if (lower.contains('status')) {
      confirmation = 'Vigil online. ${messages.length} messages.';
    }
    if (confirmation != null) {
      await _tts?.speak(confirmation);
    }
    return confirmation;
  }

  void addFeedItem(FeedItem item) {
    feed.insert(0, item);
    if (feed.length > 50) feed.removeRange(50, feed.length);
    notifyListeners();
  }

  /// Arms a new alert (the template's "arm alert" action) and logs it to the
  /// live feed so the dashboard reflects it immediately.
  void addAlert(Alert alert) {
    alerts = List.of(alerts)..insert(0, alert);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      badge: 'high',
      text: 'armed: ${alert.target} on ${alert.platform} → alerts',
    ));
  }

  void toggleAlert(int? id) {
    final i = alerts.indexWhere((a) => a.id == id);
    if (i < 0) return;
    final a = alerts[i];
    alerts = List.of(alerts);
    alerts[i] = a.copyWith(
        enabled: !a.enabled, fired: !a.enabled ? false : a.fired);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      badge: a.enabled ? 'low' : 'high',
      text: '${a.enabled ? 're-armed' : 'disabled'}: ${a.target}',
    ));
    notifyListeners();
  }

  void deleteAlert(int? id) {
    alerts = List.of(alerts)..removeWhere((a) => a.id == id);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      text: 'removed alert $id',
    ));
    notifyListeners();
  }

  /// Marks an alert as fired, speaks the alert line, and logs it (template's
  /// "simulate alert" / repeat flow).
  Future<void> fireAlert(int? id) async {
    final i = alerts.indexWhere((a) => a.id == id);
    if (i < 0) return;
    final a = alerts[i];
    alerts = List.of(alerts);
    alerts[i] = a.copyWith(fired: true, cycles: a.cycles);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      badge: 'high',
      text: 'UPDATE: ${a.target} — new update detected',
    ));
    if (_speak != null) {
      unawaited(_speak!.announceAlert(a));
    } else {
      unawaited(_tts?.speak('Update on ${a.target}. ${a.title}'));
    }
    notifyListeners();
  }

  void acknowledgeAlert(int? id) {
    final i = alerts.indexWhere((a) => a.id == id);
    if (i < 0) return;
    final a = alerts[i];
    alerts = List.of(alerts);
    alerts[i] = a.copyWith(fired: false);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      text: 'acknowledged: ${a.target}',
    ));
    notifyListeners();
  }

  void connectConnector(String id, {String? mode}) {
    connectors = [
      for (final c in connectors)
        c.id == id ? c.copyWith(isConnected: true, connectMode: mode) : c
    ];
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'info',
      text: 'connector $id attached',
    ));
    notifyListeners();
  }

  Future<void> login(String email, String password) async {
    final auth = _auth;
    if (auth == null) return;
    await auth.login(email, password);
    messages = await _safe(api.getMessages);
    alerts = await _safe(api.getAlerts);
    notifyListeners();
  }

  void logout() {
    _auth?.logout();
    _liveSub?.cancel();
    _liveSub = null;
    messages = [];
    alerts = [];
    feed = [];
    notifyListeners();
  }

  Future<void> setLiveEnabled(bool value) async {
    _liveEnabled = value;
    await _settings?.setLivePreference(value);
    if (value) {
      _subscribeLive();
    } else {
      _liveSub?.cancel();
      _liveSub = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _wakeSub?.cancel();
    _bargeSub?.cancel();
    _liveSub?.cancel();
    api.disconnectAlerts();
    super.dispose();
  }
}
