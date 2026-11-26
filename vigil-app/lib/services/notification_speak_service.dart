import '../models/models.dart';
import 'notification_service.dart';
import 'reply_service.dart';
import 'tts_service.dart';

class NotificationSpeakService {
  NotificationSpeakService(this._tts,
      {NotificationService? notifications, ReplyService? reply})
      : _notifications = notifications,
        _reply = reply;
  final TTSService _tts;
  final NotificationService? _notifications;
  final ReplyService? _reply;

  Future<void> speakMostRecent(String text) => _tts.speak(text);

  /// Speaks an incoming alert out loud and, when notifications are wired,
  /// surfaces a heads-up notification with an inline reply action.
  Future<void> announceAlert(Alert alert) async {
    await _tts.speak('Alert from ${alert.platform}: ${alert.title}');
    await _notifications?.showAlert(alert);
  }

  Future<void> respondWith(String text) async {
    final reply = _reply;
    if (reply == null) {
      await _tts.speak('Reply unavailable.');
      return;
    }
    final res = await reply.sendReply(text);
    if (res == null) {
      await _tts.speak('Locked-screen reply unavailable.');
    } else {
      await _tts.speak('Reply sent.');
    }
  }
}

