// test/services/native_event_bus_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/barge_in_service.dart';
import 'package:vigil_app/services/tts_service.dart';
import 'package:vigil_app/services/wake_word_service.dart';

Future<void> _sendNative(String method, Object? arguments) async {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    'com.vigil/native',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wake_result and wake_error surface through WakeWordService streams',
      () async {
    final wake = WakeWordService();
    final transcripts = <String>[];
    final errors = <int>[];
    final t = wake.transcripts.listen(transcripts.add);
    final e = wake.errors.listen(errors.add);

    await _sendNative('wake_result', {'text': 'vigil check status', 'partial': false});
    await _sendNative('wake_error', {'code': 7});
    await Future<void>.delayed(Duration.zero);

    expect(transcripts, ['vigil check status']);
    expect(errors, [7]);

    await t.cancel();
    await e.cancel();
  });

  test('partial transcripts are delivered too', () async {
    final wake = WakeWordService();
    final transcripts = <String>[];
    final t = wake.transcripts.listen(transcripts.add);

    await _sendNative('wake_result', {'text': 'vigil', 'partial': true});
    await Future<void>.delayed(Duration.zero);

    expect(transcripts, ['vigil']);
    await t.cancel();
  });

  test('barge_in events surface through BargeInService.nativeInterrupts',
      () async {
    final barge = BargeInService();
    var interrupts = 0;
    final s = barge.nativeInterrupts.listen((_) => interrupts++);

    await _sendNative('barge_in', {'interrupted': true});
    await Future<void>.delayed(Duration.zero);

    expect(interrupts, 1);
    await s.cancel();
  });

  test('tts finished listener fires from a native tts_done event', () async {
    final plugin = MethodChannelTtsPlugin();
    var finished = 0;
    plugin.setFinishedListener(() => finished++);

    await _sendNative('tts_done', {'utteranceId': 'u'});
    await Future<void>.delayed(Duration.zero);

    expect(finished, 1);
  });
}

