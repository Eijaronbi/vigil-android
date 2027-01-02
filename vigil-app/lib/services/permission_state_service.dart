// lib/services/permission_state_service.dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_capability_service.dart';

class PermissionState {
  const PermissionState({
    required this.kind,
    required this.label,
    required this.granted,
    required this.why,
    required this.hint,
    this.canOpenSettings = true,
  });

  final String kind;
  final String label;
  final bool granted;
  final String why;
  final String hint;
  final bool canOpenSettings;

  PermissionState copyWith({bool? granted}) => PermissionState(
        kind: kind,
        label: label,
        granted: granted ?? this.granted,
        why: why,
        hint: hint,
        canOpenSettings: canOpenSettings,
      );
}

class PermissionStateService extends ChangeNotifier {
  PermissionStateService({DeviceCapabilityService? capabilities})
      : _capabilities = capabilities ?? DeviceCapabilityService();

  final DeviceCapabilityService _capabilities;
  final Map<String, PermissionState> _states = <String, PermissionState>{};
  Timer? _poll;
  bool _disposed = false;

  static const List<PermissionState> _catalog = <PermissionState>[
    PermissionState(
      kind: 'microphone',
      label: 'Microphone',
      granted: false,
      why: 'Vigil needs the microphone to hear you and run wake word.',
      hint: 'Open app settings and allow Microphone.',
    ),
    PermissionState(
      kind: 'notifications',
      label: 'Notifications',
      granted: false,
      why: 'Alerts are delivered as notifications you can act on.',
      hint: 'Open app settings and allow Notifications.',
    ),
    PermissionState(
      kind: 'notification_access',
      label: 'Notification access',
      granted: false,
      why: 'Lets Vigil read and reply to notifications for you.',
      hint: 'Enable "VIGIL notification reader" in notification access.',
    ),
    PermissionState(
      kind: 'accessibility',
      label: 'Accessibility',
      granted: false,
      why: 'Lets Vigil read the screen and act on it in interactive mode.',
      hint: 'Open installed apps → Vigil voice navigation (Facebook) → enable, then return.',
    ),
    PermissionState(
      kind: 'overlay',
      label: 'Display over other apps',
      granted: false,
      why: 'Used by the command overlay while a command is running.',
      hint: 'Allow "Display over other apps" for Vigil.',
    ),
    PermissionState(
      kind: 'contacts',
      label: 'Contacts',
      granted: false,
      why: 'Lets Vigil call a contact by name.',
      hint: 'Open app settings and allow Contacts.',
    ),
    PermissionState(
      kind: 'phone_state',
      label: 'Phone state',
      granted: false,
      why: 'Lets Vigil announce who is calling.',
      hint: 'Allow Phone to detect call state. If blocked: Permissions → Phone.',
    ),
    PermissionState(
      kind: 'call_phone',
      label: 'Place calls',
      granted: false,
      why: 'Lets Vigil place a call when you ask by name.',
      hint: 'Open app settings and allow Phone calls.',
    ),
    PermissionState(
      kind: 'media_audio',
      label: 'Music library',
      granted: false,
      why: 'Lets Vigil play songs from this phone by voice.',
      hint: 'Allow Music and audio (Files and media on older Android). If blocked, tap grant again → Permissions.',
    ),
    PermissionState(
      kind: 'camera',
      label: 'Camera',
      granted: false,
      why: 'Optional. Used when a command asks about what you are looking at.',
      hint: 'Open app settings and allow Camera.',
    ),
    PermissionState(
      kind: 'answer_calls', label: 'Answer calls', granted: false,
      why: 'Optional. Allows Vigil to answer a call on request.',
      hint: 'Allow Phone. If blocked: Permissions → Phone.',
    ),
    PermissionState(
      kind: 'battery', label: 'Battery optimization', granted: false,
      why: 'Optional. Keep wake listening active with the screen off.',
      hint: 'Allow background use for Vigil, or select Vigil → Don’t optimize.',
    ),
  ];

  List<PermissionState> get states =>
      _catalog.map((s) => _states[s.kind] ?? s).toList();

  PermissionState stateOf(String kind) =>
      _states[kind] ?? _catalog.firstWhere((s) => s.kind == kind);

  bool granted(String kind) => stateOf(kind).granted;

  int get grantedCount => states.where((s) => s.granted).length;

  int get totalCount => _catalog.length;

  bool get allGranted => grantedCount == totalCount;

  List<PermissionState> get missing => states.where((s) => !s.granted).toList();

  static const _requests = MethodChannel('com.vigil/permissions');
  Future<bool> request(String kind) async {
    if (_disposed) return false;
    try {
      // Never time out a user deciding in an Android permission dialog.
      return await _requests.invokeMethod<bool>('request', {'kind': kind}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } finally {
      await refresh();
    }
  }

  int _generation = 0;
  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    final grants = await Future.wait(_catalog.map((p) => _capabilities.checkSetting(p.kind)));
    if (_disposed || generation != _generation) return;
    var changed = false;
    for (var i = 0; i < _catalog.length; i++) {
      final base = _catalog[i];
      if (_states[base.kind]?.granted != grants[i]) {
        _states[base.kind] = base.copyWith(granted: grants[i]);
        changed = true;
      }
    }
    if (changed && !_disposed) notifyListeners();
  }

  void startWatching() {
    refresh();
    _poll ??= Timer.periodic(const Duration(seconds: 2), (_) => refresh());
  }

  void stopWatching() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> openSettings(String kind) async {
    await _capabilities.openSetting(kind);
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _capabilities.dispose();
    stopWatching();
    super.dispose();
  }
}
