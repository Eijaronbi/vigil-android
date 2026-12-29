import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';

class ConnectorStatus {
  const ConnectorStatus({
    required this.source,
    required this.label,
    required this.linked,
    this.state = '',
    this.mode = '',
    this.detail = '',
  });

  final String source;
  final String label;
  final bool linked;
  final String state;
  final String mode;
  final String detail;

  factory ConnectorStatus.fromJson(Map<String, dynamic> json) => ConnectorStatus(
        source: (json['source'] ?? '').toString(),
        label: (json['label'] ?? json['source'] ?? '').toString(),
        linked: json['linked'] == true,
        state: (json['state'] ?? '').toString(),
        mode: (json['mode'] ?? '').toString(),
        detail: (json['detail'] ?? '').toString(),
      );
}

class ConnectorChat {
  const ConnectorChat({
    required this.id,
    required this.name,
    required this.isGroup,
    required this.unread,
    required this.lastMessage,
    this.lastTimestamp = '',
  });

  final String id;
  final String name;
  final bool isGroup;
  final int unread;
  final String lastMessage;
  final String lastTimestamp;

  factory ConnectorChat.fromJson(Map<String, dynamic> json) => ConnectorChat(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? json['id'] ?? '').toString(),
        isGroup: json['is_group'] == true,
        unread: (json['unread'] as num?)?.toInt() ?? 0,
        lastMessage: (json['last_message'] ?? '').toString(),
        lastTimestamp: (json['last_timestamp'] ?? '').toString(),
      );
}

class ConnectorMessage {
  const ConnectorMessage({
    required this.chat,
    required this.chatName,
    required this.sender,
    required this.text,
    required this.timestamp,
    required this.fromMe,
  });

  final String chat;
  final String chatName;
  final String sender;
  final String text;
  final String timestamp;
  final bool fromMe;

  factory ConnectorMessage.fromJson(Map<String, dynamic> json) => ConnectorMessage(
        chat: (json['chat'] ?? '').toString(),
        chatName: (json['chat_name'] ?? '').toString(),
        sender: (json['sender_name'] ?? json['sender'] ?? '').toString(),
        text: (json['text'] ?? '').toString(),
        timestamp: (json['timestamp'] ?? '').toString(),
        fromMe: json['from_me'] == true,
      );
}

/// Talks to the backend connector API: one shape for every messaging app.
class ConnectorService {
  ConnectorService({required this.baseUrl, AuthService? auth, http.Client? client})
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

  Uri _u(String path, [Map<String, dynamic>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query ?? {});

  Future<dynamic> _send(String method, String path,
      {Map<String, dynamic>? query, Map<String, dynamic>? body}) async {
    try {
      final uri = _u(path, query);
      final response = method == 'GET'
          ? await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 20))
          : await _client
              .post(uri, headers: _headers, body: jsonEncode(body ?? {}))
              .timeout(const Duration(seconds: 45));
      if (response.statusCode >= 400) {
        debugPrint('vigil connectors $method $path failed: ${response.statusCode}');
        return null;
      }
      if (response.body.isEmpty) return <String, dynamic>{};
      return jsonDecode(response.body);
    } catch (e) {
      debugPrint('vigil connectors $method $path error: $e');
      return null;
    }
  }

  Future<List<ConnectorStatus>> statuses() async {
    final payload = await _send('GET', '/api/connectors');
    if (payload is! Map) return const [];
    final list = payload['connectors'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ConnectorStatus.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<List<ConnectorChat>> chats(String source) async {
    final payload = await _send('GET', '/api/connectors/$source/chats');
    if (payload is! Map) return const [];
    final list = payload['chats'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ConnectorChat.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<List<ConnectorMessage>> messages(
    String source, {
    String? chat,
    int limit = 20,
  }) async {
    final payload = await _send(
      'GET',
      '/api/connectors/$source/messages',
      query: {
        'limit': '$limit',
        if (chat != null && chat.isNotEmpty) 'chat': chat,
      },
    );
    if (payload is! Map) return const [];
    final list = payload['messages'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ConnectorMessage.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<bool> send(String source, String chat, String text) async {
    final payload = await _send(
      'POST',
      '/api/connectors/$source/send',
      body: {'chat': chat, 'text': text},
    );
    return payload is Map && payload['ok'] == true;
  }

  Future<void> markRead(String source, String chat) async {
    await _send('POST', '/api/connectors/$source/read', query: {'chat': chat});
  }

  /// Starts the WhatsApp device-link session and returns the QR and pairing
  /// code the user scans or types in WhatsApp.
  Future<Map<String, dynamic>> linkWhatsApp({String phone = ''}) async {
    final payload = await _send(
      'POST',
      '/api/sources/whatsapp/baileys/connect',
      body: {'pairing_code': phone},
    );
    if (payload is Map) return payload.cast<String, dynamic>();
    return const {};
  }

  Future<Map<String, dynamic>> whatsappStatus() async {
    final payload = await _send('GET', '/api/sources/whatsapp/baileys/status');
    if (payload is Map) return payload.cast<String, dynamic>();
    return const {};
  }

  Future<Map<String, dynamic>> whatsappQr() async {
    final payload = await _send('GET', '/api/sources/whatsapp/baileys/qr');
    if (payload is Map) return payload.cast<String, dynamic>();
    return const {};
  }
}
