import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:vigil_app/services/agent_loop_service.dart';
import 'package:vigil_app/services/agent_turn.dart';
import 'package:vigil_app/services/connector_service.dart';

class _StubConnectorClient extends http.BaseClient {
  _StubConnectorClient(this.routes);

  final Map<String, Object> routes;
  final List<String> calls = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final key = '${request.method} ${request.url.path}';
    calls.add(key);
    final body = routes[key];
    if (body == null) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'error': 'not found'}))),
        404,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

class _FakeDeviceRunner implements AgentStepRunner {
  @override
  Future<AgentObservation> observe() async => const AgentObservation();

  @override
  Future<AgentStepResult> run(AgentStep step) async =>
      const AgentStepResult(ok: true);
}

class _FakePlanner implements AgentPlanner {
  _FakePlanner(this.turns);

  final List<AgentTurn> turns;
  final List<AgentTurnRequest> requests = [];
  int _index = 0;

  @override
  Future<AgentTurn?> plan(AgentTurnRequest request) async {
    requests.add(request);
    if (_index >= turns.length) return null;
    return turns[_index++];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('connector steps', () {
    test('a send_chat step is parsed from the plan', () {
      final turn = AgentTurn.fromJson({
        'action': 'plan',
        'goal': 'text David',
        'spoken': 'Sending.',
        'steps': [
          {
            'action': 'send_chat',
            'source': 'whatsapp',
            'chat': 'David Paul',
            'text': 'on my way',
          },
        ],
      });

      expect(turn.steps, hasLength(1));
      final step = turn.steps.first;
      expect(step.action, AgentStepAction.sendChatMessage);
      expect(step.source, 'whatsapp');
      expect(step.chat, 'David Paul');
      expect(step.text, 'on my way');
      expect(step.needsConfirmation, isTrue);
    });

    test('a send_chat step asks for confirmation before sending', () async {
      final client = _StubConnectorClient({
        'POST /api/connectors/whatsapp/send': {'ok': true},
      });
      final service = ConnectorService(
        baseUrl: 'http://localhost',
        client: client,
      );
      final planner = _FakePlanner([
        AgentTurn(
          action: AgentAction.plan,
          goal: 'text David',
          spoken: 'Sending.',
          steps: const [
            AgentStep(
              action: AgentStepAction.sendChatMessage,
              source: 'whatsapp',
              chat: 'David Paul',
              text: 'on my way',
            ),
          ],
        ),
      ]);
      final loop = AgentLoopService(
        planner: planner,
        runner: ConnectorAgentStepRunner(
          connectors: service,
          device: _FakeDeviceRunner(),
        ),
      );

      final result = await loop.handle('tell david paul on my way');

      expect(result.confirm, isTrue);
      expect(result.spoken, contains('David Paul'));
      expect(result.spoken, contains('WhatsApp'));
      expect(client.calls, isEmpty);
    });

    test('confirming sends the message through the connector', () async {
      final client = _StubConnectorClient({
        'POST /api/connectors/whatsapp/send': {'ok': true},
      });
      final service = ConnectorService(
        baseUrl: 'http://localhost',
        client: client,
      );
      final planner = _FakePlanner([
        AgentTurn(
          action: AgentAction.plan,
          goal: 'text David',
          spoken: 'Sending.',
          steps: const [
            AgentStep(
              action: AgentStepAction.sendChatMessage,
              source: 'whatsapp',
              chat: 'David Paul',
              text: 'on my way',
            ),
          ],
        ),
      ]);
      final loop = AgentLoopService(
        planner: planner,
        runner: ConnectorAgentStepRunner(
          connectors: service,
          device: _FakeDeviceRunner(),
        ),
      );

      await loop.handle('tell david paul on my way');
      final done = await loop.confirmPendingStep();

      expect(done.done, isTrue);
      expect(done.spoken, contains('Sent to David Paul on WhatsApp'));
      expect(client.calls, contains('POST /api/connectors/whatsapp/send'));
    });

    test('reading a chat speaks the messages', () async {
      final client = _StubConnectorClient({
        'GET /api/connectors/whatsapp/messages': {
          'messages': [
            {
              'chat': '123@s.whatsapp.net',
              'chat_name': 'David Paul',
              'sender_name': 'David Paul',
              'text': 'are you coming?',
              'timestamp': '2026-01-01T10:00:00',
              'from_me': false,
            },
          ],
        },
      });
      final service = ConnectorService(
        baseUrl: 'http://localhost',
        client: client,
      );
      final planner = _FakePlanner([
        AgentTurn(
          action: AgentAction.plan,
          goal: 'read David',
          spoken: 'Checking.',
          steps: const [
            AgentStep(
              action: AgentStepAction.readChats,
              source: 'whatsapp',
              chat: 'David Paul',
            ),
          ],
        ),
      ]);
      final loop = AgentLoopService(
        planner: planner,
        runner: ConnectorAgentStepRunner(
          connectors: service,
          device: _FakeDeviceRunner(),
        ),
      );

      final result = await loop.handle('what did david say');

      expect(result.done, isTrue);
      expect(result.spoken, contains('are you coming?'));
    });

    test('the planner is told which messaging apps are connected', () async {
      final client = _StubConnectorClient({});
      final service = ConnectorService(
        baseUrl: 'http://localhost',
        client: client,
      );
      final planner = _FakePlanner([
        AgentTurn(action: AgentAction.answer, spoken: 'ok'),
      ]);
      final loop = AgentLoopService(
        planner: planner,
        runner: ConnectorAgentStepRunner(
          connectors: service,
          device: _FakeDeviceRunner(),
        ),
        connectorStatuses: const [
          ConnectorStatus(
            source: 'whatsapp',
            label: 'WhatsApp',
            linked: true,
          ),
          ConnectorStatus(
            source: 'telegram',
            label: 'Telegram',
            linked: false,
          ),
        ],
      );

      await loop.handle('hello');

      final sent = planner.requests.first.connectors;
      expect(sent, hasLength(2));
      expect(sent.first['source'], 'whatsapp');
      expect(sent.first['linked'], isTrue);
      expect(sent.last['linked'], isFalse);
    });
  });
}
