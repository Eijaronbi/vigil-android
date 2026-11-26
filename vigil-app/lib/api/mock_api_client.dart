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
  String modeName() => 'mock';
}

