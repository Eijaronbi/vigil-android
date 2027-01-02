// lib/services/voice_service.dart
import 'dart:async';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_error.dart';
import 'voice_command_service.dart';

/// Event kinds surfaced by VoiceService to the app-state/UI layer.
enum VoiceEventKind { listening, wakeWord, command, error }

class VoiceEvent {
  VoiceEvent(this.kind, {this.transcript, this.action});
  final VoiceEventKind kind;
  final String? transcript;
  final CommandAction? action;
}

/// Seam over speech_to_text so VoiceService is unit-testable without a device.
abstract class VoiceRecognizer {
  Future<bool> initialize();
  Future<void> startListening();
  Future<void> stopListening();
  Stream<String> get transcripts;
  Stream<bool> get status;
  bool get listening;
  Future<void> setAutoRestart(bool enabled);
  /// Hold the microphone shut while Vigil speaks so the recogniser
  /// never captures its own TTS, then let it re-arm on demand.
  Future<void> setRestartSuppression(bool suppressed);
}

/// Default recognizer backed by the speech_to_text plugin.
class SpeechToTextRecognizer implements VoiceRecognizer {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final _transcripts = StreamController<String>.broadcast(sync: true);
  final _statuses = StreamController<bool>.broadcast(sync: true);
  bool _listening = false;
  bool _autoRestart = false;
  bool _suppressRestart = false;
  bool _stopping = false;
  bool _canRestart = true;
  Timer? _restartTimer;

  @override
  bool get listening => _listening;

  @override
  Stream<String> get transcripts => _transcripts.stream;

  @override
  Stream<bool> get status => _statuses.stream;

  @override
  Future<void> setAutoRestart(bool enabled) async {
    _autoRestart = enabled;
  }

  @override
  Future<void> setRestartSuppression(bool suppressed) async {
    _suppressRestart = suppressed;
    if (suppressed && _restartTimer != null) {
      _restartTimer?.cancel();
      _restartTimer = null;
    }
  }

  @override
  Future<bool> initialize() async {
    final ok = await _speech.initialize(
      onError: (SpeechRecognitionError error) {
        _listening = false;
        _statuses.add(false);
        if (error.permanent) _canRestart = false;
        _scheduleRestart();
      },
      onStatus: (status) {
        if (status == 'notListening' || status == 'done') {
          _listening = false;
          _statuses.add(false);
          _scheduleRestart();
        } else if (status == 'listening') {
          _listening = true;
          _statuses.add(true);
        }
      },
    );
    return ok;
  }

  @override
  Future<void> startListening() async {
    _canRestart = true;
    await _listen();
  }

  Future<void> _listen() async {
    _stopping = false;
    _restartTimer?.cancel();
    _restartTimer = null;
    _listening = true;
    _statuses.add(true);
    await _speech.listen(
      onResult: (result) {
        final words = result.recognizedWords.trim();
        if (result.finalResult && words.isNotEmpty) {
          _transcripts.add(words);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.dictation,
        partialResults: false,
      ),
    );
  }

  /// The recognizer stops itself after each final phrase. In hands-free mode
  /// it comes straight back, so the next command can be spoken at once.
  void _scheduleRestart() {
    if (!_autoRestart || _stopping || _suppressRestart || !_canRestart) return;
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(milliseconds: 600), () {
      if (!_autoRestart || _stopping || _suppressRestart || !_canRestart) {
        return;
      }
      _listen();
    });
  }

  @override
  Future<void> stopListening() async {
    _stopping = true;
    _restartTimer?.cancel();
    _restartTimer = null;
    _listening = false;
    _statuses.add(false);
    await _speech.stop();
  }
}

/// Wake word + voice command manager. Listens continuously (via the injected
/// [VoiceRecognizer]); transcripts containing a configured wake word surface a
/// wakeWord event, everything else is classified by [VoiceCommandService].
class VoiceService {
  VoiceService({VoiceRecognizer? recognizer, List<String>? wakeWords})
      : _recognizer = recognizer ?? SpeechToTextRecognizer(),
        _wakeWords = wakeWords ?? defaultWakeWords;

  static const defaultWakeWords = ['vigil', 'hey vigil', 'jarvis', 'commander'];

  final VoiceRecognizer _recognizer;
  final List<String> _wakeWords;
  final VoiceCommandService _commands = VoiceCommandService();
  final _events = StreamController<VoiceEvent>.broadcast();
  StreamSubscription<String>? _sub;

  Stream<VoiceEvent> get events => _events.stream;
  bool get isListening => _recognizer.listening;

  Future<bool> init() async {
    final ok = await _recognizer.initialize();
    if (ok) {
      _sub = _recognizer.transcripts.listen(_onTranscript);
    }
    return ok;
  }

  Future<void> start() async {
    if (!_recognizer.listening) await _recognizer.startListening();
    _events.add(VoiceEvent(VoiceEventKind.listening));
  }

  Future<void> stop() async {
    await _recognizer.stopListening();
  }

  void _onTranscript(String text) {
    final lower = text.toLowerCase();
    final isWake = _wakeWords.any((w) => lower.contains(w.toLowerCase()));
    if (isWake) {
      _events.add(VoiceEvent(VoiceEventKind.wakeWord, transcript: text));
      return;
    }
    _events.add(VoiceEvent(
      VoiceEventKind.command,
      transcript: text,
      action: _commands.handle(text),
    ));
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _events.close();
  }
}

