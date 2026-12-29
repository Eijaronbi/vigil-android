import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/feed_client.dart';

abstract class ApiClient {
  Future<bool> health();
  Future<List<Message>> getMessages();
  Future<List<Alert>> getAlerts();
  Future<List<Connector>> getConnectors();
  Future<List<Channel>> getChannels();
  Future<Map<String, dynamic>> connectChannel(
    String id, {
    String mode = '',
    Map<String, String> fields = const {},
  });
  Future<void> disconnectChannel(String id);
  Future<List<VoiceCommand>> getVoiceCommands();
  Future<Map<String, dynamic>> dashboardStats();
  Future<Map<String, dynamic>> connectIntegration(
    String id, {
    Map<String, String> secrets = const {},
    Map<String, String> config = const {},
  });
  Future<void> disconnectIntegration(String id);
  Stream<String> streamChat(String message);
  Future<Map<String, dynamic>> adminOverview();
  Future<List<Map<String, dynamic>>> adminUsers();
  Stream<FeedItem> alertsFeed();
  void connectAlerts();
  void disconnectAlerts();
  void closeLiveFeed();
  String modeName();
}

class LiveApiClient implements ApiClient {
  LiveApiClient(this._base,
      {AuthService? auth, http.Client? httpClient, this.pollInterval = const Duration(seconds: 5)})
      : _auth = auth,
        _http = httpClient ?? http.Client();
  final Uri _base;
  final AuthService? _auth;

  String get baseUrl => _base.toString().replaceAll(RegExp(r'/$'), '');
  final http.Client _http;
  final Duration pollInterval;
  final _feedController = StreamController<FeedItem>.broadcast();
  Timer? _ticker;
  FeedClient? _feedClient;
  final Set<String> _seenAlerts = <String>{};
  final Set<String> _seenMessages = <String>{};

  Map<String, String> get _headers {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (_auth != null) h.addAll(_auth.authHeaders);
    return h;
  }

  Uri _u(String path, [Map<String, dynamic>? q]) =>
      _base.resolve(path).replace(queryParameters: q ?? {});

