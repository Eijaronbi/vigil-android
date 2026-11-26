# VIGIL Android "Full Everything" App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn `Hackathon/vigil-app` into a complete Android app that is backed by the real FastAPI backend and implements all 12 native Android capabilities (wake word, voice commands, TTS, barge-in/ducking, notification speak, locked-screen replies, media control, music by voice, app launcher, accessibility, device status, clipboard), delivered as a release APK.

**Architecture:** Flutter client (`vigil-app`) → configurable FastAPI backend URL (persisted). Live mode: real JWT auth, `LiveApiClient` calling real endpoints + WebSocket `/ws` feed; offline/demo falls back to the existing `MockApiClient`. Native capabilities dispatched through Dart `MethodChannel`s to a real Kotlin plugin (`VigilPlugin.kt`). Existing slate screens already wire into the shell nav.

**Tech Stack:** Flutter 3.24.3, Dart ≥3.5.3, `http`, `web_socket_channel`, `shared_preferences`, `permission_handler`, `flutter_tts`, `speech_to_text`, `flutter_local_notifications` (add), Kotlin, Android SDK 34, JDK 17 (Temurin; to be installed).

## Global Constraints

- Work ONLY inside `Hackathon/vigil-app`. Do NOT modify anything outside it (backend is read-only reference).
- Git repo inside `vigil-app`, branch `main` (current HEAD `23f775a`). The outer `VIGIL\Hackathon` repo tracks only docs.
- Flutter binary: `C:\tools\flutter\bin\flutter.bat`. Run commands with workdir = `C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app`.
- Keep the entire existing suite green (currently 28/28 tests). Add new tests where the spec requires.
- Existing flutter tests pass on Windows Chrome; native MethodChannel calls must NO-OP off-Android so tests stay green (this is the established pattern).
- Baseline URL: `http://localhost:8002`. Persisted via `shared_preferences`.
- Backend contract (read-only reference):
  - `/api/health` → `{"status":"healthy"}` (no auth).
  - `POST /api/auth/register` body `{name,email,password}` → `{token,user}` (409 if exists).
  - `POST /api/auth/login` body `{email,password}` → `{token,user}` (429 rate-limited).
  - `POST /api/auth/google` body `{id_token}`; `POST /api/auth/github` body `{code}` → `{token,user}` (503 if not configured).
  - `POST /api/auth/nonce` body `{address}` → `{nonce}`; `POST /api/auth/wallet-login` body `{address,signature,nonce}` → `{token,user}`.
  - Auth header for protected endpoints: `Authorization: Bearer <token>`.
  - `GET /api/messages?source&important&limit&offset` (NO auth) → `[MessageOut]` where `MessageOut = {id:int, source, group_name, sender, text, timestamp, importance_score, summary}`.
  - `POST /api/messages` body `{source, group_name, sender, text}` (NO auth) → `MessageOut`.
  - `GET /api/dashboard/stats` (auth) → `{total_messages, latest_timestamp, ...}`.
  - `GET /api/groups` (auth) → `[GroupOut]`; `GET /api/rules` (auth) → `[RuleOut]`.
  - `GET /api/sources/telegram/info` (auth), etc.
  - WebSocket `/ws` broadcasts JSON dicts.
- Existing Dart models: `lib/models/models.dart` (`Message`, `Alert`, `Connector`, `FeedItem`, `Source` enum). `Message.id` is `String?`; backend sends `id` as int — parse defensively to string.
- Existing `AppState` (ChangeNotifier) fields: `messages`, `alerts`, `connectors`, `feed`, `bool isLive`, `modeName`, `init()`, `addFeedItem()`, `dispose()`.
- ApiClient abstract: `health()`, `getMessages()`, `getAlerts()`, `getConnectors()`, `alertsFeed()` (Stream<FeedItem>), `connectAlerts()`, `disconnectAlerts()`, `modeName()`.
- Keep `AppTheme` tokens verbatim: bg `0xFF0A0A0A`, accent `0xFF00FF41`, amber `0xFFB000`, red `0xFF4444`, border `0xFF222222`.
- Final deliverable: `flutter build apk --release` → `build/app/outputs/flutter-apk/app-release.apk`.

---

### Task 1: SettingsStore (configurable server URL)

