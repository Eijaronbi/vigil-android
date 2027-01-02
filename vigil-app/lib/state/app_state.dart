import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../models/models.dart';
import '../services/agent_loop_service.dart';
import '../services/agent_server_service.dart';
import '../services/agent_turn.dart';
import '../services/auth_service.dart';
import '../services/command_centre.dart';
import '../services/cloud_voice_service.dart';
import '../services/connector_service.dart';
import '../services/device_capability_service.dart';
import '../services/barge_in_service.dart';
import '../services/native_event_bus.dart';
import '../services/notification_speak_service.dart';
import '../services/permission_state_service.dart';
import '../services/tts_service.dart';
import '../services/wake_policy.dart';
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
  final DeviceCapabilityService capabilities = DeviceCapabilityService();
  final PermissionStateService permissions = PermissionStateService();
  CommandCentre? _commands;
  AgentServerService? _agents;
  AgentLoopService? _agentLoop;
  List<AgentServer> agentServers = [];
  List<AgentSession> agentSessions = [];
  bool interactiveMode = false;
  bool offlineMode = false;
  String wakePhrase = 'VIGIL';
  bool _routingWake = false;

  void setWakePhrase(String phrase) {
    wakePhrase = phrase.trim();
    unawaited(_settings?.setWakePhrase(wakePhrase));
  }

  Future<void> _routeWake(String text, bool locked) async {
    if (_routingWake || !isAuthenticated) return;
    final command = WakePolicy.command(text, wakePhrase, locked: locked);
    if (command == null) return;
    _routingWake = true;
    try {
      // Never forward locked speech to the planner or a pending confirmation.
      final reply = locked
          ? (await _commands?.run(command, allowLlm: false))?.spoken
          : await handleVoiceCommand(command);
      if (reply != null && reply.isNotEmpty && (_tts == null || locked)) {
        await _speak?.speakMostRecent(reply);
      }
    } finally {
      _routingWake = false;
    }
  }

  bool overlayActive = false;
  Timer? _serverWatch;
  String? _baseUrl;
  StreamSubscription<FeedItem>? _liveSub;
  StreamSubscription<NativeEvent>? _callSub;
  String? _lastAnnouncedCall;
  StreamSubscription<NativeEvent>? _wakeSub;
  StreamSubscription<NativeEvent>? _bargeSub;
  StreamSubscription<NativeEvent>? _notifSub;
  StreamSubscription<NativeEvent>? _notifRemovedSub;

  List<Message> messages = [];
  List<Alert> alerts = [];
  List<Connector> connectors = [];
  List<Channel> channels = [];
  List<VoiceCommand> voiceCommands = [];
  List<NotificationEntry> notifications = [];
  Map<String, dynamic> stats = const {};
  String lastCommand = '';
  String lastReply = '';
  String channelError = '';
  List<FeedItem> feed = [];
  bool _isLive = false;
  bool _liveEnabled = true;
  bool _speakNewMessages = false;

  bool get isLive => _isLive;
  bool get liveEnabled => _liveEnabled;
  bool get isAuthenticated => _auth?.isAuthenticated ?? false;
  String get modeName => api.modeName();
  bool get speakNewMessages => _speakNewMessages;

  /// True while the LLM agent is waiting for the user to answer a question.
  bool get agentAwaitingAnswer => _agentLoop?.awaitingAnswer ?? false;

  /// True while the LLM agent is waiting for a yes/no before it acts.
  bool get agentAwaitingConfirmation => _agentLoop?.awaitingConfirmation ?? false;

  /// The question the agent asked, when it is waiting for an answer.
  String get agentPendingQuestion => _agentLoop?.pendingQuestion ?? '';

  /// The goal the agent is currently working towards.
  String get agentGoal => _agentLoop?.goal ?? '';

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

  String? get baseUrl => _baseUrl;

  AuthService? get auth => _auth;

  /// The signed-in identity, straight from the backend.
  Map<String, dynamic> get identity => _auth?.identity ?? const {};

  String get identityLabel {
    final map = identity;
    final name = (map['name'] ?? '').toString().trim();
    final email = (map['email'] ?? '').toString().trim();
    if (email.isNotEmpty) return email;
    if (name.isNotEmpty) return name;
    return 'operator';
  }

  CloudVoiceService? get cloudVoice {
    final base = _baseUrl;
    if (base == null) return null;
    return CloudVoiceService(base, auth: _auth);
  }

  ConnectorService? get connectorService {
    final base = _baseUrl;
    if (base == null) return null;
    return ConnectorService(baseUrl: base, auth: _auth);
  }

  Future<void> init({AuthService? auth, SettingsStore? settings}) async {
    if (auth != null) _auth = auth;
    if (settings != null) _settings = settings;
    wakePhrase = _settings?.wakePhrase ?? 'VIGIL';
    _liveEnabled = _settings?.isLivePreference ?? true;
    interactiveMode = _settings?.isInteractiveMode ?? false;
    if (interactiveMode) {
      await capabilities.agentStart();
    }
    if (api is LiveApiClient) {
      _baseUrl = (api as LiveApiClient).baseUrl;
      _agents = AgentServerService(baseUrl: _baseUrl!, auth: _auth);
      final connectors = ConnectorService(baseUrl: _baseUrl!, auth: _auth);
      _agentLoop = AgentLoopService(
        planner: _AgentServerPlanner(_agents!),
        runner: ConnectorAgentStepRunner(
          connectors: connectors,
          device: DeviceAgentStepRunner(capabilities: capabilities),
        ),
        connectorStatuses: await connectors.statuses(),
      );
      _commands = CommandCentre(
        bridge: AgentCommandBridge(agents: _agents!),
        agentLoop: _agentLoop,
        songMatcher: (query, library) => _agents!.matchSong(query, library),
      );
    }
    final reachable = await api.health();
    if (!reachable && _fallback != null) {
      api = _fallback();
      _isLive = false;
    } else {
      _isLive = api.modeName() == 'live' && reachable;
      if (!reachable) offlineMode = true;
    }
    messages = await _safe(api.getMessages);
    alerts = await _safe(api.getAlerts);
    connectors = await _safe(api.getConnectors);
    channels = await _safe(api.getChannels);
    voiceCommands = await _safe(api.getVoiceCommands);
    await loadStats();
    api.alertsFeed().listen(addFeedItem);
    api.connectAlerts();
    await loadAgentServers();
    unawaited(permissions.refresh());
    unawaited(loadNotifications());
    _overlayWanted = _settings?.overlayEnabled ?? false;
    unawaited(ensureOverlay());
    _subscribeLive();
    _wireNative();
    notifyListeners();
    await _restoreSession();
  }

  /// Reuses a session token saved by an earlier run so the connectors and
  /// channels are on screen before the free gate is even shown.
  Future<void> _restoreSession() async {
    final auth = _auth;
    if (auth == null || auth.isAuthenticated) return;
    if (!await auth.restoreSession()) return;
    await _refreshAll();
  }

  /// Subscribes the Dart layer to native events pushed by VigilVoicePlugin:
  /// wake transcripts route into voice-command handling; barge-in stops TTS and
  /// marks the BargeInService decision.
  void _wireNative() {
    if (_wakeSub != null || _bargeSub != null) return;
    _callSub = NativeEventBus.instance.forMethod('call_state').listen((e) {
      unawaited(_announceCall(e.args));
    });
    _wakeSub = NativeEventBus.instance.forMethod('wake_result').listen((e) {
      if (e.args['partial'] == true) return;
      final text = e.args['text']?.toString() ?? '';
      if (text.isEmpty) return;
      unawaited(_routeWake(text, e.args['locked'] != false));
    });
    _bargeSub = NativeEventBus.instance.forMethod('barge_in').listen((_) {
      bargeIn.handleNativeInterrupt();
      unawaited(_tts?.stop());
      notifyListeners();
    });
    _notifSub = NativeEventBus.instance.forMethod('notification').listen((e) {
      final entry = NotificationEntry.fromJson(e.args);
      if (entry.key.isEmpty) return;
      notifications = [
        entry,
        ...notifications.where((n) => n.key != entry.key),
      ].take(50).toList();
      notifyListeners();
      if (_speakNewMessages) unawaited(_announceNotification(entry));
    });
    _notifRemovedSub =
        NativeEventBus.instance.forMethod('notification_removed').listen((e) {
      final key = e.args['key']?.toString() ?? '';
      if (key.isEmpty) return;
      notifications = notifications.where((n) => n.key != key).toList();
      notifyListeners();
    });
  }

  /// Says who is calling when the phone starts ringing, the way a phone
  /// assistant does. The same wording is repeated only once per call.
  Future<void> _announceCall(Map<String, dynamic> args) async {
    final state = (args['state'] ?? '').toString();
    if (state != 'ringing') {
      if (state == 'idle') _lastAnnouncedCall = null;
      return;
    }
    final number = (args['number'] ?? '').toString();
    final caller = (args['callerName'] ?? '').toString();
    final identity = caller.isNotEmpty ? caller : number;
    if (identity.isEmpty) return;
    if (_lastAnnouncedCall == identity) return;
    _lastAnnouncedCall = identity;
    final spoken = caller.isNotEmpty
        ? 'Incoming call from $caller.'
        : 'Incoming call from $number.';
    await _tts?.speak(spoken);
    notifyListeners();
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

  /// Rebuilds the live subscription. The WebSocket needs the bearer token, so
  /// it has to be opened after a session exists and reopened when the token
  /// changes.
  void _resubscribeLive() {
    _liveSub?.cancel();
    _liveSub = null;
    _subscribeLive();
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

  /// Routes a voice command through the command centre (device, music, agent
  /// and vigil routes) before falling back to the template's simple commands.
  ///
  /// While the LLM agent is mid-task, its pending question or confirmation is
  /// answered first, so the conversation keeps its thread.
  Future<String?> handleVoiceCommand(String transcript) async {
    final spoken = await _runVoiceCommand(transcript);
    lastCommand = transcript.trim();
    lastReply = spoken ?? '';
    if (spoken != null && spoken.isNotEmpty) {
      addFeedItem(FeedItem(
        ts: DateTime.now(),
        type: 'voice',
        badge: 'low',
        text: '$lastCommand → $spoken',
      ));
    }
    notifyListeners();
    return spoken;
  }

  Future<String?> _runVoiceCommand(String transcript) async {
    final loop = _agentLoop;
    if (loop != null) {
      if (loop.awaitingConfirmation) {
        final text = transcript.trim().toLowerCase();
        if (AgentLoopService.isAffirmative(text)) {
          final result = await loop.confirmPendingStep();
          await _tts?.speak(result.spoken);
          notifyListeners();
          return result.spoken;
        }
        if (AgentLoopService.isNegative(text)) {
          final result = await loop.cancelPendingStep();
          await _tts?.speak(result.spoken);
          notifyListeners();
          return result.spoken;
        }
        loop.cancel(); // An unrelated utterance invalidates the old approval.
      }
      if (loop.awaitingAnswer) {
        final result = await loop.handle(transcript);
        await _tts?.speak(result.spoken);
        notifyListeners();
        return result.spoken;
      }
    }

    final commands = _commands;
    if (commands != null) {
      final result = await commands.run(
        transcript,
        interactive: interactiveMode,
      );
      if (result.handled) {
        await _tts?.speak(result.spoken);
        return result.spoken;
      }
    }
    final lower = transcript.toLowerCase();
    String? confirmation;
    if (lower.contains('logout') || lower.contains('sign out')) {
      logout();
      confirmation = 'Logged out.';
    } else if (RegExp(r'\bmute\b').hasMatch(lower)) {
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

  Future<void> loadAgentServers() async {
    final agents = _agents;
    if (agents == null) return;
    agentServers = await agents.servers();
    notifyListeners();
  }

  Future<void> connectAgentServer({
    required String connectorId,
    required String serverUrl,
    String authStyle = 'none',
    String token = '',
    String model = '',
    String workspace = '',
    bool allowPrivateNetwork = false,
  }) async {
    final agents = _agents;
    if (agents == null) return;
    final ok = await agents.connect(
      connectorId: connectorId,
      serverUrl: serverUrl,
      authStyle: authStyle,
      token: token,
      model: model,
      workspace: workspace,
      allowPrivateNetwork: allowPrivateNetwork,
    );
    if (ok) {
      addFeedItem(FeedItem(
        ts: DateTime.now(),
        type: 'info',
        badge: 'low',
        text: 'agent server connected: $serverUrl',
      ));
    }
    await loadAgentServers();
  }

  Future<void> disconnectAgentServer(String connectorId) async {
    final agents = _agents;
    if (agents == null) return;
    await agents.disconnect(connectorId);
    agentSessions = [];
    await loadAgentServers();
  }

  Future<void> loadAgentSessions(String connectorId) async {
    final agents = _agents;
    if (agents == null) return;
    agentSessions = await agents.sessions(connectorId);
    notifyListeners();
  }

  Future<AgentAnswer?> askAgent(String text) async {
    final agents = _agents;
    if (agents == null) return null;
    final connected = agentServers.where((s) => s.connected).toList();
    final answer = await agents.ask(
      text,
      connectorId: connected.isEmpty ? '' : connected.first.connectorId,
    );
    if (answer.spoken.isNotEmpty) {
      addFeedItem(FeedItem(
        ts: DateTime.now(),
        type: 'agent',
        badge: 'amber',
        text: answer.spoken,
      ));
    }
    notifyListeners();
    return answer;
  }

  Future<void> setInteractiveMode(bool value) async {
    interactiveMode = value;
    if (value) {
      await capabilities.agentStart();
    } else {
      _agentLoop?.cancel();
      await capabilities.agentStop();
    }
    await _settings?.setInteractiveMode(value);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'info',
      text: value
          ? 'interactive mode on: Vigil can read and act on your screen'
          : 'interactive mode off',
    ));
    notifyListeners();
  }

  /// Attaches one integration with the credentials the backend asks for.
  Future<bool> connectIntegration(
    String id, {
    Map<String, String> secrets = const {},
    Map<String, String> config = const {},
  }) async {
    channelError = '';
    final result = await api.connectIntegration(id, secrets: secrets, config: config);
    final connected = result['connected'] == true;
    if (!connected) {
      channelError = (result['error'] ?? 'The backend refused this connection.')
          .toString();
    }
    connectors = await _safe(api.getConnectors);
    notifyListeners();
    return connected;
  }

  Future<void> disconnectIntegration(String id) async {
    await api.disconnectIntegration(id);
    connectors = await _safe(api.getConnectors);
    notifyListeners();
  }

  /// Streams the answer from the backend, token by token.
  Stream<String> streamAnswer(String prompt) => api.streamChat(prompt);

  /// Attaches one channel for real: the backend does the work and answers
  /// with the truth, so the card only turns green when it really is linked.
  Future<bool> connectChannel(
    String id, {
    String mode = '',
    Map<String, String> fields = const {},
  }) async {
    channelError = '';
    final result = await api.connectChannel(id, mode: mode, fields: fields);
    final connected = result['connected'] == true;
    if (!connected) {
      channelError = (result['error'] ?? 'The backend refused this connection.')
          .toString();
    }
    await refreshChannels();
    notifyListeners();
    return connected;
  }

  /// Detaches one channel and refreshes the real state.
  Future<void> disconnectChannel(String id) async {
    await api.disconnectChannel(id);
    await refreshChannels();
    notifyListeners();
  }

  Future<void> refreshChannels() async {
    channels = await _safe(api.getChannels);
    voiceCommands = await _safe(api.getVoiceCommands);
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

  /// Reloads every authenticated view of the backend. Connectors, channels and
  /// voice commands all need the bearer token, so they can only be fetched
  /// after a session exists.
  Future<void> _refreshAll() async {
    messages = await _safe(api.getMessages);
    alerts = await _safe(api.getAlerts);
    connectors = await _safe(api.getConnectors);
    channels = await _safe(api.getChannels);
    voiceCommands = await _safe(api.getVoiceCommands);
    await loadStats();
    await loadAgentServers();
    _resubscribeLive();
    notifyListeners();
  }

  /// The real counters behind the overview screen.
  Future<void> loadStats() async {
    try {
      stats = await api.dashboardStats();
    } catch (_) {
      stats = const {};
    }
    notifyListeners();
  }

  int statInt(String key) {
    final value = stats[key];
    if (value is num) return value.toInt();
    return 0;
  }

  List<String> statList(String key) {
    final value = stats[key];
    if (value is List) {
      return value.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }

  /// Draws the always-on overlay above other apps when the user allowed
  /// display-over-other-apps. Safe to call on every resume.
  bool _overlayWanted = false;

  Future<bool> setOverlayEnabled(bool enabled) async {
    _overlayWanted = enabled;
    await _settings?.setOverlayEnabled(enabled);
    if (enabled) return ensureOverlay();
    await capabilities.overlayStop();
    overlayActive = false;
    notifyListeners();
    return false;
  }

  Future<bool> ensureOverlay() async {
    if (!_overlayWanted || !await capabilities.overlayCanDraw()) return false;
    final ok = await capabilities.overlayStart();
    if (ok != overlayActive) {
      overlayActive = ok;
      notifyListeners();
    }
    return ok;
  }

  Future<void> _announceNotification(NotificationEntry entry) async {
    final app = entry.appLabel.isEmpty ? 'Notification' : entry.appLabel;
    final title = entry.title.trim();
    final body = entry.body.trim();
    final text = title.isEmpty ? '$app: $body' : '$app. $title';
    if (text.trim().isEmpty) return;
    final svc = _speak;
    if (svc != null) {
      await svc.speakMostRecent(text);
      return;
    }
    await _tts?.speak(text);
  }

  /// Pulls the notifications the native listener has buffered so the stream is
  /// populated on first open and after a restart (native events only fire for
  /// notifications that arrive while the app process is alive).
  Future<void> loadNotifications() async {
    if (!await capabilities.notificationAccessEnabled()) return;
    final raw = await capabilities.notifications();
    notifications = raw.map(NotificationEntry.fromJson).toList();
    notifyListeners();
  }

  /// Sends a reply to a notification that exposes a direct-reply action
  /// (WhatsApp, Telegram, SMS, etc.) — answering from Vigil without opening
  /// the messaging app.
  Future<bool> replyToNotification(String key, String text) async {
    final ok = await capabilities.notificationReply(key, text);
    addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'info',
      text: ok ? 'replied from notification' : 'could not reply to notification',
    ));
    notifyListeners();
    return ok;
  }

  Future<void> login(String email, String password) async {
    final auth = _auth;
    if (auth == null) return;
    await auth.login(email, password);
    await _refreshAll();
  }

  /// Takes a free local session: no account, no external sign-in. The backend
  /// answers with a Vigil token for the local operator account.
  Future<void> loginFree() async {
    final auth = _auth;
    if (auth == null) {
      throw StateError('No auth service is wired');
    }
    try {
      await auth.loginFree();
      offlineMode = false;
    } catch (e) {
      if (!AuthService.isConnectionProblem(e)) rethrow;
      auth.loginOffline();
      offlineMode = true;
      _watchForServer();
    }
    await _refreshAll();
  }

  /// Keeps trying the server while it is out of reach, so the app heals
  /// itself as soon as the backend is back.
  void _watchForServer() {
    _serverWatch?.cancel();
    _serverWatch = Timer.periodic(const Duration(seconds: 20), (_) async {
      final auth = _auth;
      if (auth == null || !offlineMode) return;
      try {
        await auth.loginFree();
      } catch (_) {
        return;
      }
      offlineMode = false;
      _serverWatch?.cancel();
      _serverWatch = null;
      await _refreshAll();
    });
  }

  /// Opens the operator space with the admin password.
  Future<void> loginAdmin(String password) async {
    final auth = _auth;
    if (auth == null) {
      throw StateError('No auth service is wired');
    }
    await auth.loginAdmin(password);
    await _refreshAll();
  }

  /// The operator space counters, including the shared model pool.
  Future<Map<String, dynamic>> adminOverview() async {
    try {
      return await api.adminOverview();
    } catch (e) {
      return {};
    }
  }

  /// The people using this installation.
  Future<List<Map<String, dynamic>>> adminUsers() async {
    try {
      return await api.adminUsers();
    } catch (e) {
      return const [];
    }
  }

  void logout() {
    _serverWatch?.cancel();
    _serverWatch = null;
    offlineMode = false;
    _agentLoop?.cancel();
    interactiveMode = false;
    unawaited(capabilities.agentStop());
    unawaited(_settings?.setInteractiveMode(false));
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
    _serverWatch?.cancel();
    _agentLoop?.cancel();
    unawaited(capabilities.agentStop());
    permissions.dispose();
    capabilities.dispose();
    _callSub?.cancel();
    _wakeSub?.cancel();
    _bargeSub?.cancel();
    _notifSub?.cancel();
    _notifRemovedSub?.cancel();
    _liveSub?.cancel();
    api.disconnectAlerts();
    super.dispose();
  }
}

/// Bridges the agent loop to the backend planner.
class _AgentServerPlanner implements AgentPlanner {
  _AgentServerPlanner(this.agents);

  final AgentServerService agents;

  @override
  Future<AgentTurn?> plan(AgentTurnRequest request) async {
    return agents.agentTurn(request);
  }
}