  Future<dynamic> _getJson(String path, [Map<String, dynamic>? q]) async {
    try {
      final r = await _http
          .get(_u(path, q), headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      return jsonDecode(r.body);
    } catch (e) {
      debugPrint('vigil live GET $path failed: $e');
      return null;
    }
  }

  List<dynamic> _asList(dynamic payload, String key) {
    if (payload is List) return payload;
    if (payload is Map && payload[key] is List) return payload[key] as List;
    return const <dynamic>[];
  }

  @override
  Future<bool> health() async {
    try {
      final r = await _http
          .get(_u('/api/health'))
          .timeout(const Duration(seconds: 3));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Message>> getMessages() async {
    final payload = await _getJson('/api/messages', {'limit': '100'});
    return _asList(payload, 'messages').map(_messageFromJson).toList();
  }

  Message _messageFromJson(dynamic raw) {
    final j = (raw as Map).cast<String, dynamic>();
    final normalized = Map<String, dynamic>.from(j);
    normalized['score'] = j['score'] ?? j['importance_score'] ?? j['importance'];
    normalized['group_name'] = j['group_name'] ?? j['group'] ?? '';
    normalized['sender'] = j['sender'] ?? j['sender_name'] ?? '';
    return Message.fromJson(normalized);
  }

  Future<void> postMessage(
      {required String source,
      required String groupName,
      required String text}) async {
    try {
      await _http.post(_u('/api/messages'),
          headers: _headers,
          body: jsonEncode({
            'source': source,
            'group_name': groupName,
            'sender': 'vigil-app',
            'text': text
          }));
    } catch (e) {
      debugPrint('vigil live POST /api/messages failed: $e');
    }
  }

  /// Admin space counters, including the shared model pool.
  Future<Map<String, dynamic>> adminOverview() async {
    final payload = await _getJson('/api/admin/overview');
    if (payload is Map) return payload.cast<String, dynamic>();
    return {};
  }

  /// The people using this installation.
  Future<List<Map<String, dynamic>>> adminUsers() async {
    final payload = await _getJson('/api/admin/users');
    return _asList(payload, 'users')
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
  }

  Future<Map<String, dynamic>> dashboardStats() async {
    final payload = await _getJson('/api/dashboard/stats');
    if (payload is Map) return payload.cast<String, dynamic>();
    return {};
  }

  @override
  Future<List<Alert>> getAlerts() async {
    final payload = await _getJson('/api/alerts');
    return _asList(payload, 'alerts').map(_alertFromJson).toList();
  }

  Alert _alertFromJson(dynamic raw) {
    final j = (raw as Map).cast<String, dynamic>();
    final normalized = Map<String, dynamic>.from(j);
    normalized['platform'] = j['platform'] ?? j['source'] ?? 'telegram';
    normalized['title'] = j['title'] ?? j['label'] ?? '';
    normalized['target'] = j['target'] ?? j['target_id'] ?? '';
    normalized['repeat_minutes'] = j['repeat_minutes'] ?? j['repeat'] ?? 1;
    normalized['kind'] = j['kind'] ?? 'watch';
    return Alert.fromJson(normalized);
  }

  Future<List<Alert>> getTargets() async {
    final payload = await _getJson('/api/targets');
    return _asList(payload, 'targets').map(_alertFromJson).toList();
  }

  @override
  Future<List<Connector>> getConnectors() async {
    final payload = await _getJson('/api/integrations');
    return _asList(payload, 'connectors').map(_connectorFromJson).toList();
  }

  Connector _connectorFromJson(dynamic raw) {
    final j = (raw as Map).cast<String, dynamic>();
    final normalized = Map<String, dynamic>.from(j);
    normalized['icon'] = j['icon'] ?? j['category'] ?? '';
    normalized['mode'] = j['mode'] ?? j['category'];
    normalized['connected'] = j['connected'] ?? j['status'] == 'connected';
    return Connector.fromJson(normalized);
  }

  @override
  Future<List<Channel>> getChannels() async {
    final payload = await _getJson('/api/connectors');
    return _asList(payload, 'connectors')
        .whereType<Map>()
        .map((raw) => Channel.fromJson(raw.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> connectChannel(
    String id, {
    String mode = '',
    Map<String, String> fields = const {},
  }) async {
    final body = <String, dynamic>{'mode': mode, ...fields};
    try {
      final r = await _http
          .post(_u('/api/connectors/$id/connect'),
              headers: _headers, body: jsonEncode(body))
          .timeout(const Duration(seconds: 45));
      if (r.statusCode >= 400) {
        String msg = 'Connect failed (${r.statusCode})';
        try {
          final d = jsonDecode(r.body);
          if (d is Map && d['detail'] != null) msg = d['detail'].toString();
        } catch (_) {}
        return {'connected': false, 'error': msg};
      }
      if (r.body.isEmpty) return <String, dynamic>{'connected': true};
      final decoded = jsonDecode(r.body);
      return decoded is Map
          ? decoded.cast<String, dynamic>()
          : <String, dynamic>{'connected': true};
    } catch (e) {
      return {'connected': false, 'error': e.toString()};
    }
  }

  @override
  Future<void> disconnectChannel(String id) async {
    try {
      await _http
          .post(_u('/api/connectors/$id/disconnect'), headers: _headers)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('vigil live disconnect $id failed: $e');
    }
  }

  @override
  Future<List<VoiceCommand>> getVoiceCommands() async {
    final payload = await _getJson('/api/voice/commands');
    return _asList(payload, 'commands')
        .whereType<Map>()
        .map((raw) => VoiceCommand.fromJson(raw.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> connectIntegration(
    String id, {
    Map<String, String> secrets = const {},
    Map<String, String> config = const {},
  }) async {
    try {
      final r = await _http
          .post(_u('/api/integrations/$id/connect'),
              headers: _headers,
              body: jsonEncode({'config': config, 'secrets': secrets}))
          .timeout(const Duration(seconds: 45));
      if (r.statusCode >= 400) {
        String msg = 'Connect failed (${r.statusCode})';
        try {
          final d = jsonDecode(r.body);
          if (d is Map && d['detail'] != null) msg = d['detail'].toString();
        } catch (_) {}
        return {'connected': false, 'error': msg};
      }
      return {'connected': true};
    } catch (e) {
      return {'connected': false, 'error': e.toString()};
    }
  }

  @override
  Future<void> disconnectIntegration(String id) async {
    try {
      await _http
          .post(_u('/api/integrations/$id/disconnect'), headers: _headers)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('vigil live disconnect integration $id failed: $e');
    }
  }

  @override
  Stream<String> streamChat(String message) async* {
    http.StreamedResponse? response;
    try {
      final request = http.Request('POST', _u('/api/chat/stream'))
        ..headers.addAll(_headers)
        ..body = jsonEncode({'message': message});
      response = await _http.send(request).timeout(const Duration(seconds: 60));
    } catch (e) {
      debugPrint('vigil live stream failed: $e');
      yield 'error: $e';
      return;
    }
    if (response.statusCode != 200) {
      yield 'error: the server refused the stream (${response.statusCode})';
      return;
    }
    var buffer = '';
    await for (final chunk in response.stream.transform(utf8.decoder)) {
      buffer += chunk;
      var index = buffer.indexOf('\n\n');
      while (index >= 0) {
        final raw = buffer.substring(0, index);
        buffer = buffer.substring(index + 2);
        for (final line in raw.split('\n')) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]') return;
          try {
            final parsed = jsonDecode(data);
            if (parsed is Map && parsed['delta'] != null) {
              yield parsed['delta'].toString();
            } else if (parsed is Map && parsed['error'] != null) {
              yield 'error: ${parsed['message'] ?? parsed['error']}';
            }
          } catch (_) {}
        }
        index = buffer.indexOf('\n\n');
      }
    }
  }

  @override
  Stream<FeedItem> alertsFeed() => _feedController.stream;

  @override
  void connectAlerts() {
    _ticker ??= Timer.periodic(pollInterval, (_) => _pollFeed());
  }

  @override
  void disconnectAlerts() {
    _ticker?.cancel();
    _ticker = null;
    closeLiveFeed();
  }

  Future<void> _pollFeed() async {
    final alerts = await getAlerts();
    for (final alert in alerts) {
      final key = 'alert:${alert.id}:${alert.target}';
      if (_seenAlerts.add(key)) {
        _feedController.add(FeedItem(
          ts: DateTime.now(),
          type: 'alert',
          badge: alert.kind,
          text: '${alert.platform}: ${alert.title.isEmpty ? alert.target : alert.title}',
        ));
      }
    }
    final messages = await getMessages();
    for (final message in messages.take(5)) {
      final key = 'message:${message.id}';
      if (_seenMessages.add(key)) {
        _feedController.add(FeedItem(
          ts: DateTime.now(),
          type: 'message',
          badge: message.badge,
          text: '${message.senderName}: ${message.text}',
        ));
      }
    }
  }

  Stream<FeedItem> liveFeed() {
    final token = _auth?.token;
    final base = _base
        .replace(scheme: _base.scheme == 'https' ? 'wss' : 'ws')
        .toString();
    final wsUrl = token == null ? '$base/ws' : '$base/ws?token=$token';
    _feedClient?.close();
    final fc = FeedClient(wsUrl);
    _feedClient = fc;
    fc.start();
    return fc.stream().map((m) => FeedItem.fromJson(m));
  }

  /// Closes the live WebSocket so it stops reconnecting.
  void closeLiveFeed() {
    _feedClient?.close();
    _feedClient = null;
  }

  @override
  String modeName() => 'live';
}
