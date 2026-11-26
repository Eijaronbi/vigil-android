// lib/services/voice_service.dart
import 'dart:async';
import 'package:speech_to_text/speech_to_text.dart' as stt;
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
  bool get listening;
}

/// Default recognizer backed by the speech_to_text plugin.
class SpeechToTextRecognizer implements VoiceRecognizer {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final _transcripts = StreamController<String>.broadcast(sync: true);
  bool _listening = false;

  @override
  bool get listening => _listening;

  @override
  Stream<String> get transcripts => _transcripts.stream;

  @override
  Future<bool> initialize() async {
    final ok = await _speech.initialize(
      onError: (_) => _listening = false,
      onStatus: (status) {
        if (status == 'notListening' || status == 'done') {
          _listening = false;
        }
      },
    );
    return ok;
  }

  @override
  Future<void> startListening() async {
    _listening = true;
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

  @override
  Future<void> stopListening() async {
    _listening = false;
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

