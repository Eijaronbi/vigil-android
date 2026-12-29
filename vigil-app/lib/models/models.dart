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

/// One input the backend asks for when a connector is attached.
class ConnectorField {
  const ConnectorField({
    required this.key,
    required this.label,
    this.hint = '',
  });

  final String key;
  final String label;
  final String hint;

  factory ConnectorField.fromJson(Map<String, dynamic> j) => ConnectorField(
        key: (j['key'] ?? '').toString(),
        label: (j['label'] ?? j['key'] ?? '').toString(),
        hint: (j['hint'] ?? '').toString(),
      );
}

/// A channel the phone can attach: a chat app, a mailbox, a feed or a public
/// profile. Every field comes from the backend so the screen never guesses.
class Channel {
  const Channel({
    required this.id,
    required this.name,
    this.linked = false,
    this.state = '',
    this.mode = '',
    this.detail = '',
    this.chatCount = 0,
    this.supportsChats = false,
    this.modes = const <String>[],
    this.chatFields = const <String>[],
    this.targets = 0,
    this.kind = 'channel',
    this.authFields = const <String>[],
    this.configFields = const <String, String>{},
    this.description = '',
    this.modeFields = const <String, List<ConnectorField>>{},
    this.modeLabels = const <String, String>{},
    this.steps = const <String, List<String>>{},
    this.botUsername = '',
    this.botUrl = '',
  });

  final String id;
  final String name;
  final bool linked;
  final String state;
  final String mode;
  final String detail;
  final int chatCount;
  final bool supportsChats;
  final List<String> modes;
  final List<String> chatFields;
  final int targets;

  /// "channel" for chat apps and feeds, "integration" for agent servers and
  /// API connectors.
  final String kind;
  final List<String> authFields;
  final Map<String, String> configFields;
  final String description;

  /// The fields each connect mode needs, straight from the backend.
  final Map<String, List<ConnectorField>> modeFields;
  final Map<String, String> modeLabels;
  final Map<String, List<String>> steps;

