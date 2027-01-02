// lib/services/agent_server_service.dart
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';
import 'agent_turn.dart';
import 'command_centre.dart';

class AgentServer {
  const AgentServer({
    required this.connectorId,
    required this.name,
    required this.description,
    required this.connected,
    this.docsUrl = '',
  });

  final String connectorId;
  final String name;
  final String description;
  final bool connected;
  final String docsUrl;

  factory AgentServer.fromJson(Map<String, dynamic> json) => AgentServer(
        connectorId: (json['connector_id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        connected: json['connected'] == true,
        docsUrl: (json['docs_url'] ?? '').toString(),
      );
}

class AgentSession {
  const AgentSession({
    required this.id,
    required this.title,
    this.kind = '',
    this.updated = '',
  });

  final String id;
  final String title;
  final String kind;
  final String updated;

  factory AgentSession.fromJson(Map<String, dynamic> json) => AgentSession(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        kind: (json['kind'] ?? '').toString(),
        updated: (json['updated'] ?? '').toString(),
      );
}

class AgentAnswer {
  const AgentAnswer({
    required this.spoken,
    required this.reply,
    required this.sessionId,
    required this.connectorId,
    this.needsSetup = false,
  });

  final String spoken;
  final String reply;
  final String sessionId;
  final String connectorId;
  final bool needsSetup;

  factory AgentAnswer.fromJson(Map<String, dynamic> json) => AgentAnswer(
        spoken: (json['spoken'] ?? json['reply'] ?? '').toString(),
        reply: (json['reply'] ?? '').toString(),
        sessionId: (json['session_id'] ?? '').toString(),
        connectorId: (json['connector_id'] ?? '').toString(),
        needsSetup: json['needs_setup'] == true,
      );
}

class AgentServerService {
  AgentServerService({required this.baseUrl, AuthService? auth, http.Client? client})
      : _auth = auth,
        _client = client ?? http.Client();

  final String baseUrl;
  final AuthService? _auth;
  final http.Client _client;

  Map<String, String> get _headers {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final auth = _auth;
    if (auth != null) headers.addAll(auth.authHeaders);
    return headers;
  }

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  Future<dynamic> _send(String method, String path, [Map<String, dynamic>? body]) async {
    try {
      final uri = _u(path);
      final response = method == 'GET'
          ? await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 20))
          : method == 'DELETE'
              ? await _client.delete(uri, headers: _headers).timeout(const Duration(seconds: 20))
              : await _client
              .post(uri, headers: _headers, body: jsonEncode(body ?? {}))
              .timeout(const Duration(seconds: 120));
      if (response.statusCode >= 400) {
        debugPrint('vigil agents $method $path failed: ${response.statusCode}');
        return null;
      }
      if (response.body.isEmpty) return <String, dynamic>{};
      return jsonDecode(response.body);
    } catch (e) {
      debugPrint('vigil agents $method $path error: $e');
      return null;
    }
  }

