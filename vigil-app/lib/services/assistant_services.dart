import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// All capability bridges talk to the single native MethodChannel
/// `com.vigil/native`, served by VigilVoicePlugin (Kotlin). Method names below
/// MUST match the Kotlin `when` cases exactly.
const _nativeChannel = MethodChannel('com.vigil/native');

class MediaControllerService {
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<void> playPause() async {
    if (supported) await _nativeChannel.invokeMethod('media_play');
  }

  Future<void> next() async {
    if (supported) await _nativeChannel.invokeMethod('media_next');
  }
}

class AppLauncherService {
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<void> open(String package) async {
    if (supported) await _nativeChannel.invokeMethod('launch_app', {'package': package});
  }
}

class AccessibilityBridgeService {
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<String?> readScreenText() async =>
      supported ? await _nativeChannel.invokeMethod<String>('a11y_read') : null;
}

class DeviceStatusService {
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<int> readBattery() async {
    if (!supported) return -1;
    return await _nativeChannel.invokeMethod<int>('battery') ?? -1;
  }
}

class ClipboardService {
  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<void> copy(String text) async {
    if (supported) await _nativeChannel.invokeMethod('clipboard_write', {'text': text});
  }
}

