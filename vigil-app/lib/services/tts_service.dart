// lib/services/tts_service.dart
import 'dart:async';

import 'package:flutter/services.dart';
import 'cloud_tts.dart';
import 'native_event_bus.dart';

/// Seam over the native TTS surface so TTSService is unit-testable without a
/// device. The default implementation talks to the Kotlin VigilVoicePlugin via
/// MethodChannel('com.vigil/native') registered in MainActivity.
abstract class TtsPlugin {
  Future<void> init();
  Future<void> speak(String text);
  Future<void> stop();
  Future<bool> isSpeaking();
  /// List available engine voices: `[{name, locale, network}]`.
  Future<List<Map<String, dynamic>>> getVoices();
  /// Select a voice by name (falls back to locale matching natively).
  Future<bool> setVoice(String name);
  /// Register a callback invoked when the native TTS engine reports an
  /// utterance finished (tts_done) or failed (tts_error).
  void setFinishedListener(void Function() listener);
}

/// Channel-backed TTS plugin. On non-Android targets (and in tests without the
/// plugin registered) the channel is absent and invokes throw
/// MissingPluginException — tests inject a fake instead, matching the
/// established no-op pattern for native channels.
class MethodChannelTtsPlugin implements TtsPlugin {
  static const _channel = MethodChannel('com.vigil/native');

  StreamSubscription<NativeEvent>? _sub;

  @override
  void setFinishedListener(void Function() listener) {
    _sub?.cancel();
    _sub = NativeEventBus.instance
        .where((e) => e.method == 'tts_done' || e.method == 'tts_error')
        .listen((_) => listener());
  }

  @override
  Future<void> init() async {}

  @override
  Future<void> speak(String text) async {
    await _channel.invokeMethod('tts_speak', {'text': text});
  }

  @override
  Future<void> stop() async {
    await _channel.invokeMethod('tts_stop');
  }

  @override
  Future<bool> isSpeaking() async {
    return await _channel.invokeMethod('tts_isSpeaking') as bool? ?? false;
  }

  @override
  Future<List<Map<String, dynamic>>> getVoices() async {
    final list = await _channel.invokeMethod('tts_get_voices');
    if (list is! List) return [];
    return list
        .whereType<Map<Object?, Object?>>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  @override
  Future<bool> setVoice(String name) async {
    return await _channel
            .invokeMethod('tts_set_voice', {'name': name}) as bool? ??
        false;
  }
}

class TTSService {
  TTSService({TtsPlugin? plugin, CloudTts? cloud})
      : _plugin = plugin ?? MethodChannelTtsPlugin(),
        _cloud = cloud {
    _plugin.setFinishedListener(_onSpeakFinished);
  }

  final TtsPlugin _plugin;
  final CloudTts? _cloud;
  bool _isSpeaking = false;
  bool _ready = false;
  Completer<void>? _done;
  Timer? _fallback;

  void _onSpeakFinished() => _finish();

  void _finish() {
    _fallback?.cancel();
    _fallback = null;
    _isSpeaking = false;
    final done = _done;
    _done = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  void _armFallback(String text) {
    _fallback?.cancel();
    final ms = (text.length * 75).clamp(1500, 30000).toInt() + 500;
    _fallback = Timer(Duration(milliseconds: ms), _finish);
  }

  Future<void> init() async {
    if (_ready) return;
    await _plugin.init();
    _ready = true;
  }

  Future<void> speak(String text) async {
    if (_isSpeaking) {
      await _plugin.stop();
      _finish();
    }
    final cloud = _cloud;
    if (cloud != null && cloud.cloudEnabled) {
      final played = await cloud.speak(text);
      if (played) {
        _isSpeaking = true;
        _armFallback(text);
        return;
      }
    }
    await _plugin.speak(text);
    _isSpeaking = true;
    _armFallback(text);
  }

  /// Resolves once the current utterance has finished (native tts_done,
  /// a cloud playback length estimate, or [timeout]).
  Future<void> waitUntilDone({Duration timeout = const Duration(seconds: 30)}) async {
    if (!_isSpeaking) return;
    final done = _done ??= Completer<void>();
    try {
      await done.future.timeout(timeout);
    } on TimeoutException {
      _finish();
    }
  }

  Future<void> stop() async {
    await _cloud?.stop();
    await _plugin.stop();
    _finish();
  }

  bool get isSpeaking => _isSpeaking;

  Future<List<Map<String, dynamic>>> getVoices() => _plugin.getVoices();

  Future<bool> setVoice(String name) => _plugin.setVoice(name);
}

