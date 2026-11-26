import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/models/models.dart';
import 'package:vigil_app/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia;

  const alert = Alert(platform: 'telegram', title: 'High severity', target: 'ops');

  const sample = Message(
    source: Source.slack,
    groupName: 'sec',
    senderName: 'vigil-app',
    text: 'alert body',
  );

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('service reports unsupported off-Android and show/init no-op', () async {
    final svc = NotificationService();
    expect(svc.supported, isFalse);
    await svc.init();
    await svc.showAlert(alert); // must not throw without a platform channel
  });

  test('onReply without a live api is a graceful no-op returning false', () async {
    final svc = NotificationService();
    final ok = await svc.onReply(sample, 'Understood');
    expect(ok, isFalse);
  });

  test('ReplyViaNotification posts a reply through LiveApiClient.postMessage when live', () async {
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      return http.Response('{}', 200);
    });
    final api = LiveApiClient(Uri.parse('http://x:8002'), httpClient: client);
    final poster = ReplyViaNotification(liveApi: api);
    final ok = await poster.post(sample, 'Ack: investigating');
    expect(ok, isTrue);
    expect(requests, hasLength(1));
    expect(requests.single.url.path, '/api/messages');
    final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(body['source'], 'slack');
    expect(body['group_name'], 'sec');
    expect(body['text'], 'Ack: investigating');
  });

  test('ReplyViaNotification returns false when not live', () async {
    final ok = await ReplyViaNotification().post(sample, 'hi');
    expect(ok, isFalse);
  });
}