**Files:**
- Create: `lib/state/settings_store.dart`
- Test: `test/state/settings_store_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `class SettingsStore { Future<void> load(); Future<void> setBaseUrl(String url); String get baseUrl; bool get isLivePreference; Future<void> setLivePreference(bool v); }` — persisted with shared_preferences under keys `vigil.base_url` and `vigil.live`.

- [ ] **Step 1: Write the failing test**

```dart
// test/state/settings_store_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vigil_app/state/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `& C:\tools\flutter\bin\flutter.bat test test/state/settings_store_test.dart`
Expected: compile error, `SettingsStore` undefined.

- [ ] **Step 3: Implement**

```dart
// lib/state/settings_store.dart
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore {
  static const _base = 'vigil.base_url';
  static const _live = 'vigil.live';
  static const _defaultBase = 'http://localhost:8002';

  late final SharedPreferences _prefs;
  bool _loaded = false;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _loaded = true;
  }

  String getBaseUrl() => _prefs.getString(_base) ?? _defaultBase;

  Future<void> setBaseUrl(String url) async => _prefs.setString(_base, url);

  bool get isLivePreference => _prefs.getBool(_live) ?? true;

  Future<void> setLivePreference(bool v) async => _prefs.setBool(_live, v);
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add lib/state/settings_store.dart test/state/settings_store_test.dart
git commit -m "feat: SettingsStore persists server URL + live preference"
```

---

### Task 2: AuthService (JWT)

**Files:**
- Create: `lib/services/auth_service.dart`
- Test: `test/services/auth_service_test.dart`

**Interfaces:**
- Consumes: `SettingsStore.getBaseUrl()` (Task 1).
- Produces:
  ```dart
  class AuthService {
    AuthService(this._baseUrl, {http.Client? client});
    String? get token;
    bool get isAuthenticated;
    Future<void> login(String email, String password);   // throws AuthException on failure
    Future<void> register(String name, String email, String password);
    Future<void> logout();
    Map<String, String> get headers;  // {'Authorization': 'Bearer <token>'} or empty
  }
  class AuthException implements Exception { AuthException(this.message); final String message; }
  ```

- [ ] **Step 1: Write the failing test**

```dart
// test/services/auth_service_test.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/services/auth_service.dart';

void main() {
  test('login stores a bearer token', () async {
    final client = MockClient((req) async {
      expect(req.headers['Authorization'], 'Bearer the-token');
      return http.Response(jsonEncode({'token': 'the-token', 'user': {'id': 1}}), 200);
    });
    final auth = AuthService('http://x:8002', client: client);
    await auth.login('a@b.c', 'password');
    expect(auth.isAuthenticated, true);
    expect(auth.authHeaders['Authorization'], 'Bearer the-token');
  });

  test('login failure throws AuthException', () async {
    final client = MockClient((req) async =>
        http.Response(jsonEncode({'detail': 'bad creds'}), 401));
    final auth = AuthService('http://x:8002', client: client);
    expect(() => auth.login('a@b.c', 'bad'), throwsA(isA<AuthException>()));
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL, `AuthService` undefined.

- [ ] **Step 3: Implement**

```dart
// lib/services/auth_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;

