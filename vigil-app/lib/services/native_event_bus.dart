// lib/services/native_event_bus.dart
import 'dart:async';

import 'package:flutter/services.dart';

/// A single native → Dart event pushed by the Kotlin VigilVoicePlugin over the
/// `com.vigil/native` MethodChannel.
class NativeEvent {
  NativeEvent(this.method, this.arguments);
  final String method;
  final dynamic arguments;

  /// Arguments coerced to a string-keyed map (Kotlin's `mapOf` arrives as a
  /// dynamic map over the platform channel).
  Map<String, dynamic> get args {
    final raw = arguments;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return const <String, dynamic>{};
  }
}

/// Sole Dart-side listener for events emitted by VigilVoicePlugin.
///
/// A MethodChannel supports only ONE `setMethodCallHandler` at a time, so every
/// native stream (tts_done, tts_error, wake_result, wake_error, barge_in) is
/// multiplexed through this bus and consumers filter on [NativeEvent.method].
/// Services that used to call `setMethodCallHandler` themselves (notably the
/// TTS plugin) now subscribe here instead.
class NativeEventBus {
  NativeEventBus._() : _channel = const MethodChannel('com.vigil/native');

  static final NativeEventBus instance = NativeEventBus._();

  final MethodChannel _channel;
  final StreamController<NativeEvent> _controller =
      StreamController<NativeEvent>.broadcast();
  bool _listening = false;

  /// All native events. Subscribing arms the channel handler on first use.
  Stream<NativeEvent> get events {
    _ensureListening();
    return _controller.stream;
  }

  /// Native events whose [NativeEvent.method] matches [method].
  Stream<NativeEvent> forMethod(String method) =>
      events.where((e) => e.method == method);

  /// Native events matching an arbitrary predicate.
  Stream<NativeEvent> where(bool Function(NativeEvent event) test) =>
      events.where(test);

  void _ensureListening() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (!_controller.isClosed) {
        _controller.add(NativeEvent(call.method, call.arguments));
      }
      return null;
    });
  }

  void dispose() {
    if (_listening) {
      _channel.setMethodCallHandler(null);
      _listening = false;
    }
    _controller.close();
  }
}

