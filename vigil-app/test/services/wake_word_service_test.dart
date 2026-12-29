import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/wake_word_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.vigil/native');

  test('toggle drives native wake_start on the native channel with enabled flag', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'wake_start') return true;
      return null;
    });
    final w = WakeWordService();
    expect(await w.toggle(), isTrue); // start
    expect(w.isEnabled, isTrue);
    expect(calls.first.method, 'wake_start');
    expect(calls.first.arguments, {'enabled': true});
    expect(await w.toggle(), isFalse); // stop
    expect(w.isEnabled, isFalse);
    expect(calls.last.method, 'wake_start');
    expect(calls.last.arguments, {'enabled': false});
  });

  test('checkPermission reads wake_enabled and falls back gracefully', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    expect(await WakeWordService().checkPermission(), isFalse);
  });
}

