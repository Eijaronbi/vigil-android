// lib/services/agent_loop_service.dart
import 'agent_turn.dart';
import 'connector_service.dart';
import 'device_capability_service.dart';

/// What the phone can see right now.
class AgentObservation {
  const AgentObservation({
    this.screenText = '',
    this.nodes = const [],
    this.apps = const [],
  });

  final String screenText;
  final List<Map<String, dynamic>> nodes;
  final List<Map<String, dynamic>> apps;
}

/// Outcome of one turn of the interactive agent loop.
class AgentLoopResult {
  const AgentLoopResult({
    required this.spoken,
    this.goal = '',
    this.question = '',
    this.executed = const [],
    this.clarify = false,
    this.confirm = false,
    this.confirmLabel,
    this.done = false,
    this.error,
  });

  final String spoken;
  final String goal;
  final String question;
  final List<AgentStep> executed;
  final bool clarify;
  final bool confirm;
  final String? confirmLabel;
  final bool done;
  final String? error;
}

/// What one step did, and what should be said out loud about it.
class AgentStepResult {
  const AgentStepResult({this.ok = false, this.spoken = ''});

  final bool ok;
  final String spoken;
}

/// Drives one LLM-planned step on the phone.
abstract class AgentStepRunner {
  Future<AgentStepResult> run(AgentStep step);
  Future<AgentObservation> observe();
}

/// Runs agent plans against the real device through the accessibility service.
class DeviceAgentStepRunner implements AgentStepRunner {
  DeviceAgentStepRunner({DeviceCapabilityService? capabilities})
      : _capabilities = capabilities ?? DeviceCapabilityService();

  final DeviceCapabilityService _capabilities;

  @override
  Future<AgentObservation> observe() async {
    final snapshot = await _capabilities.agentObserve();
    if (snapshot.isEmpty) {
      final nodes = await _capabilities.screenNodes();
      final text = await _capabilities.screenText();
      return AgentObservation(
        screenText: text ?? '',
        nodes: nodes,
        apps: await _capabilities.appList(),
      );
    }
    final raw = snapshot['nodes'];
    final nodes = raw is List
        ? raw
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList()
        : const <Map<String, dynamic>>[];
    return AgentObservation(
      screenText: (snapshot['text'] ?? '').toString(),
      nodes: nodes,
      apps: await _capabilities.appList(),
    );
  }

  @override
  Future<AgentStepResult> run(AgentStep step) async {
    switch (step.action) {
      case AgentStepAction.openApp:
        return AgentStepResult(
            ok: await _capabilities.agentOpenApp(step.label));
      case AgentStepAction.tap:
        return AgentStepResult(ok: await _capabilities.agentTap(step.target));
      case AgentStepAction.type:
        return AgentStepResult(ok: await _capabilities.agentType(step.text));
      case AgentStepAction.scroll:
        return AgentStepResult(
          ok: await _capabilities.agentScroll(
            step.direction.isEmpty ? 'down' : step.direction,
            slow: step.slow,
          ),
        );
      case AgentStepAction.readScreen:
        return const AgentStepResult(ok: true);
      case AgentStepAction.searchContact:
        final contacts = await _capabilities.searchContacts(step.query);
        return AgentStepResult(ok: contacts.isNotEmpty);
      case AgentStepAction.sendMessage:
        return AgentStepResult(ok: await _capabilities.agentSendMessage(step.text));
      case AgentStepAction.call:
        final contacts = await _capabilities.searchContacts(step.contact);
        if (contacts.isEmpty) return const AgentStepResult();
        final number = (contacts.first['number'] ?? '').toString();
        if (number.isEmpty) return const AgentStepResult();
        return AgentStepResult(ok: await _capabilities.placeCall(number));
      case AgentStepAction.listChats:
      case AgentStepAction.readChats:
      case AgentStepAction.sendChatMessage:
        return const AgentStepResult();
      case AgentStepAction.unknown:
        return const AgentStepResult();
    }
  }
}

/// Runs the messaging-app steps through the cloud connectors and everything
/// else through the phone.
class ConnectorAgentStepRunner implements AgentStepRunner {
  ConnectorAgentStepRunner({required this.connectors, AgentStepRunner? device})
      : _device = device ?? DeviceAgentStepRunner();

  final ConnectorService connectors;
  final AgentStepRunner _device;

  @override
  Future<AgentObservation> observe() => _device.observe();

