import 'dart:async';
import '../models/models.dart';
import 'api_client.dart';

class MockApiClient implements ApiClient {
  final _feedController = StreamController<FeedItem>.broadcast();
  Timer? _ticker;
  int _n = 0;

  @override
  Future<bool> health() async => true;

  @override
  Future<List<Message>> getMessages() async => const [
        Message(source: Source.telegram, groupName: 'telegram', senderName: '@priya', text: 'contract signed, sending over now', score: 9),
        Message(source: Source.whatsapp, groupName: 'whatsapp', senderName: '+234...840', text: 'my order #1024 has not arrived', score: 8),
        Message(source: Source.rss, groupName: 'rss', senderName: 'medium', text: 'v2.4 release notes published', score: 5),
        Message(source: Source.gmail, groupName: 'gmail', senderName: 'billing@x.io', text: 'invoice for March is due', score: 6),
        Message(source: Source.telegram, groupName: 'telegram', senderName: 'group', text: 'good morning everyone', score: 2),
        Message(source: Source.whatsapp, groupName: 'whatsapp', senderName: 'support', text: 'thanks, resolved the issue', score: 3),
        Message(source: Source.gmail, groupName: 'gmail', senderName: 'news@y.co', text: 'weekly digest — 14 stories', score: 1),
      ];

  @override
  Future<List<Alert>> getAlerts() async => const [
        Alert(id: 1, platform: 'facebook', title: 'Airnomics', target: 'Airnomics', repeatMinutes: 1, kind: 'public', alertType: 'Speech (TTS)'),
        Alert(id: 2, platform: 'whatsapp', title: '+2348068404734', target: '+2348068404734', repeatMinutes: 1, kind: 'watch', alertType: 'Speech (TTS)'),
      ];

  @override
  Future<List<Connector>> getConnectors() async => const [
        Connector(id: 'telegram', name: 'Telegram', iconName: 'telegram', isConnected: true, connectMode: 'token', description: 'Bot token — groups & DMs, free, zero-verification.'),
        Connector(id: 'whatsapp', name: 'WhatsApp', iconName: 'whatsapp', isConnected: true, connectMode: 'api', description: 'Cloud API — business number, Meta-verified.'),
        Connector(id: 'gmail', name: 'Gmail', iconName: 'gmail', description: 'IMAP OAuth — inbox polling for alerts.'),
        Connector(id: 'instagram', name: 'Instagram', iconName: 'instagram', description: 'Public page posts via Jina + business inbox (paid).'),
        Connector(id: 'facebook', name: 'Facebook', iconName: 'facebook', description: 'Public page posts via Jina + page messenger.'),
        Connector(id: 'rss', name: 'RSS', iconName: 'rss', isConnected: true, connectMode: 'url', description: 'Feed polling — news, blogs, release notes.'),
        Connector(id: 'discord', name: 'Discord', iconName: 'discord', description: 'Server watcher — bot token.'),
        Connector(id: 'slack', name: 'Slack', iconName: 'slack', description: 'Workspace bot — channels & DMs.'),
        Connector(id: 'x', name: 'X / Web', iconName: 'x', description: 'Public profile posts via Jina + web search.'),
      ];

