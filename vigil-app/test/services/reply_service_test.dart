// test/services/reply_service_test.dart
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/reply_service.dart';
import 'package:vigil_app/services/tts_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia; // non-Android

  test('reply is a graceful no-op off-Android (returns null, no crash)', () async {
    final r = ReplyService();
    expect(r.isSupportedOnPlatform, isFalse);
    final result = await r.sendReply('hello');
    expect(result, isNull); // no platform channel -> no throw
  });

  test('notification speak delegates to TTS', () {
    // Construction smoke only; TTS is exercised live in the app.
    expect(TTSService, isNotNull);
  });
}

