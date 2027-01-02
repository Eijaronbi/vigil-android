// lib/state/settings_store.dart
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore {
  static const _base = 'vigil.base_url';
  static const _live = 'vigil.live';
  static const _interactive = 'vigil.interactive';
  static const _defaultBase = String.fromEnvironment(
    'VIGIL_API_BASE_URL',
    defaultValue: kReleaseMode ? 'https://localhost:8002' : 'http://localhost:8002',
  );

  late final SharedPreferences _prefs;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
  }

  static bool accepts(String value, {bool release = kReleaseMode}) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.host.isNotEmpty && uri.userInfo.isEmpty &&
        !uri.hasQuery && !uri.hasFragment &&
        (uri.scheme == 'https' || (!release && uri.scheme == 'http'));
  }

  String getBaseUrl() {
    final saved = _prefs.getString(_base);
    if (saved != null && accepts(saved)) return saved;
    return accepts(_defaultBase) ? _defaultBase : 'https://localhost:8002';
  }

  Future<void> setBaseUrl(String url) async {
    if (accepts(url)) await _prefs.setString(_base, url.replaceFirst(RegExp(r'/+$'), ''));
  }

  bool get isLivePreference => _prefs.getBool(_live) ?? true;

  Future<void> setLivePreference(bool v) async => _prefs.setBool(_live, v);

  String get wakePhrase => _prefs.getString('vigil.wakePhrase') ?? 'VIGIL';
  Future<void> setWakePhrase(String phrase) async =>
      _prefs.setString('vigil.wakePhrase', phrase);

  bool get overlayEnabled => _prefs.getBool('vigil.overlay') ?? false;

  Future<void> setOverlayEnabled(bool value) async =>
      _prefs.setBool('vigil.overlay', value);

  bool get isInteractiveMode => _prefs.getBool(_interactive) ?? false;

  Future<void> setInteractiveMode(bool v) async =>
      _prefs.setBool(_interactive, v);
}
