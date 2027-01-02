import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/services/agent_server_service.dart';
import 'package:vigil_app/services/command_centre.dart';
import 'package:vigil_app/services/device_capability_service.dart';

class _Device extends DeviceCapabilityService {
  String? launched;
  @override
  Future<bool> launchApp(String packageName) async {
    launched = packageName;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('PC command only launches client and requests approval', () async {
    final device = _Device();
    final response = await CommandCentre(capabilities: device).run('control my PC');
    expect(device.launched, 'com.carriez.flutter_hbb');
    expect(response.spoken, contains('approve'));
  });

  test('named gateway, live status lookup and DELETE use exact routes', () async {
    final calls = <String>[];
    final agents = AgentServerService(baseUrl: 'https://example.test', client: MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.method == 'DELETE') return http.Response('{"disconnected":true}', 200);
      if (req.method == 'GET') {
        return http.Response('{"connectors":[{"source":"slack","label":"Slack","linked":false}]}', 200);
      }
      final body = jsonDecode(req.body) as Map;
      return http.Response(jsonEncode({'ok': body['operation'] == 'workflows.list', 'data': [{'name':'Daily'}]}), 200);
    }));
    final centre = CommandCentre(bridge: AgentCommandBridge(agents: agents));
    expect((await centre.run('Slack status')).spoken, 'Slack: not linked.');
    expect((await centre.run('n8n list workflows')).spoken, 'Daily');
    expect((await centre.run('OpenClaw run Daily')).spoken, contains('approval'));
    expect(await agents.disconnect('codex'), isTrue);
    expect(calls, ['GET /api/connectors', 'POST /api/integrations/n8n/execute', 'DELETE /api/agents/servers/codex']);
  });
}