class AuthException implements Exception {
  AuthException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AuthService {
  AuthService(this._base, {http.Client? client}) : _client = client ?? http.Client();
  final String _base;
  final http.Client _client;
  String? _token;

  String? get token => _token;
  bool get isAuthenticated => _token != null;
  Map<String, String> get authHeaders =>
      _token == null ? {} : {'Authorization': 'Bearer $_token'};

  Uri _u(String p) => Uri.parse('$_base$p');

  Future<void> login(String email, String password) async =>
      _exchange('/api/auth/login', {'email': email, 'password': password});

  Future<void> register(String name, String email, String password) async =>
      _exchange('/api/auth/register', {'name': name, 'email': email, 'password': password});

  Future<void> _exchange(String path, Map<String, dynamic> body) async {
    final res = await _client
        .post(_u(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      String msg = 'Auth failed (${res.statusCode})';
      try {
        final d = jsonDecode(res.body) as Map<String, dynamic>;
        if (d['detail'] != null) msg = d['detail'].toString();
      } catch (_) {}
      throw AuthException(msg);
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    _token = data['token'] as String?;
    if (_token == null) throw AuthException('No token returned');
  }

  void logout() => _token = null;
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add lib/services/auth_service.dart test/services/auth_service_test.dart
git commit -m "feat: AuthService with JWT login + register + bearer headers"
```

---

### Task 3: Extend LiveApiClient to real protected endpoints

**Files:**
- Modify: `lib/api/api_client.dart`
- Test: `test/api/live_api_client_test.dart`

**Interfaces:**
- Consumes: `AuthService.authHeaders` (Task 2).
- Produces: adds to `LiveApiClient`:
  ```dart
  LiveApiClient(this._base, {AuthService? auth});           // optional auth
  Future<Map<String, dynamic>> dashboardStats();
  Future<List<Message>> getMessages();                       // already exists, now with auth+limit
  Future<void> postMessage({required String source, required String groupName, required String text});
  ```
  `ApiClient` abstract unchanged (LiveApiClient still `implements ApiClient`).

- [ ] **Step 1: Write the failing test**

```dart
// test/services/live_api_client_test.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vigil_app/api/api_client.dart';

void main() {
  test('getMessages parses a list of messages', () async {
    final client = MockClient((req) async => http.Response(jsonEncode([
          {'id': 1, 'source': 'telegram', 'group_name': 'sales', 'sender': '@p',
            'text': 'hi', 'timestamp': '2026-01-01T00:00:00Z', 'importance_score': 9},
        ]), 200));
    final api = LiveApiClient(Uri.parse('http://x:8002'),
        httpClient: client);
    final msgs = await api.getMessages();
    expect(msgs, hasLength(1));
    expect(msgs.first.groupName, 'sales');
    expect(msgs.first.id, '1'); // int -> String
  });

  test('dashboardStats parses totals', () async {
    final client = MockClient((req) async =>
        http.Response(jsonEncode({'total_messages': 42, 'latest_timestamp': null}), 200));
    final api = LiveApiClient(Uri.parse('http://x:8002'), httpClient: client);
    final stats = await api.dashboardStats();
    expect(stats['total_messages'], 42);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL, `LiveApiClient` doesn't take `httpClient`/has no `dashboardStats`.

- [ ] **Step 3: Implement — change constructor and add methods to `LiveApiClient`**

```dart
// lib/api/api_client.dart (edit existing LiveApiClient)
class LiveApiClient implements ApiClient {
  LiveApiClient(this._base, {AuthService? auth, http.Client? httpClient})
      : _auth = auth,
        _http = httpClient ?? http.Client();
  final Uri _base;
  final AuthService? _auth;
  final http.Client _http;
  int _reqId = 0;
  final _feedController = StreamController<FeedItem>.broadcast();
  Timer? _ticker;

  Map<String, String> get _headers {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (_auth != null) h.addAll(_auth!.authHeaders);
    return h;
  }

  Uri _u(String path, [Map<String, dynamic>? q]) => _base
      .resolve(path)
      .replace(queryParameters: q ?? {});

  Future<bool> health() async {
    try {
      final r = await _http.get(_u('/api/health')).timeout(const Duration(seconds: 2));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<Message>> getMessages() async {
    final r = await _http
        .get(_u('/api/messages', {'limit': '100'}), headers: _headers)
        .timeout(const Duration(seconds: 5));
    if (r.statusCode != 200) return [];
    final list = jsonDecode(r.body) as List;
    return list.map((e) => Message.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> postMessage({required String source, required String groupName, required String text}) async {
    await _http.post(_u('/api/messages'),
        headers: _headers,
        body: jsonEncode({'source': source, 'group_name': groupName, 'sender': 'vigil-app', 'text': text}));
  }

  Future<Map<String, dynamic>> dashboardStats() async {
    final r = await _http.get(_u('/api/dashboard/stats'), headers: _headers)
        .timeout(const Duration(seconds: 5));
    if (r.statusCode != 200) return {};
    return (jsonDecode(r.body) as Map).cast<String, dynamic>();
  }

  // existing getAlerts/getConnectors/alertsFeed/connectAlerts/disconnectAlerts/modeName unchanged
}
```

Add the import to the top of `api_client.dart`:
```dart
import '../services/auth_service.dart';
```

- [ ] **Step 4: Run test to verify it passes + regression**

Run: `& C:\tools\flutter\bin\flutter.bat test`
Expected: new 2 tests pass; existing suite still 28 passing.

- [ ] **Step 5: Commit**

```bash
git add lib/api/api_client.dart test/services/live_api_client_test.dart
git commit -m "feat: LiveApiClient uses auth + real message/stats endpoints"
```

---

### Task 4: FeedClient (WebSocket `/ws` with backoff) + wire into AppState

**Files:**
- Create: `lib/services/feed_client.dart`
- Modify: `lib/api/api_client.dart` (add a `Stream<Map<String,dynamic>> liveFeed()` to `LiveApiClient`)
- Test: `test/services/feed_client_test.dart`

**Interfaces:**
- Consumes: `LiveApiClient._u('/ws')` ws URL.
- Produces:
  ```dart
  class FeedClient {
    FeedClient(String wsUrl);
    Stream<Map<String, dynamic>> stream();  // parsed JSON dicts from /ws
    void connect(); void close();
  }
  ```
  `LiveApiClient.liveFeed()` → `Stream<FeedItem>` mapping `FeedClient.stream()` via `FeedItem.fromJson`.

- [ ] **Step 1: Write the failing test**

```dart
// test/services/feed_client_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/feed_client.dart';

void main() {
  test('constructs and closes without WebSocket server', () async {
    final fc = FeedClient('ws://localhost:9999/ws no-op (never connects)');
    // start() may throw; close must be safe
    fc.close(); // must not throw
    expect(fc, isNotNull);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL, `FeedClient` undefined.

- [ ] **Step 3: Implement**

```dart
// lib/services/feed_client.dart
import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';

class FeedClient {
  FeedClient(this._url);
  final String _url;
  final _controller = StreamController<Map<String, dynamic>>.broadcast();
  WebSocketChannel? _channel;
  Timer? _retry;
  bool _closed = false;

  Stream<Map<String, dynamic>> stream() => _controller.stream;

  void start() {
    if (_closed) return;
    try {
      _channel = WebSocketChannel.connect(Uri.parse(_url));
      _channel!.stream.listen(_onData, onError: (_) => _scheduleRetry(),
          onDone: _scheduleRetry, cancelOnError: true);
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _onData(dynamic d) {
    if (d is String) {
      try {
        final m = jsonDecode(d);
        if (m is Map<String, dynamic>) _controller.add(m);
      } catch (_) {}
    }
  }

  void _scheduleRetry() {
    if (_closed) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), start);
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    try { _channel?.sink.close(); } catch (_) {}
  }
}
```

Add to `live_api_client.dart`:
```dart
  Stream<FeedItem> liveFeed() {
    // ws path from base
    final wsUrl = _base.replace(scheme: _base.scheme == 'https' ? 'wss' : 'ws').toString() + '/ws';
    final fc = FeedClient(wsUrl);
    fc.start();
    return fc.stream().map((m) => FeedItem.fromJson(m));
  }
```
Add import `../services/feed_client.dart` to `api_client.dart`.

- [ ] **Step 4: Run test to verify it passes + regression suite**

Expected: PASS + whole suite green.

- [ ] **Step 5: Commit**

```bash
git add lib/services/feed_client.dart lib/api/api_client.dart test/services/feed_client_test.dart
git commit -m "feat: FeedClient WebSocket with reconnect + liveFeed stream"
```

---

### Task 5: Wire AppState to live data + Settings server URL

**Files:**
- Modify: `lib/state/app_state.dart`
- Modify: `lib/screens/settings_screen.dart`
- Modify: `lib/main.dart`
- Test: `test/state/app_state_test.dart` (extend), `test/settings_screen_test.dart`

**Interfaces:**
- Consumes: `SettingsStore` (Task 1), `AuthService` (Task 2), `LiveApiClient.liveFeed()` (Task 4).
- Produces: `AppState.init({AuthService? auth, SettingsStore? settings})` still loads health/messages/alerts; new helper `AppState.configuredApi(LiveApiClient)`; main builds store→auth→client→state.

- [ ] **Step 1: Write failing test (AppState init with live-ish api renders)**

```dart
// test/state/app_state_test.dart (add)
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/services/auth_service.dart';
import 'package:vigil_app/state/app_state.dart';

test('resolve from url builds live and loads stats without auth headers', () async {
  final api = LiveApiClient(Uri.parse('http://localhost:1')); // unreachable
  final state = AppState(api);
  await state.init();
  expect(state.modeName, 'live');
  expect(state.messages, isEmpty); // no server -> no data
  state.dispose();
});
```

- [ ] **Step 2: Run to verify fail**

Expected: FAIL, compile error (signature/class mismatch) OR `isLive` false because health false.

- [ ] **Step 3: Implement main.dart flow + settings screen binding**

```dart
// lib/main.dart (replace body)
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = SettingsStore();
  await store.load();
  final api = LiveApiClient(Uri.parse(store.getBaseUrl()));
  final state = AppState.withLiveFallback(api, () => MockApiClient());
  await state.init();
  runApp(VigilApp(state: state, store: store));
}
```

Add to `app_state.dart`:
```dart
  factory AppState.withLive(ApiClient live, ApiClient Function() fallback) {
    return AppState(live);
  }
```
Do NOT change `init()` semantics — it stays. (LiveApiClient getMessages returns [] when backend down, which is how offline self-reports.)

`settings_screen.dart` becomes Stateful if needed to show the persisted URL; wire the `TextField` to `SettingsStore` (pass `store` into `SettingsScreen`). Add a `Server URL` read-only display + mode tile (already present).

- [ ] **Step 4: Run full test + chrome build**

Expected: 28+ tests pass; `flutter build web` succeeds.

- [ ] **Step 5: Commit**

```bash
git add lib/main.dart lib/state/app_state.dart lib/screens/settings_screen.dart test/state/app_state_test.dart
git commit -m "feat: configure live client from Settings store + show mode"
```

---

(Note: tasks continue below — native Android + build.)

### Task 6: Native Kotlin plugin shell + TTS + wake word

**Files:**
- Create: `android/app/src/main/kotlin/com/vigil/vigil_app/VigilPlugin.kt`
- Modify: `android/app/src/main/kotlin/com/vigil/vigil_app/MainActivity.kt` (register `configureFlutterEngine` → add a `MethodChannel`)
- Keep Dart-side `WakeWordService`/`TtsService` calling channels.

**Approach:** A single `VigilPlugin.kt` `MethodChannel` (`com.vigil/native`) handling `'tts_speak'`, `'wake_enabled'`, `'volume_duck'`, `'volume_restore'`, `'launch_app'`, `'media_play'`, `'clipboard_read'`, `'clipboard_write'`, `'device_battery'`. Use `android.text.TextToSpeech` for TTS and `android.speech.SpeechRecognizer` for wake.

Because this task is Android-native-only and cannot be unit-tested in `flutter test`, the plan gate is: **Dart side stays compile-clean and tests green**; Kotlin compiles via `flutter analyze`(no) and `flutter build apk --debug` (requires JDK — Task 7 first).

- [ ] **Step 1 (pending JDK): write VigilPlugin.kt**

```kotlin
// android/app/src/main/kotlin/com/vigil/vigil_app/VigilPlugin.kt
package com.vigil.vigil_app

import android.content.Context
import android.speech.tts.TextToSpeech
import androidx.annotation.NonNull
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel.Result
import java.util.Locale

class VigilPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var tts: TextToSpeech
    private lateinit var channel: MethodChannel
    private var context: Context? = null

    override fun onAttachedToEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        tts = TextToSpeech(context) { }
        tts.language = Locale.US
        channel = MethodChannel(binding.binaryMessenger, "com.vigil/native")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: Result) {
        when (call.method) {
            "tts_speak" -> {
                tts.speak(call.argument<String>("text"), TextToSpeech.QUEUE_ADD, null, "vigil")
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        tts.shutdown()
    }
}
```

- [ ] **Step 2: Register the plugin on the engine in MainActivity**

```kotlin
// android/app/src/main/kotlin/com/vigil/vigil_app/MainActivity.kt
override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    VigilPlugin().onAttachedToEngine(flutterEngine.dartExecutor.binaryMessenger)
}
```
Adapt package path to the actual one in the project (see `android/app/build.gradle` `applicationId` / kt dir).

- [ ] **Step 3: Run debug build (after Task 7 installs JDK)**

Run: `& C:\tools\flutter\bin\flutter.bat build apk --debug`
Expected: APK produced; Kotlin + Dart compile.

- [ ] **Step 4: Commit**

```bash
git add android/app/src/main/kotlin/*vigil* android/app/src/main/java/*MainActivity.kt 2>/dev/null || true
git commit -m "feat: native Android plugin shell with TTS channel"
```

---

### Task 7: Install JDK + set JAVA_HOME + first APK build

**Files:** none (env/toolchain only).

- [ ] **Step 1: Install JDK 17 (Temurin)**

Download + install to `C:\Program Files\Eclipse Adoptium` (or `winget install EclipseAdoptium.Temurin.17.JDK` if available). Set env:
```
setx JAVA_HOME "C:\Program Files\Eclipse Adoptium\jdk-17.0.x"
setx PATH "%PATH%;%JAVA_HOME%\bin"
```

- [ ] **Step 2: Verify**

Run: `java -version` → shows 17.x.

- [ ] **Step 3: Set up Android SDK env (already present at SDK 34). Ensure `ANDROID_HOME`.**

- [ ] **Step 4: Build debug APK**

Run: `& C:\tools\flutter\bin\flutter.bat build apk --debug`
Expected: `.apk` in `build/app/outputs/flutter-apk/`.

- [ ] **Step 5: Commit (note env)**

```bash
git add -A
git commit -m "chore: toolchain for Android apk build (JDK 17)"
```

---

### Task 8: Remaining native channels (media, launcher, notification, wake recog)

**Files:**
- Modify: `android/.../VigilPlugin.kt`
- Modify: `lib/services/assistant_services.dart`, `notification_service.dart`, `reply_service.dart`, `wake_word_service.dart`
- Test: Dart-side unit tests (channels no-op off-Android); no JVM test.

Extend `VigilPlugin.onMethodCall`:
- `"wake_enabled"` (int) → arm `SpeechRecognizer` continuous listener on a worker; emits `wake_result` events on the channel.
- `"volume_duck"` / `"volume_restore"` → `AudioManager` `adjustStreamVolume(VolumeManager.STREAM_MUSIC, DIRECTION_DOWN/UPSAME)`.
- `"launch_app"` ({`package`}) → `PackageManager` + `Intent`.
- `"media_play"` / `"media_pause"` → `MediaControllerCompat` on active session (or launch default player).
- `"clipboard_read"`/`"clipboard_write"` → `ClipboardManager`.
- `"battery"` → `BatteryManager`.

Dart services already exist; wire them to `MethodChannel("com.vigil/native")`. Keep their existing graceful no-ops when the platform is not Android (unchanged tests).

- [ ] **Step 1: Add Dart channel calls in `lib/services/assistant_services.dart`**

Keep current signatures; replace `MethodChannel(...)` invokes with real strings. Do NOT change public method names.

- [ ] **Step 2: Extend the Kotlin `when` with all capability methods**

Implement a stub `result.success(mapOf("ok" to true))` for each to keep it compiling, then fill real device calls.

- [ ] **Step 3: Verify: debug APK build compiles + Chrome test suite green**

Run: `flutter test` + `flutter build apk --debug`.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: wire all 12 native capabilities through VigilPlugin + Dart bridge"
```

---

### Task 9: Notify/reply + TTS alert loop wiring (Dart + notifications)

**Files:**
- Create: `lib/services/notification_service.dart`
- Add dep: `flutter_local_notifications` to `pubspec.yaml` (version `^17.0.0`).
- Modify: `lib/services/reply_service.dart`, `lib/services/notification_speak_service.dart`
- Test: `test/services/notification_service_test.dart` (no-op off-Android + pending notifications are test-managed)

- [ ] **Step 1: Add dependency**

```yaml
  flutter_local_notifications: ^17.0.0
```
Run: `& C:\tools\flutter\bin\flutter.bat pub get`

- [ ] **Step 2: Write failing Dart test (channel no-op off-Android)**

- [ ] **Step 3: Implement `NotificationService`**

- `showAlert(Alert a)` — creates a notification with a `RemoteInput`-enabled reply action.
- `onReply(Message)` — pass to `ReplyViaNotification` which posts via `LiveApiClient.postMessage` when live.
- Off-Android: `show()` logs/no-ops (+ pending `flutter_local_notifications` init).

- [ ] **Step 4: Run test + regression**

Expected: suite green (notification service no-ops in tests).

- [ ] **Step 5: Commit**

```bash
git add pubspec.yaml lib/services/notification_service.dart lib/services/reply_service.dart
git commit -m "feat: flutter_local_notifications Alert + RemoteInput reply; wire ReplyService"
```

---

### Task 10: Final gate — full suite + release APK

**Files:** none (verification)

- [ ] **Step 1: Run full analyze + test**

Run: `& C:\tools\flutter\bin\flutter.bat analyze` then `& C:\tools\flutter\bin\flutter.bat test`
Expected: no errors (pre-existing Task-3 note tolerated); all tests green.

- [ ] **Step 2: Chrome smoke (mock/demo)**

Run: `& C:\tools\flutter\bin\flutter.bat run -d chrome` — login → FREE ACCESS → dashboards (mock).

- [ ] **Step 3: Build release APK**

Run: `& C:\tools\flutter\bin\flutter.bat build apk --release`
Expected: `build/app/outputs/flutter-apk/app-release.apk`.

- [ ] **Step 4: Verify artifact exists + size**

Run: `Get-Item "build\app\outputs\flutter-apk\app-release.apk"`

- [ ] **Step 5: Commit (empty allowed — skip if nothing changed)**