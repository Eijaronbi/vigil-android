import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/api/api_client.dart';

void main() {
  Uri base() => Uri.parse('http://localhost:8010');

  http.Client clientReturning(Object body, {int status = 200}) {
    return MockClient((request) async {
      return http.Response(
        body is String ? body : jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
    });
  }

  test('health reports true when the backend answers 200', () async {
    final api = LiveApiClient(base(), httpClient: clientReturning({'ok': true}));
    expect(await api.health(), isTrue);
  });

  test('health reports false when the backend is unreachable', () async {
    final api = LiveApiClient(
      base(),
      httpClient: MockClient((_) async => throw Exception('offline')),
    );
    expect(await api.health(), isFalse);
  });

  test('getMessages parses the list payload and maps importance_score', () async {
    final api = LiveApiClient(
      base(),
      httpClient: clientReturning([
        {
          'id': 7,
          'source': 'telegram',
          'group_name': 'Team Standup',
          'sender': 'Boss',
          'text': 'release checklist',
          'timestamp': '2026-11-26T16:23:58.572755',
          'importance_score': 9,
        }
      ]),
    );
    final messages = await api.getMessages();
    expect(messages.length, 1);
    expect(messages.first.groupName, 'Team Standup');
    expect(messages.first.senderName, 'Boss');
    expect(messages.first.score, 9);
    expect(messages.first.badge, 'high');
  });

  test('getAlerts parses the alerts envelope into app alert fields', () async {
    final api = LiveApiClient(
      base(),
      httpClient: clientReturning({
        'alerts': [
          {
            'id': 4,
            'kind': 'watch',
            'source': 'whatsapp',
            'target': '+234801000000',
            'label': 'Expect the monthly invoice',
            'enabled': true,
            'repeat': 0,
          }
        ]
      }),
    );
    final alerts = await api.getAlerts();
    expect(alerts.length, 1);
    expect(alerts.first.platform, 'whatsapp');
    expect(alerts.first.title, 'Expect the monthly invoice');
    expect(alerts.first.target, '+234801000000');
    expect(alerts.first.kind, 'watch');
    expect(alerts.first.enabled, isTrue);
  });

  test('getConnectors parses the connectors envelope', () async {
    final api = LiveApiClient(
      base(),
      httpClient: clientReturning({
        'connectors': [
          {
            'id': 'openai',
            'name': 'OpenAI',
            'description': 'OpenAI-compatible provider',
            'category': 'ai',
            'connected': true,
            'status': 'connected',
          }
        ]
      }),
    );
    final connectors = await api.getConnectors();
    expect(connectors.length, 1);
    expect(connectors.first.id, 'openai');
    expect(connectors.first.name, 'OpenAI');
    expect(connectors.first.isConnected, isTrue);
    expect(connectors.first.description, 'OpenAI-compatible provider');
  });

  test('alertsFeed emits real backend items while polling', () async {
    final api = LiveApiClient(
      base(),
      pollInterval: const Duration(milliseconds: 40),
      httpClient: clientReturning({
        'alerts': [
          {'id': 1, 'kind': 'public', 'source': 'reddit', 'target': 'androiddev', 'label': 'r/androiddev'}
        ]
      }),
    );
    final items = <dynamic>[];
    final sub = api.alertsFeed().listen(items.add);
    api.connectAlerts();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    api.disconnectAlerts();
    await sub.cancel();
    expect(items.isNotEmpty, isTrue);
    expect(items.first.text.toString(), contains('reddit'));
  });

  test('modeName reports live', () {
    expect(LiveApiClient(base()).modeName(), 'live');
  });
}
