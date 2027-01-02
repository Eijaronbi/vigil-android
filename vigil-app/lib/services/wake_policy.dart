/// Only deliberate, final utterances reach the router. Device lock state is
/// supplied by Android; a missing state is treated as locked.
class WakePolicy {
  static String? command(String transcript, String phrase, {required bool locked}) {
    final prefix = phrase.trim().split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+');
    if (prefix.isEmpty) return null;
    final match = RegExp('^$prefix' r'[\s,:.!-]+(.+)$', caseSensitive: false)
        .firstMatch(transcript.trim());
    if (match == null) return null;
    final command = match[1]!.replaceFirst(RegExp(r'[.!?]+$'), '').trim();
    if (command.isEmpty) return null;
    if (locked && !RegExp(
      r'^(battery|battery level|volume (up|down)|pause music|next track|previous track|torch (on|off))$',
      caseSensitive: false,
    ).hasMatch(command)) return null;
    return command;
  }
}
