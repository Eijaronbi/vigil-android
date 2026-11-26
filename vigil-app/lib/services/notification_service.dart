// lib/services/notification_service.dart
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../api/api_client.dart';
import '../models/models.dart' as models;

const _replyActionId = 'reply';
const _channelId = 'vigil_alerts';
const _channelName = 'VIGIL Alerts';

/// Posts a notification reply back into a message thread.
///
/// When a live [LiveApiClient] is available the reply is sent via
/// [LiveApiClient.postMessage]. Without one (app not connected to a live
/// backend) [post] returns `false` as a graceful offline no-op. Off-Android
/// callers never reach this because [NotificationService] is gated on the
/// platform; the class itself stays platform-agnostic so it unit-tests in the
/// Dart VM.
class ReplyViaNotification {
  ReplyViaNotification({LiveApiClient? liveApi}) : _liveApi = liveApi;

  final LiveApiClient? _liveApi;

  bool get isLive => _liveApi != null;

  Future<bool> post(models.Message context, String text) async {
    final api = _liveApi;
    if (api == null) return false;
    try {
      await api.postMessage(
        source: context.source.name,
        groupName: context.groupName,
        text: text,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Shows a heads-up VIGIL Alert notification with an inline RemoteInput reply
/// action and routes the reply text back into the live message feed.
///
/// On non-Android targets (and in the Dart test VM) [supported] is false and
/// every public entry point is a graceful no-op, mirroring the other native
/// bridges in this app.
class NotificationService {
  NotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    LiveApiClient? liveApi,
    ReplyViaNotification? replyVia,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _poster = replyVia ?? ReplyViaNotification(liveApi: liveApi);

  final FlutterLocalNotificationsPlugin _plugin;
  final ReplyViaNotification _poster;

  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  int _notifId = 1;

  Future<void> init() async {
    if (!supported) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveNotificationResponse: _onResponse,
    );
  }

  Future<void> showAlert(models.Alert alert, {models.Message? context}) async {
    if (!supported) return;
    final message = context ??
        models.Message(
          source: _sourceFor(alert.platform),
          groupName: alert.target,
          senderName: 'vigil-app',
          text: alert.title,
        );
    await _plugin.show(
      id: _notifId++,
      title: 'VIGIL Alert · ${alert.platform}',
      body: alert.title,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          channelDescription: 'Security alert notifications from VIGIL',
          importance: Importance.high,
          priority: Priority.high,
          actions: [
            AndroidNotificationAction(
              _replyActionId,
              'Reply',
              inputs: [AndroidNotificationActionInput(label: 'Reply')],
              allowGeneratedReplies: true,
            ),
          ],
        ),
      ),
      payload: jsonEncode(message.toJson()),
    );
  }

  void _onResponse(NotificationResponse response) {
    if (response.notificationResponseType !=
        NotificationResponseType.selectedNotificationAction) {
      return;
    }
    if (response.actionId != _replyActionId) return;
    final text = response.input;
    if (text == null || text.trim().isEmpty) return;
    final message = _decodeContext(response.payload);
    if (message == null) return;
    onReply(message, text);
  }

  Future<bool> onReply(models.Message context, String text) =>
      _poster.post(context, text);
}

models.Message? _decodeContext(String? payload) {
  if (payload == null) return null;
  try {
    return models.Message.fromJson(jsonDecode(payload) as Map<String, dynamic>);
  } catch (_) {
    return null;
  }
}

models.Source _sourceFor(String platform) =>
    models.Source.values.firstWhere(
      (s) => s.name == platform.toLowerCase(),
      orElse: () => models.Source.telegram,
    );

