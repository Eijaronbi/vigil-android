import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/agent_turn.dart';
import 'package:vigil_app/services/command_centre.dart';

class _InterpretBridge implements CommandBridge {
  _InterpretBridge({required this.intent, this.reply});

  final String intent;
  final String? reply;
  int interpretCalls = 0;

  @override
  Future<String> statusLine() async => 'ok';

  @override
  Future<String> digest() async => 'nothing new';

  @override
  Future<String> searchMessages(String query) async => 'no match';

  @override
  Future<String> agentTask(String connectorId, String task) async => 'done';

  @override
  Future<bool> setAlertsPaused(bool paused) async => false;

  @override
  Future<Interpretation?> interpret(String transcript,
      {required List<String> capabilities,
      required Map<String, dynamic> context}) async {
    interpretCalls++;
    return Interpretation(
      intent: intent,
      confidence: 0.9,
      reply: reply,
    );
  }

  @override
  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('llm replay', () {
    test('a replayed intent that no route handles does not recurse',
        () async {
      final bridge = _InterpretBridge(intent: 'schedule_reminder');
      final centre = CommandCentre(bridge: bridge);

      final result = await centre.run('remind me at three');

      expect(bridge.interpretCalls, 1,
          reason: 'the llm route replayed itself');
      expect(result.outcome, CommandOutcome.unknown);
    });

    test('a replayed intent that a vigil route handles runs once', () async {
      final bridge = _InterpretBridge(intent: 'status');
      final centre = CommandCentre(bridge: bridge);

      final result = await centre.run('how are things');

      expect(bridge.interpretCalls, 1);
      expect(result.handled, isTrue);
    });

    test('a direct reply is spoken without a replay', () async {
      final bridge = _InterpretBridge(intent: 'noop', reply: 'Nothing to do.');
      final centre = CommandCentre(bridge: bridge);

      final result = await centre.run('what is the meaning of life');

      expect(bridge.interpretCalls, 1);
      expect(result.outcome, CommandOutcome.answered);
      expect(result.spoken, 'Nothing to do.');
    });
  });
}