  Future<List<AgentServer>> servers() async {
    final payload = await _send('GET', '/api/agents');
    if (payload is! Map) return const [];
    final list = payload['servers'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => AgentServer.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<bool> connect({
    required String connectorId,
    required String serverUrl,
    String authStyle = 'none',
    String token = '',
    String model = '',
    String workspace = '',
    bool allowPrivateNetwork = false,
  }) async {
    final payload = await _send('POST', '/api/agents/servers', {
      'connector_id': connectorId,
      'base_url': serverUrl,
      'auth_style': authStyle,
      'token': token,
      'model': model,
      'workspace': workspace,
      'allow_private_network': allowPrivateNetwork,
    });
    return payload is Map && payload['connected'] == true;
  }

  Future<bool> disconnect(String connectorId) async {
    final payload = await _send('DELETE', '/api/agents/servers/$connectorId');
    return payload is Map && payload['disconnected'] == true;
  }

  Future<List<AgentSession>> sessions(String connectorId) async {
    final payload = await _send('GET', '/api/agents/servers/$connectorId/sessions');
    if (payload is! Map) return const [];
    final list = payload['sessions'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => AgentSession.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<AgentAnswer> ask(String text, {String connectorId = '', String sessionId = ''}) async {
    final payload = await _send('POST', '/api/agents/ask', {
      'text': text,
      'connector_id': connectorId,
      'session_id': sessionId,
    });
    if (payload is! Map) {
      return const AgentAnswer(
        spoken: 'I could not reach the agent server.',
        reply: '',
        sessionId: '',
        connectorId: '',
      );
    }
    return AgentAnswer.fromJson(payload.cast<String, dynamic>());
  }

  Future<Interpretation?> interpret(
    String transcript, {
    required List<String> capabilities,
    required Map<String, dynamic> context,
  }) async {
    final payload = await _send('POST', '/api/voice/interpret', {
      'transcript': transcript,
      'capabilities': capabilities,
      'context': context,
      'interactive': context['interactive'] == true,
    });
    if (payload is! Map) return null;
    return Interpretation.fromJson(payload.cast<String, dynamic>());
  }

  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async {
    final payload = await _send('POST', '/api/voice/turn', request.toJson());
    if (payload is! Map) return null;
    return AgentTurn.fromJson(payload.cast<String, dynamic>());
  }

  /// Asks the backend model which track in the phone's own library is closest
  /// to what was said. The library travels with the request so the answer is
  /// always about a file that actually exists on this phone.
  Future<SongMatch?> matchSong(
    String query,
    List<Map<String, dynamic>> library,
  ) async {
    final payload = await _send('POST', '/api/voice/match-song', {
      'query': query,
      'library': library
          .map((row) => {
                'id': row['id'],
                'title': row['title'],
                'artist': row['artist'],
                'album': row['album'],
              })
          .toList(),
    });
    if (payload is! Map) return null;
    final id = (payload['id'] as num?)?.toInt();
    final title = (payload['title'] ?? '').toString();
    if (id == null || title.isEmpty) return null;
    final rawAlternatives = payload['alternatives'];
    final alternatives = rawAlternatives is List
        ? rawAlternatives.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return SongMatch(
      id: id,
      title: title,
      artist: (payload['artist'] ?? '').toString(),
      alternatives: alternatives,
      source: (payload['source'] ?? '').toString(),
    );
  }

  Future<String> providers() async {
    final payload = await _send('GET', '/api/agents/providers');
    if (payload is! Map) return '';
    final list = payload['providers'];
    if (list is! List || list.isEmpty) return '';
    final first = list.first;
    if (first is Map) {
      return '${first['name'] ?? ''} ${first['model'] ?? ''}'.trim();
    }
    return '';
  }
}

/// Bridges the command centre to the agent servers the user brought.
class AgentCommandBridge implements CommandBridge {
  AgentCommandBridge({required this.agents});

  final AgentServerService agents;

  @override
  Future<String> statusLine() async {
    final servers = await agents.servers();
    if (servers.isEmpty) return 'No agent server connected.';
    final live = servers.where((s) => s.connected).map((s) => s.name).join(', ');
    return live.isEmpty
        ? 'No agent server connected yet.'
        : 'Agent servers connected: $live.';
  }

  @override
  Future<String> digest() async {
    final servers = await agents.servers();
    final connected = servers.where((s) => s.connected).toList();
    if (connected.isEmpty) return 'No agent server connected.';
    final lines = <String>[];
    for (final server in connected) {
      final sessions = await agents.sessions(server.connectorId);
      if (sessions.isEmpty) {
        lines.add('${server.name}: no sessions.');
      } else {
        final first = sessions.first;
        lines.add('${server.name}: ${sessions.length} session(s), latest "${first.title}".');
      }
    }
    return lines.join(' ');
  }

  @override
  Future<String> searchMessages(String query) async {
    final servers = await agents.servers();
    for (final server in servers.where((s) => s.connected)) {
      final sessions = await agents.sessions(server.connectorId);
      for (final session in sessions) {
        if (session.title.toLowerCase().contains(query.toLowerCase())) {
          return 'Found session "${session.title}" on ${server.name}.';
        }
      }
    }
    return 'No agent session matched "$query".';
  }

  @override
  Future<String> agentTask(String connectorId, String task) async {
    final operation = CommandCentre.normalize(task);
    if (operation == 'status' && connectorId.isNotEmpty) {
      final result = await agents._send('GET', '/api/connectors');
      if (result is Map && result['connectors'] is List) {
        for (final item in result['connectors'] as List) {
          if (item is Map && item['source'] == connectorId) {
            return '${item['label']}: ${item['linked'] == true ? 'linked' : 'not linked'}.';
          }
        }
      }
      return 'I could not verify that connection.';
    }
    if (connectorId == 'openclaw' || connectorId == 'n8n') {
      if (operation != 'list workflows') return 'Try list workflows. Writes need approval.';
      final result = await agents._send('POST', '/api/integrations/$connectorId/execute',
          {'operation': 'workflows.list', 'params': {'limit': 10}});
      if (result is! Map || result['ok'] != true || result['data'] is! List) {
        return 'I could not list workflows. Check your gateway connection.';
      }
      final names = (result['data'] as List).whereType<Map>().map((w) => w['name']).whereType<String>().take(10);
      return names.isEmpty ? 'No workflows found.' : names.join(', ');
    }
    final answer = await agents.ask(task, connectorId: connectorId);
    return answer.spoken;
  }

  @override
  Future<bool> setAlertsPaused(bool paused) async => false;

  @override
  Future<Interpretation?> interpret(
    String transcript, {
    required List<String> capabilities,
    required Map<String, dynamic> context,
  }) async {
    return agents.interpret(
      transcript,
      capabilities: capabilities,
      context: context,
    );
  }

  @override
  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async {
    return agents.agentTurn(request);
  }
}
