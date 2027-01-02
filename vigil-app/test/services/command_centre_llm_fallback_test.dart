import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/agent_turn.dart';
import 'package:vigil_app/services/command_centre.dart';
import 'package:vigil_app/services/device_capability_service.dart';

class _FakeCapabilities extends DeviceCapabilityService {
  final Map<String, bool> launched = {};
  final List<Map<String, dynamic>> library;

  _FakeCapabilities({this.library = const []});

  @override
  Future<bool> launchAppByLabel(String label) async {
    launched[label] = true;
    return false;
  }

  @override
  Future<bool> torchAvailable() async => true;

  @override
  Future<bool> torchSet(bool on) async => true;

  @override
  Future<Map<String, dynamic>> mediaLibraryPlayTitle(String title) async =>
      const {'ok': false, 'reason': 'no song called that is on this phone'};

  @override
  Future<List<Map<String, dynamic>>> mediaLibraryList([String query = '']) async =>
      library;

  @override
  Future<Map<String, dynamic>> mediaLibraryPlayId(int id) async =>
      const {'ok': false, 'reason': 'the phone could not play that file'};
}

class _RecordingBridge implements CommandBridge {
  _RecordingBridge({this.answer});

  final Interpretation? answer;
  final List<String> transcripts = [];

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
    transcripts.add(transcript);
    return answer;
  }
}

void main() {
  test('a failed device route reaches the model', () async {
    final bridge = _RecordingBridge(
      answer: const Interpretation(
        intent: 'torch on',
        confidence: 0.9,
      ),
    );
    final centre = CommandCentre(
      capabilities: _FakeCapabilities(),
      bridge: bridge,
    );

    final result = await centre.run('do the thing');

    expect(bridge.transcripts, contains('do the thing'));
    expect(result.mode, 'llm');
    expect(result.outcome, CommandOutcome.executed);
  });

  test('the model replay fills the slot of an open intent', () async {
    final caps = _FakeCapabilities();
    final bridge = _RecordingBridge(
      answer: const Interpretation(
        intent: 'open APP',
        confidence: 0.82,
        slots: {'label': 'whatsapp'},
      ),
    );
    final centre = CommandCentre(capabilities: caps, bridge: bridge);

    final result = await centre.run('open whats app');

    expect(caps.launched.containsKey('whatsapp'), isTrue);
    expect(result.outcome, CommandOutcome.unknown);
  });

  test('a song that is not on the phone is reported honestly', () async {
    final bridge = _RecordingBridge();
    final centre = CommandCentre(
      capabilities: _FakeCapabilities(),
      bridge: bridge,
    );

    final result = await centre.run('play another try');

    expect(result.outcome, CommandOutcome.unknown);
    expect(result.spoken.toLowerCase(), contains('song'));
  });

  test('a song that is on the phone is played by the model match', () async {
    final caps = _FakeCapabilities(library: const [
      {'id': 7, 'title': 'Another Try', 'artist': 'Orchestronika', 'album': ''},
    ]);
    final bridge = _RecordingBridge();
    final centre = CommandCentre(capabilities: caps, bridge: bridge);

    final result = await centre.run('play another try');

    expect(result.mode, 'music');
    expect(result.detail['action'], 'media_library_play');
  });
}
