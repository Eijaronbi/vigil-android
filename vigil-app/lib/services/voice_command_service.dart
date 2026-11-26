// lib/services/voice_command_service.dart
enum CommandAction { execute, askOnce, none }

class VoiceCommandService {
  static const _commands = ['play', 'pause', 'open', 'reply', 'check', 'status', 'start', 'stop', 'volume'];
  CommandAction handle(String text) {
    final lower = text.toLowerCase();
    final hit = _commands.any(lower.contains);
    return hit ? CommandAction.execute : CommandAction.askOnce;
  }
}

