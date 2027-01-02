import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/agent_loop_service.dart';
import 'package:vigil_app/services/agent_turn.dart';

class FakePlanner implements AgentPlanner {
  FakePlanner(this.turns);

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

class FakeRunner implements AgentStepRunner {
  final List<AgentStep> runSteps = [];
  final List<bool> results;
  AgentObservation observation;

  FakeRunner({List<bool>? results, this.observation = const AgentObservation()})
      : results = results ?? [];

  @override
  Future<AgentObservation> observe() async => observation;

  @override
  Future<AgentStepResult> run(AgentStep step) async {
    runSteps.add(step);
    if (results.isEmpty) return const AgentStepResult(ok: true);
    final index = runSteps.length - 1;
    final ok = index < results.length ? results[index] : true;
    return AgentStepResult(ok: ok);
  }
}

AgentTurn planTurn(List<AgentStep> steps) => AgentTurn(
      action: AgentAction.plan,
      goal: 'message David',
      spoken: 'Opening WhatsApp.',
      steps: steps,
      confidence: 0.8,
    );

void main() {
  group('AgentTurn parsing', () {
    test('reads a plan with steps', () {
      final turn = AgentTurn.fromJson({
        'action': 'plan',
        'goal': 'message David',
        'spoken': 'Opening WhatsApp.',
        'steps': [
          {'action': 'open_app', 'label': 'WhatsApp'},
          {'action': 'search_contact', 'query': 'David Paul'},
        ],
        'confidence': 0.7,
        'source': 'llm:nvidia',
      });
      expect(turn.action, AgentAction.plan);
      expect(turn.isPlan, isTrue);
      expect(turn.steps.length, 2);
      expect(turn.steps.first.action, AgentStepAction.openApp);
      expect(turn.steps.first.label, 'WhatsApp');
      expect(turn.steps.last.query, 'David Paul');
    });

    test('drops steps with an unknown action', () {
      final turn = AgentTurn.fromJson({
        'action': 'plan',
        'steps': [
          {'action': 'open_app', 'label': 'WhatsApp'},
          {'action': 'launch_missiles'},
        ],
      });
      expect(turn.steps.length, 1);
      expect(turn.steps.single.action, AgentStepAction.openApp);
    });

    test('reads a clarification with its question', () {
      final turn = AgentTurn.fromJson({
        'action': 'clarify',
        'spoken': 'Which contact?',
        'question': 'Which contact should I message?',
      });
      expect(turn.isClarify, isTrue);
      expect(turn.question, 'Which contact should I message?');
    });

    test('flags send and call steps as needing confirmation', () {
      final turn = AgentTurn.fromJson({
        'action': 'plan',
        'steps': [
          {'action': 'send_message', 'contact': 'David Paul', 'text': 'good morning'},
          {'action': 'call', 'contact': 'David Paul'},
        ],
      });
      expect(turn.steps.first.needsConfirmation, isTrue);
      expect(turn.steps.last.needsConfirmation, isTrue);
    });
  });

  group('AgentLoopService', () {
    test('runs a plan step by step and reports it as done', () async {
      final planner = FakePlanner([
        planTurn([
          const AgentStep(action: AgentStepAction.openApp, label: 'WhatsApp'),
          const AgentStep(action: AgentStepAction.tap, target: 'Search'),
        ]),
      ]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      final result = await loop.handle('tell david paul good morning');

      expect(result.done, isTrue);
      expect(result.goal, 'message David');
      expect(runner.runSteps.length, 2);
      expect(runner.runSteps.first.action, AgentStepAction.openApp);
      expect(runner.runSteps.last.action, AgentStepAction.tap);
    });

    test('holds a send_message step behind a confirmation', () async {
      final planner = FakePlanner([
        planTurn([
          const AgentStep(action: AgentStepAction.openApp, label: 'WhatsApp'),
          const AgentStep(
            action: AgentStepAction.sendMessage,
            contact: 'David Paul',
            text: 'good morning',
          ),
        ]),
      ]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      final result = await loop.handle('tell david paul good morning');

      expect(result.confirm, isTrue);
      expect(result.spoken, contains('David Paul'));
      expect(loop.awaitingConfirmation, isTrue);
      expect(runner.runSteps.length, 1);
    });

    test('runs the gated step once the user confirms', () async {
      final planner = FakePlanner([
        planTurn([
          const AgentStep(
            action: AgentStepAction.sendMessage,
            contact: 'David Paul',
            text: 'good morning',
          ),
        ]),
      ]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      await loop.handle('tell david paul good morning');
      final result = await loop.confirmPendingStep();

      expect(result.done, isTrue);
      expect(result.spoken, contains('Message sent'));
      expect(runner.runSteps.single.action, AgentStepAction.sendMessage);
      expect(loop.awaitingConfirmation, isFalse);
    });

    test('drops the gated step when the user declines', () async {
      final planner = FakePlanner([
        planTurn([
          const AgentStep(
            action: AgentStepAction.sendMessage,
            contact: 'David Paul',
            text: 'good morning',
          ),
        ]),
      ]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      await loop.handle('tell david paul good morning');
      final result = await loop.cancelPendingStep();

      expect(result.done, isTrue);
      expect(runner.runSteps, isEmpty);
      expect(loop.awaitingConfirmation, isFalse);
    });

    test('keeps the question and continues the task on the next answer', () async {
      final planner = FakePlanner([
        const AgentTurn(
          action: AgentAction.clarify,
          goal: 'message someone',
          spoken: 'Which contact?',
          question: 'Which contact should I message?',
        ),
        planTurn([
          const AgentStep(action: AgentStepAction.openApp, label: 'WhatsApp'),
        ]),
      ]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      final first = await loop.handle('tell them good morning');
      expect(first.clarify, isTrue);
      expect(loop.awaitingAnswer, isTrue);

      final second = await loop.handle('David Paul');
      expect(second.done, isTrue);
      expect(planner.requests.length, 2);
      expect(planner.requests.last.mode, 'continue');
      expect(planner.requests.last.pendingQuestion, 'Which contact should I message?');
      expect(planner.requests.last.transcript, 'David Paul');
    });

    test('replans from a fresh observation when a step fails', () async {
      final planner = FakePlanner([
        planTurn([
          const AgentStep(action: AgentStepAction.tap, target: 'Search'),
        ]),
        planTurn([
          const AgentStep(action: AgentStepAction.tap, target: 'Messages'),
        ]),
      ]);
      final runner = FakeRunner(results: [false, true]);
      final loop = AgentLoopService(planner: planner, runner: runner);

      final result = await loop.handle('open the messages');

      expect(result.done, isTrue);
      expect(runner.runSteps.length, 2);
      expect(planner.requests.length, 2);
      expect(planner.requests.last.mode, 'continue');
      expect(planner.requests.last.executed.length, 1);
    });

    test('sends the screen evidence with the request', () async {
      final planner = FakePlanner([
        planTurn([const AgentStep(action: AgentStepAction.readScreen)]),
      ]);
      final runner = FakeRunner(
        observation: const AgentObservation(
          screenText: 'WhatsApp',
          nodes: [
            {'text': 'Search', 'clickable': true},
          ],
          apps: [
            {'label': 'WhatsApp'},
          ],
        ),
      );
      final loop = AgentLoopService(planner: planner, runner: runner);

      await loop.handle('what is on screen');

      final request = planner.requests.single;
      expect(request.screenText, 'WhatsApp');
      expect(request.screenNodes.length, 1);
      expect(request.apps.single['label'], 'WhatsApp');
      expect(request.mode, 'start');
    });

    test('reports a planner failure without pretending it worked', () async {
      final planner = FakePlanner([]);
      final runner = FakeRunner();
      final loop = AgentLoopService(planner: planner, runner: runner);

      final result = await loop.handle('do something clever');

      expect(result.done, isFalse);
      expect(result.error, 'no_plan');
      expect(runner.runSteps, isEmpty);
    });

    test('FR-AGENT-06 stops before step 21 across confirmation', () async {
      final runner = FakeRunner();
      final loop = AgentLoopService(runner: runner, planner: FakePlanner([
        planTurn([
          ...List.filled(19, const AgentStep(action: AgentStepAction.readScreen)),
          const AgentStep(action: AgentStepAction.call, contact: 'David'),
          const AgentStep(action: AgentStepAction.tap, target: 'Search'),
        ]),
      ]));
      expect((await loop.handle('call David')).confirm, isTrue);
      expect((await loop.confirmPendingStep()).error, 'step_limit');
      expect(runner.runSteps, hasLength(20));
      expect(loop.active, isFalse);
    });

    test('FR-AGENT-06 cancellation invalidates outstanding observations', () async {
      final runner = FakeRunner();
      final planner = FakePlanner([planTurn([
        const AgentStep(action: AgentStepAction.tap, target: 'Search'),
      ])]);
      final loop = AgentLoopService(runner: runner, planner: planner);
      final pending = loop.handle('search');
      loop.cancel();
      expect((await pending).error, 'cancelled');
      expect(planner.requests, isEmpty);
      expect(runner.runSteps, isEmpty);
    });

    test('FR-AGENT-06 expires pending confirmations', () async {
      var now = DateTime.utc(2027);
      final runner = FakeRunner();
      final loop = AgentLoopService(runner: runner, planner: FakePlanner([
        planTurn([const AgentStep(action: AgentStepAction.call, contact: 'David')]),
      ]), now: () => now);
      await loop.handle('call David');
      now = now.add(const Duration(seconds: 91));
      expect((await loop.confirmPendingStep()).error, 'timeout');
      expect(runner.runSteps, isEmpty);
    });

    test('recognises yes and no answers', () {
      expect(AgentLoopService.isAffirmative('yes'), isTrue);
      expect(AgentLoopService.isAffirmative('go ahead'), isTrue);
      expect(AgentLoopService.isAffirmative('yes but wait'), isFalse);
      expect(AgentLoopService.isAffirmative('no'), isFalse);
      expect(AgentLoopService.isNegative('no'), isTrue);
      expect(AgentLoopService.isNegative('cancel'), isTrue);
      expect(AgentLoopService.isNegative('yes'), isFalse);
    });
  });
}
