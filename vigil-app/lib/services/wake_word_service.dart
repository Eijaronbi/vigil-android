// lib/services/wake_word_service.dart
import 'package:flutter/services.dart';
import 'native_event_bus.dart';

class WakeWordService {
  // Single native channel 'com.vigil/native' served by VigilVoicePlugin.
  static const _channel = MethodChannel('com.vigil/native');
  bool _isEnabled = false;

  bool get isEnabled => _isEnabled;

  /// Final + partial transcripts the native recognizer emits as `wake_result`.
  Stream<String> get transcripts => NativeEventBus.instance
      .forMethod('wake_result')
      .where((e) => e.args['partial'] != true)
      .map((e) => e.args['text']?.toString() ?? '')
      .where((t) => t.isNotEmpty);

  /// Native recognition error codes (SpeechRecognizer error constants).
  Stream<int> get errors => NativeEventBus.instance
      .forMethod('wake_error')
      .map((e) => (e.args['code'] as num?)?.toInt() ?? 0);

  Future<bool> toggle() async {
    final ok = await _channel.invokeMethod<bool>(
          'wake_start',
          {'enabled': !_isEnabled},
        ) ??
        false;
    _isEnabled = ok ? !_isEnabled : (await checkPermission());
    return _isEnabled;
  }

  Future<bool> checkPermission() async {
    try {
      final r = await _channel.invokeMethod<bool>('wake_enabled');
      return r ?? _isEnabled;
    } catch (_) {
      return false;
    }
  }

  static const formal = ['VIGIL', 'Hey VIGIL', 'Jarvis', 'Commander'];
  static const funny = ['Dude', 'Computer', 'Boss', 'Morning Star'];
}

