import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/agent_turn.dart';
import 'package:vigil_app/services/command_centre.dart';
import 'package:vigil_app/services/device_capability_service.dart';

class _FakeCapabilities extends DeviceCapabilityService {
  _FakeCapabilities({this.answer, this.contacts = const []});

  final Map<String, dynamic>? answer;
  final List<Map<String, dynamic>> contacts;
  bool answered = false;
  String? searchedFor;

  @override
  Future<Map<String, dynamic>> answerCall() async {
    answered = true;
    return answer ?? const {'ok': true, 'reason': 'answered'};
  }

  @override
  Future<List<Map<String, dynamic>>> searchContacts(String query) async {
    searchedFor = query;
    return contacts;
  }
}

class _SilentBridge implements CommandBridge {
  bool called = false;

  @override
  Future<String> statusLine() async => '';

  @override
  Future<String> digest() async => '';

  @override
  Future<String> searchMessages(String query) async => '';

  @override
  Future<String> agentTask(String connectorId, String task) async => '';

  @override
  Future<bool> setAlertsPaused(bool paused) async => false;

  @override
  Future<AgentTurn?> agentTurn(AgentTurnRequest request) async => null;

  @override
  Future<Interpretation?> interpret(String transcript,
      {required List<String> capabilities,
      required Map<String, dynamic> context}) async {
    called = true;
    return null;
  }
}

void main() {
  test('answering a call never asks the model', () async {
    final caps = _FakeCapabilities();
    final bridge = _SilentBridge();
    final centre = CommandCentre(capabilities: caps, bridge: bridge);

    final result = await centre.run('answer call');

    expect(result.outcome, CommandOutcome.executed);
    expect(result.spoken, 'Answering.');
    expect(caps.answered, isTrue);
    expect(bridge.called, isFalse);
  });

  test('answering when nothing rings says so', () async {
    final caps = _FakeCapabilities(
        answer: const {'ok': false, 'reason': 'not_ringing'});
    final centre = CommandCentre(capabilities: caps, bridge: _SilentBridge());

    final result = await centre.run('pick up the phone');

    expect(result.outcome, CommandOutcome.unknown);
    expect(result.spoken, 'There is no call ringing right now.');
  });

  test('without the default phone app it explains what is missing', () async {
    final caps = _FakeCapabilities(
        answer: const {'ok': false, 'reason': 'needs_default_dialer'});
    final centre = CommandCentre(capabilities: caps, bridge: _SilentBridge());

    final result = await centre.run('answer the call');

    expect(result.spoken, contains('default phone app'));
  });

  test('calling a contact asks for the contact and stays offline', () async {
    final caps = _FakeCapabilities(contacts: const [
      {'name': 'Hannah', 'number': '+234801234567'}
    ]);
    final bridge = _SilentBridge();
    final centre = CommandCentre(capabilities: caps, bridge: bridge);

    final result = await centre.run('call hannah', interactive: true);

    expect(result.outcome, CommandOutcome.needsConfirm);
    expect(result.spoken, 'Call Hannah?');
    expect(result.detail['number'], '+234801234567');
    expect(caps.searchedFor, 'hannah');
    expect(bridge.called, isFalse);
  });

  test('an unknown contact is reported without the model', () async {
    final caps = _FakeCapabilities();
    final bridge = _SilentBridge();
    final centre = CommandCentre(capabilities: caps, bridge: bridge);

    final result = await centre.run('call nobody');

    expect(result.outcome, CommandOutcome.unknown);
    expect(result.spoken, contains('could not find'));
    expect(bridge.called, isFalse);
  });
}
