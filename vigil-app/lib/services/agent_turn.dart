// lib/services/agent_turn.dart
enum AgentAction { plan, clarify, answer, unknown }

enum AgentStepAction {
  openApp,
  tap,
  type,
  scroll,
  readScreen,
  searchContact,
  sendMessage,
  call,
  listChats,
  readChats,
  sendChatMessage,
  unknown,
}

class AgentStep {
  const AgentStep({
    required this.action,
    this.label = '',
    this.target = '',
    this.text = '',
    this.direction = '',
    this.slow = false,
    this.query = '',
    this.contact = '',
    this.source = '',
    this.chat = '',
  });

  final AgentStepAction action;
  final String label;
  final String target;
  final String text;
  final String direction;
  final bool slow;
  final String query;
  final String contact;
  final String source;
  final String chat;

  bool get needsConfirmation =>
      action == AgentStepAction.sendMessage ||
      action == AgentStepAction.call ||
      action == AgentStepAction.sendChatMessage;

  String get describe {
    switch (action) {
      case AgentStepAction.openApp:
        return 'open $label';
      case AgentStepAction.tap:
        return 'tap $target';
      case AgentStepAction.type:
        return 'type "$text"';
      case AgentStepAction.scroll:
        return 'scroll $direction';
      case AgentStepAction.readScreen:
        return 'read screen';
      case AgentStepAction.searchContact:
        return 'find $query';
      case AgentStepAction.sendMessage:
        return 'send "$text"${contact.isEmpty ? '' : ' to $contact'}';
      case AgentStepAction.call:
        return 'call $contact';
      case AgentStepAction.listChats:
        return 'list $source chats';
      case AgentStepAction.readChats:
        return 'read $source chat ${chat.isEmpty ? '' : chat}';
      case AgentStepAction.sendChatMessage:
        return 'send "$text" to ${chat.isEmpty ? 'chat' : chat} on $source';
      case AgentStepAction.unknown:
        return 'unknown step';
    }
  }

  factory AgentStep.fromJson(Map<String, dynamic> json) {
    final raw = (json['action'] ?? '').toString().toLowerCase();
    AgentStepAction action;
    switch (raw) {
      case 'open_app':
        action = AgentStepAction.openApp;
        break;
      case 'tap':
        action = AgentStepAction.tap;
        break;
      case 'type':
        action = AgentStepAction.type;
        break;
      case 'scroll':
        action = AgentStepAction.scroll;
        break;
      case 'read_screen':
        action = AgentStepAction.readScreen;
        break;
      case 'search_contact':
        action = AgentStepAction.searchContact;
        break;
      case 'send_message':
        action = AgentStepAction.sendMessage;
        break;
      case 'call':
        action = AgentStepAction.call;
        break;
      case 'list_chats':
        action = AgentStepAction.listChats;
        break;
      case 'read_chats':
        action = AgentStepAction.readChats;
        break;
      case 'send_chat':
        action = AgentStepAction.sendChatMessage;
        break;
      default:
        action = AgentStepAction.unknown;
        break;
    }
    return AgentStep(
      action: action,
      label: (json['label'] ?? '').toString(),
      target: (json['target'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      direction: (json['direction'] ?? '').toString(),
      slow: json['slow'] == true,
      query: (json['query'] ?? '').toString(),
      contact: (json['contact'] ?? '').toString(),
      source: (json['source'] ?? '').toString(),
      chat: (json['chat'] ?? '').toString(),
    );
  }
}

class AgentTurnRequest {
  const AgentTurnRequest({
    this.transcript = '',
    this.goal = '',
    this.pendingQuestion = '',
    this.history = const [],
    this.facts = const {},
    this.screenText = '',
    this.screenNodes = const [],
    this.apps = const [],
    this.contacts = const [],
    this.capabilities = const [],
    this.executed = const [],
    this.connectors = const [],
    this.mode = 'start',
  });

  final String transcript;
  final String goal;
  final String pendingQuestion;
  final List<Map<String, dynamic>> history;
  final Map<String, dynamic> facts;
  final String screenText;
  final List<Map<String, dynamic>> screenNodes;
  final List<Map<String, dynamic>> apps;
  final List<Map<String, dynamic>> contacts;
  final List<String> capabilities;
  final List<Map<String, dynamic>> executed;
  final List<Map<String, dynamic>> connectors;
  final String mode;

  Map<String, dynamic> toJson() => {
        'transcript': transcript,
        'goal': goal,
        'pending_question': pendingQuestion,
        'history': history,
        'facts': facts,
        'screen_text': screenText,
        'screen_nodes': screenNodes,
        'apps': apps,
        'contacts': contacts,
        'capabilities': capabilities,
        'executed': executed,
        'connectors': connectors,
        'mode': mode,
      };
}

class AgentTurn {
  const AgentTurn({
    required this.action,
    this.goal = '',
    this.spoken = '',
    this.question = '',
    this.steps = const [],
    this.confidence = 0,
    this.source = 'none',
    this.error,
  });

  final AgentAction action;
  final String goal;
  final String spoken;
  final String question;
  final List<AgentStep> steps;
  final double confidence;
  final String source;
  final String? error;

  bool get isPlan => action == AgentAction.plan && steps.isNotEmpty;
  bool get isClarify => action == AgentAction.clarify;
  bool get isAnswer => action == AgentAction.answer;

  factory AgentTurn.fromJson(Map<String, dynamic> json) {
    final raw = (json['action'] ?? '').toString().toLowerCase();
    AgentAction action;
    switch (raw) {
      case 'plan':
        action = AgentAction.plan;
        break;
      case 'clarify':
        action = AgentAction.clarify;
        break;
      case 'answer':
        action = AgentAction.answer;
        break;
      default:
        action = AgentAction.unknown;
        break;
    }
    final rawSteps = json['steps'];
    final steps = rawSteps is List
        ? rawSteps
            .whereType<Map>()
            .map((e) => AgentStep.fromJson(e.cast<String, dynamic>()))
            .where((s) => s.action != AgentStepAction.unknown)
            .toList()
        : const <AgentStep>[];
    return AgentTurn(
      action: action,
      goal: (json['goal'] ?? '').toString(),
      spoken: (json['spoken'] ?? '').toString(),
      question: (json['question'] ?? '').toString(),
      steps: steps,
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
      source: (json['source'] ?? 'none').toString(),
      error: json['error']?.toString(),
    );
  }
}