  /// The public bot handle of a connector, when it has one.
  final String botUsername;
  final String botUrl;

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
        id: (j['source'] ?? j['id'] ?? '').toString(),
        name: (j['label'] ?? j['name'] ?? j['source'] ?? '').toString(),
        linked: j['linked'] == true || j['connected'] == true,
        state: (j['state'] ?? j['status'] ?? '').toString(),
        mode: (j['mode'] ?? '').toString(),
        detail: (j['detail'] ?? '').toString(),
        chatCount: (j['chat_count'] as num?)?.toInt() ?? 0,
        supportsChats: j['supports_chats'] == true,
        modes: ((j['modes'] as List?) ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        chatFields: ((j['chat_fields'] as List?) ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        targets: (j['targets'] as num?)?.toInt() ?? 0,
        kind: (j['kind'] ?? 'channel').toString(),
        authFields: ((j['auth_fields'] as List?) ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        configFields: ((j['config_fields'] as Map?) ?? const <String, dynamic>{})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
        description: (j['description'] ?? '').toString(),
        modeFields: ((j['mode_fields'] as Map?) ?? const <String, dynamic>{})
            .map((k, v) => MapEntry(
                  k.toString(),
                  ((v as List?) ?? const <dynamic>[])
                      .whereType<Map>()
                      .map((f) => ConnectorField.fromJson(
                          f.cast<String, dynamic>()))
                      .toList(),
                )),
        modeLabels: ((j['mode_labels'] as Map?) ?? const <String, dynamic>{})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
        steps: ((j['steps'] as Map?) ?? const <String, dynamic>{}).map(
            (k, v) => MapEntry(
                  k.toString(),
                  ((v as List?) ?? const <dynamic>[])
                      .map((e) => e.toString())
                      .toList(),
                )),
        botUsername: (j['bot_username'] ?? '').toString(),
        botUrl: (j['bot_url'] ?? '').toString(),
      );

  Channel copyWith({bool? linked, String? state, String? detail, int? chatCount}) =>
      Channel(
        kind: kind,
        authFields: authFields,
        configFields: configFields,
        description: description,
        modeFields: modeFields,
        modeLabels: modeLabels,
        steps: steps,
        id: id,
        name: name,
        linked: linked ?? this.linked,
        state: state ?? this.state,
        mode: mode,
        detail: detail ?? this.detail,
        chatCount: chatCount ?? this.chatCount,
        supportsChats: supportsChats,
        modes: modes,
        chatFields: chatFields,
        targets: targets,
      );
}

/// One entry of the command catalogue, with the truth about whether it can run
/// right now.
class VoiceCommand {
  const VoiceCommand({
    required this.phrase,
    required this.does,
    this.needs = const <String>[],
    this.ready = true,
    this.hint = '',
  });

  final String phrase;
  final String does;
  final List<String> needs;
  final bool ready;
  final String hint;

  factory VoiceCommand.fromJson(Map<String, dynamic> j) => VoiceCommand(
        phrase: (j['phrase'] ?? '').toString(),
        does: (j['does'] ?? '').toString(),
        needs: ((j['needs'] as List?) ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        ready: j['ready'] != false,
        hint: (j['hint'] ?? '').toString(),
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
    this.authFields = const <String>[],
    this.configFields = const <String, String>{},
    this.status = '',
  });
  final String id;
  final String name;
  final String iconName;
  final bool isConnected;
  final String? connectMode;

  /// One-line description shown under the connector name (template `.conn-desc`).
  final String description;

  /// Credentials the backend asks for when this integration is attached.
  final List<String> authFields;

  /// Extra settings the backend asks for.
  final Map<String, String> configFields;

  /// The real state the backend reports.
  final String status;

  factory Connector.fromJson(Map<String, dynamic> j) => Connector(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        iconName: (j['icon'] ?? '').toString(),
        isConnected: j['connected'] as bool? ?? false,
        connectMode: j['mode']?.toString(),
        description: (j['description'] ?? '').toString(),
        authFields: ((j['auth_fields'] as List?) ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList(),
        configFields: ((j['config_fields'] as Map?) ?? const <String, dynamic>{})
            .map((k, v) => MapEntry(k.toString(), v.toString())),
        status: (j['status'] ?? '').toString(),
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
        badge: _feedBadge(j),
        text: _feedText(j),
        source: j['source'] != null ? _sourceFrom(j['source'].toString()) : null,
      );
}

/// The backend broadcasts several shapes of live event. They carry the
/// headline in different keys, so the badge is derived from whichever one is
/// present.
String? _feedBadge(Map<String, dynamic> j) {
  final direct = j['badge'];
  if (direct != null) return direct.toString();
  final score = j['importance'] ?? j['score'];
  if (score is num) {
    final value = score.toDouble();
    if (value >= 8) return 'red';
    if (value >= 6) return 'amber';
    return 'low';
  }
  final type = (j['type'] ?? '').toString();
  if (type.contains('priority')) return 'amber';
  if (type.contains('alert')) return 'amber';
  return null;
}

/// The headline of a live event. The classifier sends a summary, the source
/// watchers send the raw text.
String _feedText(Map<String, dynamic> j) {
  for (final key in const ['text', 'summary', 'headline', 'body']) {
    final value = j[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString();
    }
  }
  final group = (j['group_name'] ?? j['group'] ?? '').toString();
  final sender = (j['sender'] ?? '').toString();
  if (group.isNotEmpty && sender.isNotEmpty) {
    return '$sender in $group';
  }
  if (group.isNotEmpty) return group;
  return '';
}


/// A notification captured by the Android NotificationListenerService.
class NotificationEntry {
  const NotificationEntry({
    required this.key,
    required this.package,
    required this.appLabel,
    required this.title,
    required this.body,
    required this.postedAt,
    required this.canReply,
    this.replyLabel = '',
  });

  final String key;
  final String package;
  final String appLabel;
  final String title;
  final String body;
  final DateTime postedAt;
  final bool canReply;
  final String replyLabel;

  factory NotificationEntry.fromJson(Map<String, dynamic> j) {
    final rawTs = j['postedAt'];
    final ts = rawTs is num
        ? DateTime.fromMillisecondsSinceEpoch(rawTs.toInt())
        : DateTime.now();
    return NotificationEntry(
      key: (j['key'] ?? '').toString(),
      package: (j['package'] ?? '').toString(),
      appLabel: (j['appLabel'] ?? j['package'] ?? 'Notification').toString(),
      title: (j['title'] ?? '').toString(),
      body: (j['body'] ?? '').toString(),
      postedAt: ts,
      canReply: j['canReply'] == true,
      replyLabel: (j['replyLabel'] ?? '').toString(),
    );
  }
}
