enum Source { telegram, whatsapp, gmail, instagram, facebook, rss, discord, slack, twitter }

Source _sourceFrom(String s) => Source.values.firstWhere(
      (v) => v.name == s.toLowerCase(),
      orElse: () => Source.telegram,
    );

class Message {
  const Message({this.id, required this.source, required this.groupName,
      required this.senderName, required this.text, this.timestamp, this.score});
  final String? id;
  final Source source;
  final String groupName;
  final String senderName;
  final String text;
  final String? timestamp;

  /// Importance 0–10 (matches the template's classified 0-10 badge). Null
  /// when the backend did not score the message.
  final int? score;

  String get badge => score == null
      ? 'low'
      : (score! >= 7 ? 'high' : (score! >= 4 ? 'med' : 'low'));

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: j['id']?.toString(),
        source: _sourceFrom((j['source'] ?? 'telegram').toString()),
        groupName: (j['group_name'] ?? '').toString(),
        senderName: (j['sender'] ?? j['sender_name'] ?? '').toString(),
        text: (j['text'] ?? '').toString(),
        timestamp: j['timestamp']?.toString(),
        score: (j['score'] as num?)?.toInt(),
      );
  Map<String, dynamic> toJson() => {
        'source': source.name,
        'group_name': groupName,
        'sender': senderName,
        'text': text,
        'timestamp': timestamp,
        'score': score,
      };
}

class Alert {
  const Alert(
      {this.id,
      required this.platform,
      required this.title,
      required this.target,
      this.repeatMinutes = 1,
      this.enabled = true,
      this.kind = 'watch',
      this.alertType = 'Speech (TTS)',
      this.fired = false,
      this.cycles = 0});
  final int? id;
  final String platform;
  final String title;
  final String target;
  final int repeatMinutes;
  final bool enabled;

  /// public | watch  (matches the template's watch-type selector).
  final String kind;

  /// Speech (TTS) | Push notification | Both
  final String alertType;
  final bool fired;
  final int cycles;

  factory Alert.fromJson(Map<String, dynamic> j) => Alert(
        id: (j['id'] as num?)?.toInt(),
        platform: (j['platform'] ?? 'telegram').toString(),
        title: (j['title'] ?? '').toString(),
        target: (j['target'] ?? '').toString(),
        repeatMinutes: (j['repeat_minutes'] as num?)?.toInt() ?? 1,
        enabled: j['enabled'] as bool? ?? true,
        kind: (j['kind'] ?? 'watch').toString(),
        alertType: (j['alert_type'] ?? 'Speech (TTS)').toString(),
        fired: j['fired'] as bool? ?? false,
        cycles: (j['cycles'] as num?)?.toInt() ?? 0,
      );
  Map<String, dynamic> toJson() => {
        'platform': platform,
        'title': title,
        'target': target,
        'repeat_minutes': repeatMinutes,
        'enabled': enabled,
        'kind': kind,
        'alert_type': alertType,
        'fired': fired,
        'cycles': cycles,
      };

  Alert copyWith(
          {bool? enabled, bool? fired, int? cycles, int? repeatMinutes}) =>
      Alert(
        id: id,
        platform: platform,
        title: title,
        target: target,
        repeatMinutes: repeatMinutes ?? this.repeatMinutes,
        enabled: enabled ?? this.enabled,
        kind: kind,
        alertType: alertType,
        fired: fired ?? this.fired,
        cycles: cycles ?? this.cycles,
      );
}

class Connector {
  const Connector({
    required this.id,
    required this.name,
    required this.iconName,
    this.isConnected = false,
    this.connectMode,
    this.description = '',
  });
  final String id;
  final String name;
  final String iconName;
  final bool isConnected;
  final String? connectMode;

  /// One-line description shown under the connector name (template `.conn-desc`).
  final String description;

  factory Connector.fromJson(Map<String, dynamic> j) => Connector(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        iconName: (j['icon'] ?? '').toString(),
        isConnected: j['connected'] as bool? ?? false,
        connectMode: j['mode']?.toString(),
        description: (j['description'] ?? '').toString(),
      );

  Connector copyWith({bool? isConnected, String? connectMode}) => Connector(
        id: id,
        name: name,
        iconName: iconName,
        isConnected: isConnected ?? this.isConnected,
        connectMode: connectMode ?? this.connectMode,
        description: description,
      );
}

class FeedItem {
  const FeedItem({required this.ts, this.type = 'info', this.badge,
      required this.text, this.source});
  final DateTime ts;
  final String type;
  final String? badge;
  final String text;
  final Source? source;

  factory FeedItem.fromJson(Map<String, dynamic> j) => FeedItem(
        ts: DateTime.tryParse(j['ts']?.toString() ?? '') ?? DateTime.now(),
        type: (j['type'] ?? 'info').toString(),
        badge: j['badge']?.toString(),
        text: (j['text'] ?? '').toString(),
        source: j['source'] != null ? _sourceFrom(j['source'].toString()) : null,
      );
}