  @override
  Future<AgentStepResult> run(AgentStep step) async {
    switch (step.action) {
      case AgentStepAction.listChats:
        return _listChats(step.source);
      case AgentStepAction.readChats:
        return _readChats(step.source, step.chat);
      case AgentStepAction.sendChatMessage:
        return _sendChat(step.source, step.chat, step.text);
      default:
        return _device.run(step);
    }
  }

  String _appName(String source) {
    if (source == 'telegram') return 'Telegram';
    if (source == 'whatsapp') return 'WhatsApp';
    if (source.isEmpty) return 'the chat app';
    return source;
  }

  Future<AgentStepResult> _listChats(String source) async {
    final app = _appName(source);
    final chats = await connectors.chats(source.isEmpty ? 'whatsapp' : source);
    if (chats.isEmpty) {
      return AgentStepResult(
        ok: true,
        spoken: 'No chats yet in $app.',
      );
    }
    final parts = chats.take(5).map((chat) {
      final unread = chat.unread > 0 ? ', ${chat.unread} unread' : '';
      return '${chat.name}$unread';
    }).join('; ');
    return AgentStepResult(ok: true, spoken: '$app chats: $parts.');
  }

  Future<AgentStepResult> _readChats(String source, String chat) async {
    final app = _appName(source);
    final messages = await connectors.messages(
      source.isEmpty ? 'whatsapp' : source,
      chat: chat,
      limit: 5,
    );
    if (messages.isEmpty) {
      return AgentStepResult(
        ok: true,
        spoken: chat.isEmpty
            ? 'No messages in $app.'
            : 'No messages in $chat on $app.',
      );
    }
    final parts = messages.take(3).map((message) {
      final who = message.fromMe ? 'you' : message.sender;
      return '$who said ${message.text}';
    }).join('. ');
    return AgentStepResult(ok: true, spoken: '$parts.');
  }

  Future<AgentStepResult> _sendChat(String source, String chat, String text) async {
    final app = _appName(source);
    final ok = await connectors.send(
      source.isEmpty ? 'whatsapp' : source,
      chat,
      text,
    );
    if (!ok) {
      return AgentStepResult(ok: false, spoken: 'I could not send that to $chat.');
    }
    return AgentStepResult(ok: true, spoken: 'Sent to $chat on $app.');
  }
}

/// Calls the backend for the next plan. Kept behind an interface so the loop
/// can be tested without a server.
abstract class AgentPlanner {
  Future<AgentTurn?> plan(AgentTurnRequest request);
}

/// Interactive, LLM-driven voice mode.
///
/// The backend owns the reasoning, this service owns the state: the goal, the
/// pending clarification, the history, and the steps already run. A plan is
/// executed one step at a time; when a step fails the phone observes the screen
/// again and asks the backend to continue from where it got stuck.
class AgentLoopService {
  AgentLoopService({
    required AgentPlanner planner,
    AgentStepRunner? runner,
    this.maxReplans = 3,
    DateTime Function()? now,
    this.connectorStatuses = const [],
  })  : _now = now ?? DateTime.now,
        _planner = planner,
        _runner = runner ?? DeviceAgentStepRunner();

  final AgentPlanner _planner;
  final AgentStepRunner _runner;
  final int maxReplans;
  final List<ConnectorStatus> connectorStatuses;

  static const List<String> _capabilities = [
    'open_app',
    'tap',
    'type',
    'scroll',
    'read_screen',
    'search_contact',
    'send_message',
    'call',
    'list_chats',
    'read_chats',
    'send_chat',
  ];

  String _goal = '';
  String _pendingQuestion = '';
  final List<Map<String, dynamic>> _history = [];
  final List<AgentStep> _executed = [];
  List<AgentStep> _pendingSteps = const [];
  AgentStep? _gatedStep;
  bool _active = false;
  final DateTime Function() _now;
  DateTime? _deadline;
  int _generation = 0;
  int _attempts = 0;

  AgentLoopResult _stop(String reason) {
    reset();
    return AgentLoopResult(spoken: 'Task stopped. Please start again.', error: reason);
  }

  // Each await can yield to cancellation, logout or a replacement task.
  AgentLoopResult? _check(int generation) {
    if (generation != _generation) {
      return const AgentLoopResult(spoken: 'Task cancelled.', error: 'cancelled');
    }
    if (!_now().isBefore(_deadline!)) return _stop('timeout');
    return null;
  }

  Future<AgentLoopResult> _bounded(int generation, Future<AgentLoopResult> task) {
    return task.timeout(_deadline!.difference(_now()), onTimeout: () =>
        _check(generation) ?? _stop('timeout'));
  }

