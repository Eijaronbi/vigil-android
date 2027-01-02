// test/state/settings_store_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigil_app/state/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('release accepts HTTPS endpoints without embedded credentials', () {
    expect(SettingsStore.accepts('https://example.org', release: true), isTrue);
    for (final url in ['http://example.org', 'https://user@example.org', 'https://', 'invalid']) {
      expect(SettingsStore.accepts(url, release: true), isFalse);
    }
  });
  const key = 'vigil.base_url';

  test('defaults to localhost:8002', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    expect(store.getBaseUrl(), 'http://localhost:8002');
  });

  test('persists a custom base url', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.load();
    await store.setBaseUrl('http://192.168.1.10:8002');
    expect(store.getBaseUrl(), 'http://192.168.1.10:8002');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), 'http://192.168.1.10:8002');
  });
}

