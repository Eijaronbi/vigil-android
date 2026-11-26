// lib/services/barge_in_service.dart
import 'native_event_bus.dart';

enum BargeInDecision { none, interrupt }

class BargeInService {
  // Non-echo-cancellation energy gate: user must be clearly louder than TTS ref.
  static const double ratioMin = 3.0;
  static const Duration minSustained = Duration(milliseconds: 200);

  bool _speaking = false;
  double _sustainedMs = 0;
  BargeInDecision _decision = BargeInDecision.none;

  void setSpeaking(bool speaking) {
    _speaking = speaking;
    if (!speaking) _sustainedMs = 0;
  }

  /// Feed a mic RMS vs the known TTS output reference. Returns the decision.
  BargeInDecision onMicFrame({required double micRms, required double ttsRefRms, required double frameMs}) {
    final shouldStop = _speaking && micRms > ttsRefRms * ratioMin;
    _sustainedMs = shouldStop ? _sustainedMs + frameMs : 0;
    _decision = _sustainedMs >= minSustained.inMilliseconds ? BargeInDecision.interrupt : BargeInDecision.none;
    return _decision;
  }

  BargeInDecision get decision => _decision;

  /// Native recognizer detected the user interrupting TTS (VigilVoicePlugin
  /// already stopped speech); surface it as an interrupt decision.
  void handleNativeInterrupt() {
    _decision = BargeInDecision.interrupt;
  }

  /// Stream of native barge-in detections pushed by VigilVoicePlugin. AppState
  /// subscribes and routes them through [handleNativeInterrupt] + TTS stop.
  Stream<NativeEvent> get nativeInterrupts =>
      NativeEventBus.instance.forMethod('barge_in');

  /// After TTS stops, keep mic untrusted for the echo tail.
  void reset() { _sustainedMs = 0; _decision = BargeInDecision.none; }
}