  String get goal => _goal;
  String get pendingQuestion => _pendingQuestion;
  bool get active => _active;
  bool get awaitingAnswer => _pendingQuestion.isNotEmpty;
  bool get awaitingConfirmation => _gatedStep != null;

  static bool isAffirmative(String text) {
    final t = text.toLowerCase().trim();
    return RegExp(r'^(yes|yeah|yep|ok|okay|sure|go ahead|do it|confirm|please do)[.!]?$')
        .hasMatch(t);
  }

  static bool isNegative(String text) {
    final t = text.toLowerCase().trim();
    return RegExp(r'^(no|nope|nah|don t|dont|stop|cancel|abort|never mind)\b')
        .hasMatch(t);
  }

  void reset() {
    _generation++;
    _attempts = 0;
    _deadline = null;
    _goal = '';
    _pendingQuestion = '';
    _history.clear();
    _executed.clear();
    _pendingSteps = const [];
    _gatedStep = null;
    _active = false;
  }

  void cancel() => reset();

  Future<AgentLoopResult> handle(String transcript) async {
    if (!awaitingAnswer) {
      reset();
      _deadline = _now().add(const Duration(seconds: 90));
    }
    final generation = ++_generation;
    final stopped = _check(generation);
    if (stopped != null) return stopped;
    return _bounded(generation, _handle(transcript, generation));
  }

  Future<AgentLoopResult> _handle(String transcript, int generation) async {
    final text = transcript.trim();
    if (text.isEmpty) {
      return const AgentLoopResult(spoken: 'I did not catch that.');
    }

    final asked = _pendingQuestion;
    if (asked.isNotEmpty) {
      _history.add({'role': 'assistant', 'text': asked});
    }
    _history.add({'role': 'user', 'text': text});
    _pendingQuestion = '';

    final observation = await _runner.observe();
    final afterObserve = _check(generation);
    if (afterObserve != null) return afterObserve;
    final turn = await _planner.plan(_request(
      transcript: text,
      pendingQuestion: asked,
      observation: observation,
      mode: asked.isNotEmpty || _goal.isNotEmpty ? 'continue' : 'start',
    ));
    final afterPlan = _check(generation);
    if (afterPlan != null) return afterPlan;
    if (turn == null) {
      return const AgentLoopResult(
        spoken: 'I could not reach the planner. Try again in a moment.',
        error: 'no_plan',
      );
    }
    if (turn.goal.isNotEmpty) _goal = turn.goal;

    if (turn.isClarify) {
      _pendingQuestion = turn.question;
      _active = true;
      return AgentLoopResult(
        spoken: turn.spoken.isEmpty ? turn.question : turn.spoken,
        goal: _goal,
        question: turn.question,
        clarify: true,
      );
    }

    if (turn.isAnswer) {
      _active = false;
      _executed.clear();
      _pendingSteps = const [];
      _gatedStep = null;
      return AgentLoopResult(
        spoken: turn.spoken,
        goal: _goal,
        done: true,
      );
    }

    if (!turn.isPlan) {
      return AgentLoopResult(
        spoken: turn.spoken.isEmpty ? 'I did not understand that.' : turn.spoken,
        goal: _goal,
        error: turn.error,
      );
    }

    _active = true;
    return _runPlan(turn);
  }

  /// Confirms a gated step (send message or call) and finishes the plan.
  Future<AgentLoopResult> confirmPendingStep() async {
    final step = _gatedStep;
    if (step == null) {
      return const AgentLoopResult(spoken: 'There is nothing to confirm.');
    }
    final generation = _generation;
    final stopped = _check(generation);
    if (stopped != null) return stopped;
    _gatedStep = null;
    return _bounded(generation, _confirm(step, generation));
  }

  Future<AgentLoopResult> _confirm(AgentStep step, int generation) async {
    if (_attempts >= 20) return _stop('step_limit');
    _attempts++;
    final result = await _runner.run(step);
    final stopped = _check(generation);
    if (stopped != null) return stopped;
    if (!result.ok) {
      _pendingSteps = const [];
      return AgentLoopResult(
        spoken: result.spoken.isEmpty ? 'That did not go through.' : result.spoken,
        goal: _goal,
        error: 'confirm_failed',
      );
    }
    _executed.add(step);
    final rest = _pendingSteps;
    _pendingSteps = const [];
    if (rest.isEmpty) {
      _active = false;
      _executed.clear();
      return AgentLoopResult(
        spoken: result.spoken.isEmpty
            ? (step.action == AgentStepAction.call
                ? 'Calling ${step.contact}.'
                : 'Message sent to ${step.chat.isEmpty ? step.contact : step.chat}.')
            : result.spoken,
        goal: _goal,
        done: true,
      );
    }
    return _runSteps(rest, spoken: '');
  }

