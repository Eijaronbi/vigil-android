import 'dart:async';
// lib/services/device_capability_service.dart
import 'package:flutter/services.dart';

class DeviceCapabilityService {
  static const _channel = MethodChannel('com.vigil/native');

  bool _nativeGone = false;
  Timer? _watchdog;

  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    if (_nativeGone) return null;
    final completer = Completer<T?>();
    final watchdog = Timer(const Duration(seconds: 4), () {
      if (!completer.isCompleted) completer.complete(null);
    });
    _watchdog = watchdog;
    _channel.invokeMethod<T>(method, args).then(
      (value) {
        watchdog.cancel();
        if (identical(_watchdog, watchdog)) _watchdog = null;
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error) {
        watchdog.cancel();
        if (identical(_watchdog, watchdog)) _watchdog = null;
        if (error is MissingPluginException) _nativeGone = true;
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    return completer.future;
  }

  /// Releases the watchdog so no timer outlives the screen or the app.
  void dispose() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  Future<bool> checkSetting(String kind) async =>
      await _invoke<bool>('check_setting', {'kind': kind}) ?? false;

  Future<bool> openSetting(String kind) async =>
      await _invoke<bool>('open_setting', {'kind': kind}) ?? false;

  Future<bool> torchAvailable() async =>
      await _invoke<bool>('torch_available') ?? false;

  Future<bool> torchSet(bool on) async =>
      await _invoke<bool>('torch_set', {'on': on}) ?? false;

  Future<int> volumeGet() async => await _invoke<int>('volume_get') ?? 0;

  Future<int> volumeMax() async => await _invoke<int>('volume_max') ?? 0;

  Future<int> volumeSet(int level) async =>
      await _invoke<int>('volume_set', {'level': level}) ?? 0;

  Future<int> volumeUp() async => await _invoke<int>('volume_up') ?? 0;

  Future<int> volumeDown() async => await _invoke<int>('volume_down') ?? 0;

  Future<bool> mediaPlay() async => await _invoke<bool>('media_play') ?? false;

  Future<bool> mediaPause() async => await _invoke<bool>('media_pause') ?? false;

  Future<bool> mediaNext() async => await _invoke<bool>('media_next') ?? false;

  Future<bool> mediaPrevious() async =>
      await _invoke<bool>('media_previous') ?? false;

  Future<bool> mediaSeek(int seconds) async =>
      await _invoke<bool>('media_seek', {'seconds': seconds}) ?? false;

  Future<int?> mediaPosition() async => await _invoke<int>('media_position');

  Future<List<Map<String, dynamic>>> mediaLibraryList([String query = '']) async {
    final raw = await _invoke<List<dynamic>>('media_library_list', {'query': query});
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
  }

  Future<Map<String, dynamic>> mediaLibraryPlayTitle(String title) async {
    final raw = await _invoke<Map<dynamic, dynamic>>(
      'media_library_play',
      {'title': title},
    );
    if (raw == null) return const {};
    return raw.cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> mediaLibraryPlayId(int id) async {
    final raw = await _invoke<Map<dynamic, dynamic>>(
      'media_library_play',
      {'id': id},
    );
    if (raw == null) return const {};
    return raw.cast<String, dynamic>();
  }

  Future<bool> mediaLibraryQueue(
    List<Map<String, dynamic>> tracks,
    int index,
  ) async =>
      await _invoke<bool>(
        'media_library_queue',
        {'tracks': tracks, 'index': index},
      ) ??
      false;

  Future<bool> mediaLibraryNext() async =>
      await _invoke<bool>('media_library_next') ?? false;

  Future<bool> mediaLibraryPrevious() async =>
      await _invoke<bool>('media_library_previous') ?? false;

  Future<bool> mediaLibraryPause() async =>
      await _invoke<bool>('media_library_pause') ?? false;

  Future<bool> mediaLibraryResume() async =>
      await _invoke<bool>('media_library_resume') ?? false;

  Future<bool> mediaLibrarySeek(int seconds) async =>
      await _invoke<bool>('media_library_seek', {'seconds': seconds}) ?? false;

  Future<Map<String, dynamic>> mediaLibraryStatus() async {
    final raw = await _invoke<Map<dynamic, dynamic>>('media_library_status');
    if (raw == null) return const {};
    return raw.cast<String, dynamic>();
  }

  Future<bool> mediaLibraryStop() async =>
      await _invoke<bool>('media_library_stop') ?? false;

  Future<String> audioRecordStart() async =>
      await _invoke<String>('audio_record_start') ?? '';

  Future<String> audioRecordStop() async =>
      await _invoke<String>('audio_record_stop') ?? '';

  Future<bool> audioPlayFile(String path) async =>
      await _invoke<bool>('audio_play_file', {'path': path}) ?? false;

  Future<bool> audioStop() async => await _invoke<bool>('audio_stop') ?? false;

  Future<bool> battery() async => await _invoke<bool>('battery') ?? false;

  Future<int> batteryLevel() async => await _invoke<int>('battery_level') ?? 0;

  Future<bool> launchApp(String packageName) async =>
      await _invoke<bool>('launch_app', {'package': packageName}) ?? false;

  Future<bool> launchAppByLabel(String label) async =>
      await _invoke<bool>('launch_app_label', {'label': label}) ?? false;

  Future<List<Map<String, dynamic>>> appList() async {
    final raw = await _invoke<List<dynamic>>('app_list');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
  }

  Future<List<Map<String, dynamic>>> searchContacts(String query) async {
    final raw = await _invoke<List<dynamic>>('contact_search', {'query': query});
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
  }

  Future<bool> placeCall(String number) async =>
      await _invoke<bool>('call_place', {'number': number}) ?? false;

  Future<String> callState() async =>
      await _invoke<String>('call_state') ?? 'unknown';

  Future<String?> callerName(String number) async =>
      await _invoke<String>('caller_name', {'number': number});

  /// Answers a ringing call. Returns `{ok: bool, reason: String}`; the reason
  /// tells the caller why it failed (`not_ringing`, `needs_default_dialer`).
  Future<Map<String, dynamic>> answerCall() async {
    final raw = await _invoke<Map<dynamic, dynamic>>('call_answer');
    if (raw == null) return const {'ok': false, 'reason': 'unavailable'};
    return raw.map((key, value) => MapEntry(key.toString(), value));
  }

  /// Asks the system to make this app the default phone app, which is what
  /// unlocks answering calls.
  Future<bool> requestDialerRole() async =>
      await _invoke<bool>('call_request_dialer') ?? false;

  Future<bool> clipboardWrite(String text) async =>
      await _invoke<bool>('clipboard_write', {'text': text}) ?? false;

  Future<String?> clipboardRead() async => await _invoke<String>('clipboard_read');

  Future<String?> screenText() async => await _invoke<String>('screen_text');

  Future<List<Map<String, dynamic>>> screenNodes() async {
    final raw = await _invoke<List<dynamic>>('screen_nodes');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
  }

  Future<bool> agentStart() async => await _invoke<bool>('agent_start') ?? false;

  Future<bool> agentStop() async => await _invoke<bool>('agent_stop') ?? false;

  Future<bool> agentOpenApp(String label) async =>
      await _invoke<bool>('agent_open_app', {'label': label}) ?? false;

  Future<bool> agentTap(String query) async =>
      await _invoke<bool>('agent_tap', {'query': query}) ?? false;

  Future<bool> agentType(String text) async =>
      await _invoke<bool>('agent_type', {'text': text}) ?? false;

  Future<bool> agentScroll(String direction, {bool slow = false}) async =>
      await _invoke<bool>('agent_scroll', {
        'direction': direction,
        'slow': slow,
      }) ??
      false;

  /// One real touch swipe via dispatchGesture. [multiplier] 1..3 scales speed.
  Future<bool> agentSwipe(String direction, {int multiplier = 1}) async =>
      await _invoke<bool>('agent_swipe', {
        'direction': direction,
        'multiplier': multiplier,
      }) ??
      false;

  /// Repeats the swipe until [agentSwipeStop]. Backs "keep swiping down".
  Future<bool> agentSwipeContinuous(String direction, {int multiplier = 1}) async =>
      await _invoke<bool>('agent_swipe_continuous', {
        'direction': direction,
        'multiplier': multiplier,
      }) ??
      false;

  Future<bool> agentSwipeStop() async =>
      await _invoke<bool>('agent_swipe_stop') ?? false;

  /// Sets the live swipe speed and shows it on the overlay. Returns the value applied.
  Future<int> agentSwipeSpeed(int multiplier) async =>
      await _invoke<int>('agent_swipe_speed', {'multiplier': multiplier}) ?? 0;

  /// Draws the always-on overlay above other apps.
  Future<bool> overlayStart() async =>
      await _invoke<bool>('overlay_start') ?? false;

  Future<bool> overlayStop() async =>
      await _invoke<bool>('overlay_stop') ?? false;

  Future<bool> overlayCanDraw() async =>
      await _invoke<bool>('overlay_can_draw') ?? false;

  Future<Map<String, dynamic>> agentObserve() async {
    final raw = await _invoke<Map<dynamic, dynamic>>('agent_observe');
    if (raw == null) return const {};
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }

  Future<bool> agentSendMessage(String text) async =>
      await _invoke<bool>('agent_send_message', {'text': text}) ?? false;

  Future<bool> foregroundStart([String text = 'Vigil is listening']) async =>
      await _invoke<bool>('foreground_start', {'text': text}) ?? false;

  Future<bool> foregroundStop() async =>
      await _invoke<bool>('foreground_stop') ?? false;

  Future<bool> notificationAccessEnabled() async =>
      await _invoke<bool>('notification_access_state') ?? false;

  Future<List<Map<String, dynamic>>> notifications() async {
    final raw = await _invoke<List<dynamic>>('notification_list');
    if (raw == null) return const [];
    return raw
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
  }

  Future<bool> notificationReply(String key, String text) async =>
      await _invoke<bool>('notification_reply', {'key': key, 'text': text}) ??
      false;
}
