// lib/services/reply_service.dart
import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../models/models.dart';

/// Sends a voice-driven reply through the live backend.
///
/// This mirrors the working notification RemoteInput path
/// ([ReplyViaNotification]) — both post to `POST /api/messages` via a
/// [LiveApiClient]. The old `com.vigil.reply/notif` channel had no Kotlin
/// handler and always failed, so it has been removed in favour of this path.
class ReplyService {
  ReplyService({LiveApiClient? liveApi}) : _liveApi = liveApi;

  final LiveApiClient? _liveApi;

  bool get isSupportedOnPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Post [text] to the live feed. Returns a confirmation string on success,
  /// or null when the platform is unsupported or the app is not connected to a
  /// live server.
  Future<String?> sendReply(String text, {Message? context}) async {
    if (!isSupportedOnPlatform) return null;
    final api = _liveApi;
    if (api == null) return null;
    final msg = context ??
        Message(
          source: Source.telegram,
          groupName: 'vigil',
          senderName: 'me',
          text: text,
        );
    try {
      await api.postMessage(
        source: msg.source.name,
        groupName: msg.groupName,
        text: text,
      );
      return 'sent';
    } catch (_) {
      return null;
    }
  }
}