  /// Rejects a gated step and stops the plan.
  Future<AgentLoopResult> cancelPendingStep() async {
    _gatedStep = null;
    _pendingSteps = const [];
    _active = false;
    _executed.clear();
    return const AgentLoopResult(spoken: 'Okay, I did not do that.', done: true);
  }

  AgentTurnRequest _request({
    required String transcript,
    required String pendingQuestion,
    required AgentObservation observation,
    required String mode,
  }) {
    return AgentTurnRequest(
      transcript: transcript,
      goal: _goal,
      pendingQuestion: pendingQuestion,
      history: List.of(_history),
      facts: const {},
      screenText: observation.screenText,
      screenNodes: observation.nodes,
      apps: observation.apps,
      contacts: const [],
      capabilities: _capabilities,
      connectors: connectorStatuses
          .map((c) => <String, dynamic>{
                'source': c.source,
                'label': c.label,
                'linked': c.linked,
              })
          .toList(),
      executed: _executed
          .map((s) => <String, dynamic>{
                'action': s.action.name,
                'target': s.target.isEmpty ? s.label : s.target,
                'ok': true,
              })
          .toList(),
      mode: mode,
    );
  }

  Future<AgentLoopResult> _runPlan(AgentTurn turn) async {
    return _runSteps(turn.steps, spoken: turn.spoken);
  }

  Future<AgentLoopResult> _runSteps(
    List<AgentStep> steps, {
    required String spoken,
  }) async {
    final generation = _generation;
    var remaining = steps;
    var replans = 0;
    final said = <String>[];

    while (remaining.isNotEmpty) {
      final stopped = _check(generation);
      if (stopped != null) return stopped;
      if (_attempts >= 20) return _stop('step_limit');
      final step = remaining.first;

      if (step.needsConfirmation) {
        _gatedStep = step;
        _pendingSteps = remaining.sublist(1);
        return AgentLoopResult(
          spoken: _confirmPrompt(step),
          goal: _goal,
          confirm: true,
          confirmLabel: step.describe,
          executed: List.of(_executed),
        );
      }

      _attempts++;
      final result = await _runner.run(step);
      final afterRun = _check(generation);
      if (afterRun != null) return afterRun;
      _executed.add(step);
      if (result.spoken.isNotEmpty) said.add(result.spoken);
      if (result.ok) {
        remaining = remaining.sublist(1);
        continue;
      }

      if (replans >= maxReplans) {
        _active = false;
        return AgentLoopResult(
          spoken: said.isEmpty
              ? 'I could not finish "${step.describe}".'
              : said.last,
          goal: _goal,
          executed: List.of(_executed),
          error: 'step_failed',
        );
      }
      replans++;

      final observation = await _runner.observe();
      final afterObserve = _check(generation);
      if (afterObserve != null) return afterObserve;
      final next = await _planner.plan(_request(
        transcript: 'continue',
        pendingQuestion: '',
        observation: observation,
        mode: 'continue',
      ));
      final afterPlan = _check(generation);
      if (afterPlan != null) return afterPlan;
      if (next == null || !next.isPlan) {
        return AgentLoopResult(
          spoken: next?.spoken ?? 'I got stuck and do not know what to do next.',
          goal: _goal,
          question: next?.question ?? '',
          clarify: next?.isClarify ?? false,
          executed: List.of(_executed),
          error: 'replan_failed',
        );
      }
      remaining = next.steps;
    }

    _active = false;
    _executed.clear();
    _pendingSteps = const [];
    return AgentLoopResult(
      spoken: said.isEmpty ? (spoken.isEmpty ? 'Done.' : spoken) : said.last,
      goal: _goal,
      done: true,
    );
  }

  String _confirmPrompt(AgentStep step) {
    switch (step.action) {
      case AgentStepAction.call:
        return 'Call ${step.contact}?';
      case AgentStepAction.sendChatMessage:
        final app = step.source == 'telegram'
            ? 'Telegram'
            : (step.source == 'whatsapp' ? 'WhatsApp' : 'the chat app');
        return 'Send "${step.text}" to ${step.chat} on $app?';
      default:
        return 'Send "${step.text}" to ${step.contact}?';
    }
  }
}
