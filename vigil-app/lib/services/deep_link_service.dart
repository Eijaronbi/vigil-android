// lib/services/deep_link_service.dart
import 'dart:async';

import 'package:flutter/services.dart';

/// Opens external pages (connector sign-in, bot links) and receives the
/// callback that finishes a sign-in.
class DeepLinkService {
  DeepLinkService({MethodChannel? channel, EventChannel? events})
      : _events = events ?? const EventChannel('com.vigil.vigil_app/deep_link_events');

  final EventChannel _events;
  StreamSubscription<dynamic>? _subscription;

  /// Opens a URL in the browser so Google or GitHub can do their part.
  static Future<void> openUrl(String url) async {
    try {
      await const MethodChannel('com.vigil.vigil_app/deep_link')
          .invokeMethod<bool>('openUrl', {'url': url});
    } on MissingPluginException {
      // No native side available: the caller reports the failure itself.
    } on PlatformException {
      // The browser refused to open the page.
    }
  }

  /// The links that arrive while the app is running.
  Stream<String> get links {
    return _events.receiveBroadcastStream().map((event) {
      final value = event?.toString() ?? '';
      return value;
    }).where((value) => value.isNotEmpty);
  }

  void listen(void Function(String link) onLink) {
    _subscription?.cancel();
    _subscription = links.listen(onLink);
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
  }
}
