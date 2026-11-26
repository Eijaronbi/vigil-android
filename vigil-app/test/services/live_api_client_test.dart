import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/api/api_client.dart';

void main() {
  test('getMessages parses a list of messages', () async {
    final client = MockClient((req) async => http.Response(jsonEncode([
          {'id': 1, 'source': 'telegram', 'group_name': 'sales', 'sender': '@p',
            'text': 'hi', 'timestamp': '2026-01-01T00:00:00Z', 'importance_score': 9},
        ]), 200));
    final api = LiveApiClient(Uri.parse('http://x:8002'),
        httpClient: client);
    final msgs = await api.getMessages();
    expect(msgs, hasLength(1));
    expect(msgs.first.groupName, 'sales');
    expect(msgs.first.id, '1'); // int -> String
  });

  test('dashboardStats parses totals', () async {
    final client = MockClient((req) async =>
        http.Response(jsonEncode({'total_messages': 42, 'latest_timestamp': null}), 200));
    final api = LiveApiClient(Uri.parse('http://x:8002'), httpClient: client);
    final stats = await api.dashboardStats();
    expect(stats['total_messages'], 42);
  });
}