  @override
  Future<List<Channel>> getChannels() async => const [
        Channel(id: 'telegram', name: 'Telegram', linked: true, state: 'linked', mode: 'bot', chatCount: 2, supportsChats: true, modes: ['token', 'watch'], chatFields: ['token'], botUsername: 'Vigil_watch_bot', botUrl: 'https://t.me/Vigil_watch_bot', modeLabels: {'token': 'Connect bot token', 'watch': 'Watch a group or person'}, modeFields: {
          'token': [ConnectorField(key: 'token', label: 'bot token', hint: 'from @BotFather')],
          'watch': [ConnectorField(key: 'target', label: 'group, channel or person', hint: 'name or @handle')],
        }, steps: {
          'token': ['Open Telegram and message @BotFather', 'Run /newbot and copy the token'],
          'watch': ['Add @Vigil_watch_bot to the groups you want watched'],
        }),
        Channel(id: 'whatsapp', name: 'WhatsApp', linked: false, state: 'unreachable', mode: 'baileys', supportsChats: true, modes: ['device', 'api', 'watch'], chatFields: ['token', 'phone'], modeLabels: {'device': 'Scan QR code', 'api': 'Cloud API', 'watch': 'Watch a chat'}, modeFields: {
          'device': [],
          'api': [ConnectorField(key: 'token', label: 'access token'), ConnectorField(key: 'phone', label: 'phone number id')],
          'watch': [ConnectorField(key: 'target', label: 'chat name')],
        }),
        Channel(id: 'gmail', name: 'Gmail', linked: false, state: 'not_linked', mode: 'oauth', modes: ['oauth'], chatFields: ['token', 'client_id', 'client_secret', 'email'], modeLabels: {'oauth': 'Connect Gmail'}, modeFields: {
          'oauth': [ConnectorField(key: 'client_id', label: 'client id'), ConnectorField(key: 'client_secret', label: 'client secret'), ConnectorField(key: 'email', label: 'address')],
        }),
        Channel(id: 'rss', name: 'RSS', linked: true, state: 'linked', mode: 'feed', modes: ['url'], chatFields: ['target'], modeLabels: {'url': 'Add feed url'}, modeFields: {
          'url': [ConnectorField(key: 'target', label: 'feed url', hint: 'https://example.com/feed')],
        }),
        Channel(id: 'slack', name: 'Slack', linked: false, state: 'not_linked', mode: 'bot', modes: ['token', 'watch'], chatFields: ['token'], modeLabels: {'token': 'Connect bot token'}, modeFields: {
          'token': [ConnectorField(key: 'token', label: 'bot token')],
        }),
        Channel(id: 'discord', name: 'Discord', linked: false, state: 'not_linked', mode: 'bot', modes: ['token', 'watch'], chatFields: ['token'], modeLabels: {'token': 'Connect bot token'}, modeFields: {
          'token': [ConnectorField(key: 'token', label: 'bot token')],
        }),
        Channel(id: 'x', name: 'X / Twitter', linked: false, state: 'not_linked', mode: 'public', modes: ['public', 'watch'], chatFields: ['target'], modeLabels: {'public': 'Public posts', 'watch': 'Contact watch'}, modeFields: {
          'public': [ConnectorField(key: 'target', label: 'handle', hint: '@name')],
          'watch': [ConnectorField(key: 'target', label: 'handle', hint: '@name')],
        }),
        Channel(id: 'instagram', name: 'Instagram', linked: false, state: 'not_linked', mode: 'public', modes: ['public', 'watch'], chatFields: ['target'], modeLabels: {'public': 'Public posts'}, modeFields: {
          'public': [ConnectorField(key: 'target', label: 'handle', hint: '@name')],
        }),
        Channel(id: 'facebook', name: 'Facebook', linked: false, state: 'not_linked', mode: 'public', modes: ['public', 'watch'], chatFields: ['target'], modeLabels: {'public': 'Public posts'}, modeFields: {
          'public': [ConnectorField(key: 'target', label: 'handle', hint: '@name')],
        }),
        Channel(id: 'claude', name: 'Claude Code', linked: false, state: 'not_linked', kind: 'integration', modes: ['integration'], description: 'Drive Claude Code from Vigil'),
        Channel(id: 'codex', name: 'Codex', linked: false, state: 'not_linked', kind: 'integration', modes: ['integration'], description: 'Drive Codex from Vigil'),
        Channel(id: 'n8n', name: 'n8n', linked: false, state: 'not_linked', kind: 'integration', modes: ['integration'], description: 'Run n8n workflows from Vigil'),
      ];

  @override
  Future<Map<String, dynamic>> connectChannel(
    String id, {
    String mode = '',
    Map<String, String> fields = const {},
  }) async =>
      {'connected': true, 'source': id, 'mode': mode};

  @override
  Future<void> disconnectChannel(String id) async {}

  @override
  Future<List<VoiceCommand>> getVoiceCommands() async => const [
        VoiceCommand(phrase: 'pause alerts', does: 'silences spoken alerts for 15 minutes'),
        VoiceCommand(phrase: 'what is urgent', does: 'lists the high-importance messages waiting'),
        VoiceCommand(phrase: 'check the sales group', does: 'summarises the group from today', needs: ['telegram'], ready: false, hint: 'connect Telegram to use this'),
      ];

  @override
  Future<Map<String, dynamic>> connectIntegration(
    String id, {
    Map<String, String> secrets = const {},
    Map<String, String> config = const {},
  }) async =>
      {'connected': true};

  @override
  Future<void> disconnectIntegration(String id) async {}

  @override
  Stream<String> streamChat(String message) async* {
    for (final word in message.split(' ')) {
      yield '$word ';
    }
  }

  @override
  Future<Map<String, dynamic>> dashboardStats() async {
    final messages = await getMessages();
    return {
      'total_messages': messages.length,
      'messages_last_hour': messages.length,
      'high_importance_last_hour':
          messages.where((m) => (m.score ?? 0) >= 7).length,
      'sources': ['telegram', 'whatsapp', 'rss', 'gmail'],
      'sources_total': 4,
      'sources_live': 4,
    };
  }

  @override
  Future<Map<String, dynamic>> adminOverview() async => const {};

  @override
  Future<List<Map<String, dynamic>>> adminUsers() async => const [];

  @override
  Stream<FeedItem> alertsFeed() => _feedController.stream;

  @override
  void connectAlerts() {
    _ticker ??= Timer.periodic(const Duration(seconds: 4), (_) {
      _n++;
      _feedController.add(FeedItem(
        ts: DateTime.now(),
        type: _n.isEven ? 'alert' : 'info',
        badge: _n.isEven ? 'ALERT' : null,
        text: _n.isEven
            ? 'New message in Chat on telegram, and you have not responded'
            : 'Last command: status ok',
      ));
    });
  }

  @override
  void disconnectAlerts() { _ticker?.cancel(); _ticker = null; }
  @override
  void closeLiveFeed() {}
  @override
  String modeName() => 'mock';
}

