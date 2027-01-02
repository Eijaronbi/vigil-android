import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/agent_loop_service.dart';
import 'package:vigil_app/services/agent_turn.dart';
import 'package:vigil_app/services/command_centre.dart';

class FakeBridge implements CommandBridge {
  FakeBridge({this.turn});

  final AgentTurn? turn;
  final List<AgentTurnRequest> requests = [];

  @override
  Future<String> statusLine() async => 'ok';

  @override
  Future<String> digest() async => 'nothing new';

  @override
  Future<String> searchMessages(String query) async => 'no match';

  @override
  Future<String> agentTask(String connectorId, String task) async => '$connectorId:$task';

  @override
  Future<bool> setAlertsPaused(bool paused) async => false;

  @override
  Future<Interpretation?> interpret(String transcript,
      {required List<String> capabilities, required Map<String, dynamic> context}) async {
    return null;
  }

  @override
  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async {
    requests.add(request);
    return turn;
  }
}

class FakeRunner implements AgentStepRunner {
  final List<AgentStep> runSteps = [];

  @override
  Future<AgentObservation> observe() async => const AgentObservation();

  @override
  Future<AgentStepResult> run(AgentStep step) async {
    runSteps.add(step);
    return const AgentStepResult(ok: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('explicit targets take precedence over generic device commands', () async {
    final centre = CommandCentre(bridge: FakeBridge());
    expect((await centre.run('Ask Codex to open README.md')).spoken, 'codex:open README.md');
    expect((await centre.run('Claude Code review PR')).spoken, 'claude:review PR');
    expect((await centre.run('Slack status')).spoken, 'slack:status');
    expect((await centre.run('Open Claw list workflows')).spoken, 'openclaw:list workflows');
  });

  group('looksCompound', () {
    test('a single action stays deterministic', () {
      expect(CommandCentre.looksCompound('open whatsapp'), isFalse);
      expect(CommandCentre.looksCompound('torch on'), isFalse);
      expect(CommandCentre.looksCompound('volume up'), isFalse);
    });

    test('two actions are compound', () {
      expect(CommandCentre.looksCompound('open whatsapp and tap search'), isTrue);
      expect(CommandCentre.looksCompound('open whatsapp then scroll down'), isTrue);
    });

    test('a messaging request is compound', () {
      expect(CommandCentre.looksCompound('tell david paul good morning'), isTrue);
      expect(CommandCentre.looksCompound('send a message to david'), isTrue);
    });
  });

  group('CommandCentre agent plan route', () {
    test('a compound request goes to the agent loop', () async {
      final bridge = FakeBridge(
        turn: const AgentTurn(
          action: AgentAction.plan,
          goal: 'message David',
          spoken: 'Opening WhatsApp.',
          steps: [
            AgentStep(action: AgentStepAction.openApp, label: 'WhatsApp'),
          ],
        ),
      );
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: _BridgePlanner(bridge), runner: runner);
      final centre = CommandCentre(bridge: bridge, agentLoop: loop);

      final result = await centre.run('tell david paul good morning');

      expect(result.handled, isTrue);
      expect(result.mode, 'agent_plan');
      expect(result.spoken, 'Opening WhatsApp.');
      expect(runner.runSteps.single.action, AgentStepAction.openApp);
    });

    test('a gated plan asks for confirmation instead of sending', () async {
      final bridge = FakeBridge(
        turn: const AgentTurn(
          action: AgentAction.plan,
          goal: 'message David',
          spoken: 'Working on it.',
          steps: [
            AgentStep(
              action: AgentStepAction.sendMessage,
              contact: 'David Paul',
              text: 'good morning',
            ),
          ],
        ),
      );
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: _BridgePlanner(bridge), runner: runner);
      final centre = CommandCentre(bridge: bridge, agentLoop: loop);

      final result = await centre.run('tell david paul good morning');

      expect(result.outcome, CommandOutcome.needsConfirm);
      expect(result.needsConfirm, isTrue);
      expect(result.spoken, contains('David Paul'));
      expect(runner.runSteps, isEmpty);
    });

    test('a clarification comes back as a spoken question', () async {
      final bridge = FakeBridge(
        turn: const AgentTurn(
          action: AgentAction.clarify,
          goal: 'message someone',
          spoken: 'Which contact should I message?',
          question: 'Which contact should I message?',
        ),
      );
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: _BridgePlanner(bridge), runner: runner);
      final centre = CommandCentre(bridge: bridge, agentLoop: loop);

      final result = await centre.run('tell them good morning');

      expect(result.outcome, CommandOutcome.answered);
      expect(result.spoken, 'Which contact should I message?');
    });

    test('the agent plan is not used for plain commands', () async {
      final bridge = FakeBridge();
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: _BridgePlanner(bridge), runner: runner);
      final centre = CommandCentre(bridge: bridge, agentLoop: loop);

      final result = await centre.run('play music');

      expect(result.mode, 'music');
      expect(bridge.requests, isEmpty);
    });
  });
}

class _BridgePlanner implements AgentPlanner {
  _BridgePlanner(this.bridge);

  final FakeBridge bridge;

  @override
  Future<AgentTurn?> plan(AgentTurnRequest request) async {
    return bridge.agentTurn(request);
  }
}
