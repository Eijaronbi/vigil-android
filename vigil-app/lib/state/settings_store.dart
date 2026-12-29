// lib/state/settings_store.dart
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore {
  static const _base = 'vigil.base_url';
  static const _live = 'vigil.live';
  static const _interactive = 'vigil.interactive';
  static const _defaultBase = String.fromEnvironment(
    'VIGIL_API_BASE_URL',
    defaultValue: 'http://localhost:8002',
  );

  late final SharedPreferences _prefs;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
  }

  String getBaseUrl() => _prefs.getString(_base) ?? _defaultBase;

  Future<void> setBaseUrl(String url) async => _prefs.setString(_base, url);

  bool get isLivePreference => _prefs.getBool(_live) ?? true;

  Future<void> setLivePreference(bool v) async => _prefs.setBool(_live, v);

  bool get isInteractiveMode => _prefs.getBool(_interactive) ?? false;

  Future<void> setInteractiveMode(bool v) async =>
      _prefs.setBool(_interactive, v);
}
