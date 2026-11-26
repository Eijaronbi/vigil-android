// lib/services/permission_settings_service.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Deep-links the user into Android Settings screens for permissions that
/// cannot be requested via a runtime dialog (notification access, overlay,
/// accessibility). Delegates to the native `open_setting` method on the
/// shared `com.vigil/native` MethodChannel.
class PermissionSettingsService {
  static const _channel = MethodChannel('com.vigil/native');

  bool get supported => defaultTargetPlatform == TargetPlatform.android;

  Future<bool> open(String kind) async {
    if (!supported) return false;
    try {
      final opened = await _channel.invokeMethod<bool>('open_setting', {'kind': kind});
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

