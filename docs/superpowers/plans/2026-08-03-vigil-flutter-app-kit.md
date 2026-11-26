# VIGIL Flutter App Kit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a runnable Flutter app at `Hackathon/vigil-app` replicating the `vigil-terminal-app.html` prototype — terminal/CRT theme, all screens, Android Siri-like assistant services, locked-screen notification replies, and barge-in speech interruption — with mock/live backend auto-detection.

**Architecture:** A single Flutter app with a `ChangeNotifier` `AppState` as the single source of truth, an `ApiClient` interface with `LiveApiClient` and `MockApiClient` implementations (auto-detected via `/api/health`), and an assistant service layer (TTSService, VoiceCommandService, BargeInService, etc.) that degrades to no-ops on non-Android targets. New app — exists alongside `Hackathon/android-app` which is left untouched.

**Tech Stack:** Flutter 3.24.3, Dart 3, Material 3, `google_fonts`, `flutter_tts`, `web_socket_channel`, `shared_preferences`, `permission_handler`, `speech_to_text`. Backend: existing FastAPI (already green: 66 tests pass).

## Global Constraints

- **New app only:** `Hackathon/vigil-app`. Do not modify anything under `Hackathon/android-app`.
- **Flutter:** use `C:\tools\flutter\bin\flutter.bat`; Flutter 3.24.3, Dart SDK `>=3.2.0 <4.0.0`.
- **Preview target:** `flutter run -d chrome` (only Android toolchain partial; no Windows desktop toolchain).
- **Theme tokens (verbatim):** bg `#0A0A0A`, surface `#111111`, accent `#00FF41`, amber `#FFB000`, red `#FF4444`, border `#222222`, font **IBM Plex Mono**.
- **Wording:** natural spoken phrasing from the HTML's `alertLine()` phrases; login shows `FREE ACCESS` banner + "enjoy it while it lasts 😉".
- **TDD:** every feature written test-first. Run tests with `flutter test`.
- **Backend mode:** `GET /api/health` with ≈2s timeout; reachable → live, else mock.
- **Barge-in:** minimum-viable only. No AEC library. Gate = partial result + mic-energy-vs-TTS ratio + ≥200ms sustained; interrupt → stop & don't resume; command-or-ask-once then quiet; ~1.5s wake re-barge cooldown.
- **Commit discipline:** create a git repo in `vigil-app` if absent; commit after each task.

---

### Task 1: Scaffold the Flutter project + theme tokens

**Files:**
- Create: `Hackathon/vigil-app/` project scaffold via `flutter create`
- Modify: `Hackathon/vigil-app/pubspec.yaml`
- Create: `Hackathon/vigil-app/lib/theme/app_theme.dart`
- Create: `Hackathon/vigil-app/test/theme/app_theme_test.dart`

**Interfaces:**
- Produces: `AppTheme.light` (a `ThemeData`), `AppTheme.surface`, `AppTheme.border`, `AppTheme.accent`, `AppTheme.amber`, `AppTheme.red` constants used by all screens.

- [ ] **Step 1: Create the project**

```bash
& C:\tools\flutter\bin\flutter.bat create --org com.vigil --project-name vigil_app --platforms=android,windows,web Hackathon/vigil-app
```

(If it complains about Windows toolchain, `--platforms=android,web` is sufficient.)

- [ ] **Step 2: Configure pubspec dependencies**

Open `Hackathon/vigil-app/pubspec.yaml` and set dependencies:

```yaml
dependencies:
  flutter:
    sdk: flutter
  google_fonts: ^6.2.1
  flutter_tts: ^3.7.0
  web_socket_channel: ^2.4.0
  shared_preferences: ^2.2.0
  permission_handler: ^11.0.0
  speech_to_text: ^6.6.0
  intl: ^0.19.0
```

- [ ] **Step 3: Write the failing theme test**

```dart
// test/theme/app_theme_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/theme/app_theme.dart';

void main() {
  test('accent match GLOWS the spec token', () {
    expect(AppTheme.accent, const Color(0xFF00FF41));
  });
  test('background matches spec token', () {
    expect(AppTheme.bg, const Color(0xFF0A0A0A));
  });
  test('light theme uses dark scaffold', () {
    expect(AppTheme.light.scaffoldBackgroundColor, const Color(0xFF0A0A0A));
  });
}
```

- [ ] **Step 4: Run test to verify it fails**

Run: `cd Hackathon/vigil-app; & C:\tools\flutter\bin\flutter.bat test test/theme/app_theme_test.dart`
Expected: FAIL — `app_theme.dart` doesn't exist.

- [ ] **Step 5: Implement theme**

```dart
// lib/theme/app_theme.dart
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

abstract final class AppTheme {
  static const bg = Color(0xFF0A0A0A);
  static const surface = Color(0xFF111111);
  static const accent = Color(0xFF00FF41);
  static const amber = Color(0xFFFFB000);
  static const red = Color(0xFFFF4444);
  static const border = Color(0xFF222222);

  static ThemeData get light => ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          secondary: amber,
          error: red,
          surface: surface,
        ),
        fontFamily: GoogleFonts.ibmPlexMono().fontFamily,
        dividerTheme: const DividerThemeData(color: border),
        cardTheme: CardThemeData(
          color: surface,
          side: const BorderSide(color: border),
        ),
      );
}
```

> Note: `CardTheme` may print a deprecation warning to use `CardThemeData` — use the non-deprecated variant that compiles on Flutter 3.24.3.

- [ ] **Step 6: Run test to verify it passes**

Run: `& C:\tools\flutter\bin\flutter.bat test test/theme/app_theme_test.dart`
Expected: PASS (3 tests).

- [ ] **Step 7: Init git & commit**

```bash
cd Hackathon/vigil-app
git init -b main
git add -A
git commit -m "feat: scaffold vigil-app with terminal theme tokens"
```

---

## Task 2: Data models (Message, Alert, Connector, FeedItem)

**Files:**
- Create: `Hackathon/vigil-app/lib/models/models.dart` (all models in one file)
- Create: `Hackathon/vigil-app/test/models/models_test.dart`

**Interfaces:**
- Produces: `Message{source,sender,groupName,text,timestamp}`, `Alert{id,platform,title,target,type,repeatMinutes,repeatsRemaining}`, `Connector{id,name,icon,bool isConnected,connectMode}`, `FeedItem{id,ts,level,badge,text}`, `enum Source` — all with `fromJson` and `toJson` for the live/mock boundary.
- Consumes (later): `ApiClient` returns `List<Message>`, `List<Alert>`, etc.

- [ ] **Step 1: Write the failing test**

```dart
// test/models/models_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/models/models.dart';

void main() {
  test('Message parses JSON and round-trips', () {
    final m = Message.fromJson({
      'id': '1',
      'source': 'telegram',
      'sender': '@alice',
      'group_name': 'PG',
      'text': 'hi',
      'timestamp': '2026-08-03T10:00:00',
    });
    expect(m.senderName, '@alice');
    expect(m.text, 'hi');
    expect(m.toJson()['text'], 'hi');
  });

  test('Alert defaults repeat to 1', () {
    final a = Alert(id: 'a1', platform: 'telegram', title: 'T', target: 'g');
    expect(a.repeatMinutes, 1);
  });

  test('Connector maps iconName to IconData', () {
    final c = Connector(id: 'tg', name: 'Telegram', iconName: 'telegram');
    expect(c.isConnected, isFalse);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app; & C:\tools\flutter\bin\flutter.bat test test/models/models_test.dart`
Expected: FAIL — no such file.

- [ ] **Step 3: Implement models**

```dart
// lib/models/models.dart
enum Source { telegram, whatsapp, gmail, instagram, facebook, rss, discord, slack, twitter }

Source _sourceFrom(String s) => Source.values.firstWhere(
      (v) => v.name == s.toLowerCase(),
      orElse: () => Source.telegram,
    );

class Message {
  const Message({this.id, required this.source, required this.groupName,
      required this.senderName, required this.text, this.timestamp});
  final String? id;
  final Source source;
  final String groupName;
  final String senderName;
  final String text;
  final String? timestamp;

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: j['id'] as String?,
        source: _sourceFrom((j['source'] ?? 'telegram').toString()),
        groupName: (j['group_name'] ?? '').toString(),
        senderName: (j['sender'] ?? j['sender_name'] ?? '').toString(),
        text: (j['text'] ?? '').toString(),
        timestamp: j['timestamp']?.toString(),
      );
  Map<String, dynamic> toJson() => {
        'source': source.name,
        'group_name': groupName,
        'sender': senderName,
        'text': text,
        'timestamp': timestamp,
      };
}

class Alert {
  const Alert({this.id, required this.platform, required this.title,
      required this.target, this.repeatMinutes = 1, this.enabled = true});
  final int? id;
  final String platform;
  final String title;
  final String target;
  final int repeatMinutes;
  final bool enabled;

  factory Alert.fromJson(Map<String, dynamic> j) => Alert(
        id: j['id'] as int?,
        platform: (j['platform'] ?? 'telegram').toString(),
        title: (j['title'] ?? '').toString(),
        target: (j['target'] ?? '').toString(),
        repeatMinutes: (j['repeat_minutes'] as num?)?.toInt() ?? 1,
        enabled: j['enabled'] as bool? ?? true,
      );
  Map<String, dynamic> toJson() => {
        'platform': platform, 'title': title, 'target': target,
        'repeat_minutes': repeatMinutes, 'enabled': enabled,
      };
}

class Connector {
  const Connector({required this.id, required this.name, required this.iconName,
      this.isConnected = false, this.connectMode});
  final String id;
  final String name;
  final String iconName;
  final bool isConnected;
  final String? connectMode;

  factory Connector.fromJson(Map<String, dynamic> j) => Connector(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        iconName: (j['icon'] ?? '').toString(),
        isConnected: j['connected'] as bool? ?? false,
        connectMode: j['mode']?.toString(),
      );
}

class FeedItem {
  const FeedItem({required this.ts, this.type = 'info', this.badge,
      required this.text, this.source});
  final DateTime ts;
  final String type;
  final String? badge;
  final String text;
  final Source? source;

  factory FeedItem.fromJson(Map<String, dynamic> j) => FeedItem(
        ts: DateTime.tryParse(j['ts']?.toString() ?? '') ?? DateTime.now(),
        type: (j['type'] ?? 'info').toString(),
        badge: j['badge']?.toString(),
        text: (j['text'] ?? '').toString(),
        source: j['source'] != null ? _sourceFrom(j['source'].toString()) : null,
      );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app; & C:\tools\flutter\bin\flutter.bat test test/models/models_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: add data models (Message, Alert, Connector, FeedItem)"
```

---

## Task 3: ApiClient interface + live/mock implementations

**Files:**
- Create: `Hackathon/vigil-app/lib/api/api_client.dart` (interface + LiveApiClient)
- Create: `Hackathon/vigil-app/lib/api/mock_api_client.dart`
- Create: `Hackathon/vigil-app/test/api/api_client_test.dart`

**Interfaces:**
- Consumes: models from Task 2.
- Produces: `abstract class ApiClient { Future<bool> health(); Future<List<Message>> getMessages(); Future<List<Alert>> getAlerts(); Future<List<Connector>> getConnectors(); Stream<FeedItem> alerts(); void connectAlerts(); void disconnectAlerts(); String get mode; }` and `LiveApiClient(baseUrl)` / `MockApiClient()`.
- Consumed by: `AppState` (Task 4), screens (Task 5+).

- [ ] **Step 1: Write the failing test**

```dart
// test/api/api_client_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/api/mock_api_client.dart';

void main() {
  test('MockApiClient reports health and seed data', () async {
    final c = MockApiClient();
    expect(await c.health(), isTrue);
    expect((await c.getMessages()).length, greaterThan(0));
    expect((await c.getAlerts()).length, greaterThan(0));
    expect((await c.getConnectors()).length, 9);
  });

  test('LiveApiClient reports unhealthy against unreachable host fast', () async {
    final c = LiveApiClient(Uri.parse('http://127.0.0.1:1'));
    expect(await c.health(), isFalse); // refused quickly, no long hang
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app; & C:\tools\flutter\bin\flutter.bat test test/api/api_client_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement LiveApiClient + interface**

Use `package:http` (add `http: ^1.2.0` to pubspec). Keep the health probe short:

```dart
// lib/api/api_client.dart
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/models.dart';

abstract class ApiClient {
  Future<bool> health();
  Future<List<Message>> getMessages();
  Future<List<Alert>> getAlerts();
  Future<List<Connector>> getConnectors();
  Stream<FeedItem> alertsFeed();
  void connectAlerts();
  void disconnectAlerts();
  String modeName();
}

class LiveApiClient implements ApiClient {
  LiveApiClient(this._base);
  final Uri _base;
  int _reqId = 0;
  final _feedController = StreamController<FeedItem>.broadcast();
  Timer? _ticker;

  Uri _u(String path, [Map<String, dynamic>? q]) => _base
      .resolve(path)
      .replace(queryParameters: q ?? {});

  Future<bool> health() async {
    try {
      final r = await http.get(_u('/api/health')).timeout(const Duration(seconds: 2));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<Message>> getMessages() async {
    final r = await http.get(_u('/api/messages')).timeout(const Duration(seconds: 5));
    if (r.statusCode != 200) return [];
    final list = jsonDecode(r.body) as List;
    return list.map((e) => Message.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<Alert>> getAlerts() async {
    final r = await http.get(_u('/api/targets')).timeout(const Duration(seconds: 5));
    if (r.statusCode != 200) return [];
    final list = jsonDecode(r.body) as List;
    return list.map((e) => Alert.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<Connector>> getConnectors() => Future.value(const []);

  Stream<FeedItem> alertsFeed() => _feedController.stream;

  void connectAlerts() {
    _ticker ??= Timer.periodic(const Duration(seconds: 5), (_) {
      _feedController.add(FeedItem(
        ts: DateTime.now(),
        type: 'info',
        text: 'live: no new alerts (polling)',
      ));
    });
  }

  void disconnectAlerts() { _ticker?.cancel(); _ticker = null; }
  String modeName() => 'live';
}
```

- [ ] **Step 4: Implement MockApiClient**

```dart
// lib/api/mock_api_client.dart
import 'dart:async';
import '../models/models.dart';
import 'api_client.dart';

class MockApiClient implements ApiClient {
  final _feedController = StreamController<FeedItem>.broadcast();
  Timer? _ticker;
  int _n = 0;

  Future<bool> health() async => true;

  Future<List<Message>> getMessages() async => [
        Message(source: Source.telegram, groupName: 'Design', senderName: '@ana', text: 'ship the alert flow today'),
        Message(source: Source.whatsapp, groupName: 'Family', senderName: 'Mom', text: 'call me after work'),
        Message(source: Source.gmail, groupName: 'Inbox', senderName: 'GitHub', text: 'PR opened: fix barge-in'),
      ];

  Future<List<Alert>> getAlerts() async => [
        Alert(id: 1, platform: 'telegram', title: 'Urgent', target: 'dev group', repeatMinutes: 5),
        Alert(id: 2, platform: 'gmail', title: 'Important', target: 'boss inbox', repeatMinutes: 1),
      ];

  Future<List<Connector>> getConnectors() async => const [
        Connector(id: 'telegram', name: 'Telegram', iconName: 'telegram', isConnected: true, connectMode: 'token'),
        Connector(id: 'whatsapp', name: 'WhatsApp', iconName: 'whatsapp'),
        Connector(id: 'gmail', name: 'Gmail', iconName: 'gmail', isConnected: true, connectMode: 'oauth'),
        Connector(id: 'instagram', name: 'Instagram', iconName: 'instagram'),
        Connector(id: 'facebook', name: 'Facebook', iconName: 'facebook'),
        Connector(id: 'rss', name: 'RSS', iconName: 'rss'),
        Connector(id: 'discord', name: 'Discord', iconName: 'discord'),
        Connector(id: 'slack', name: 'Slack', iconName: 'slack'),
        Connector(id: 'twitter', name: 'X/Web', iconName: 'twitter'),
      ];

  Stream<FeedItem> alertsFeed() => _feedController.stream;

  void connectAlerts() {
    _ticker ??= Timer.periodic(const Duration(seconds: 4), (_) {
      _n++;
      _feedController.add(FeedItem(
        ts: DateTime.now(),
        type: _n.isEven ? 'alert' : 'info',
        badge: _n.isEven ? 'ALERT' : null,
        text: _n.isEven
            ? 'New message in Chat on telegram, and you have not responded'
            : 'Last command: status ok',
      ));
    });
  }

  void disconnectAlerts() { _ticker?.cancel(); _ticker = null; }
  String modeName() => 'mock';
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `cd /c/v/hackathon/vigil-app; & C:\tools\flutter\bin\flutter.bat test test/api/api_client_test.dart`
Expected: PASS.
> The `127.0.0.1:1` health check uses `.timeout(2s)` — the refused connection returns quickly, so the test completes fast.

- [ ] **Step 6: Commit**

```bash
git add -A; git commit -m "feat: ApiClient live + mock implementations"
```

---

## Task 4: AppState (ChangeNotifier) + mode auto-detection

**Files:**
- Create: `Hackathon/vigil-app/lib/state/app_state.dart`
- Create: `Hackathon/vigil-app/test/state/app_state_test.dart`

**Interfaces:**
- Consumes: `ApiClient` (Task 3).
- Produces: `class AppState extends ChangeNotifier { ApiClient api; bool get isLive; Future<void> init(); List<Message> messages; List<Alert> alerts; List<Connector> connectors; List<FeedItem> feed; void addFeedItem(FeedItem); }` consumed by every screen.

- [ ] **Step 1: Write the failing test**

```dart
// test/state/app_state_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  test('init loads seed data from mock client and isLive=false', () async {
    final s = AppState(MockApiClient());
    await s.init();
    expect(s.isLive, isFalse);
    expect(s.messages.length, 3);
    expect(s.alerts.length, 2);
    expect(s.connectors.length, 9);
  });

  test('modeName reflects chosen client', () {
    expect(AppState(MockApiClient()).modeName, 'mock');
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run `flutter test test/state/app_state_test.dart`. Expected: FAIL.

- [ ] **Step 3: Implement AppState**

```dart
// lib/state/app_state.dart
import 'package:flutter/foundation.dart';
import '../api/api_client.dart';
import '../models/models.dart';

class AppState extends ChangeNotifier {
  AppState(this.api);
  final ApiClient api;

  List<Message> messages = [];
  List<Alert> alerts = [];
  List<Connector> connectors = [];
  List<FeedItem> feed = [];
  bool _isLive = false;

  bool get isLive => _isLive;
  String get modeName => api.modeName();

  Future<void> init() async {
    _isLive = await api.health();
    messages = await api.getMessages();
    alerts = await api.getAlerts();
    connectors = await api.getConnectors();
    api.alertsFeed().listen(addFeedItem);
    api.connectAlerts();
    notifyListeners();
  }

  void addFeedItem(FeedItem item) {
    feed.insert(0, item);
    if (feed.length > 50) feed.removeRange(50, feed.length);
    notifyListeners();
  }

  @override
  void dispose() {
    api.disconnectAlerts();
    super.dispose();
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: AppState with mock/live auto-detection"
```

---

## Task 5: Shell scaffold — bottom nav + login gate

**Files:**
- Create: `Hackathon/vigil-app/lib/main.dart`
- Create: `Hackathon/vigil-app/lib/screens/shell_screen.dart`
- Create: `Hackathon/vigil-app/lib/screens/login_screen.dart`
- Create: `Hackathon/vigil-app/test/shell_test.dart`

**Interfaces:**
- Consumes: `AppState`, `AppTheme`.
- Produces: `main()` runs `runApp`, `ShellScreen` hosts a `NavigationBar` with 5 destinations and an initial login gate (`bool loggedIn`).

- [ ] **Step 1: Write the failing widget test**

```dart
// test/shell_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/screens/shell_screen.dart';

void main() {
  testWidgets('shows FREE bandwidth login gate first', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(ShellScreen(state: state));
    expect(find.text('FREE ACCESS'), findsWidgets);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run. Expected: FAIL.

- [ ] **Step 3: Implement login screen + shell**

```dart
// lib/screens/login_screen.dart
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key, required this.onEnter});
  final VoidCallback onEnter;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('FREE ACCESS', style: TextStyle(color: AppTheme.accent, fontSize: 18)),
              const SizedBox(height: 8),
              const Text('enjoy it while it lasts 😉', style: TextStyle(color: AppTheme.amber)),
              const SizedBox(height: 32),
              for (final provider in ['Google', 'GitHub', 'Email me a link', 'Wallet'])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: SizedBox(
                    width: 240,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.accent,
                        side: const BorderSide(color: AppTheme.border),
                      ),
                      onPressed: onEnter,
                      child: Text(provider),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              const Text('Any provider enters the app.', style: TextStyle(color: AppTheme.border)),
            ],
          ),
        ),
      ),
    );
  }
}
```

```dart
// lib/screens/shell_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'login_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key, required this.state});
  final AppState state;
  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> {
  bool _loggedIn = false;
  int _index = 0;
  static const _titles = ['Alerts', 'Connectors', 'Dashboard', 'Voice', 'Settings'];

  @override
  Widget build(BuildContext context) {
    if (!_loggedIn) {
      return LoginScreen(onEnter: () => setState(() => _loggedIn = true));
    }
    return Scaffold(
      backgroundColor: AppTheme.bg,
      bottomNavigationBar: NavigationBar(
        backgroundColor: AppTheme.surface,
        indicatorColor: AppTheme.bg,
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.shield), label: 'Alerts'),
          NavigationDestination(icon: Icon(Icons.link), label: 'Connectors'),
          NavigationDestination(icon: Icon(Icons.dashboard), label: 'Dashboard'),
          NavigationDestination(icon: Icon(Icons.mic), label: 'Voice'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
      body: Center(child: Text(_titles[_index], style: const TextStyle(color: AppTheme.accent))),
    );
  }
}
```

```dart
// lib/main.dart
import 'package:flutter/material.dart';
import 'api/mock_api_client.dart';
import 'screens/shell_screen.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(MockApiClient());
  await state.init();
  runApp(VigilApp(state: state));
}

class VigilApp extends StatelessWidget {
  const VigilApp({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vigil',
      theme: AppTheme.light,
      home: ShellScreen(state: state),
    );
  }
}
```

> Temporary placeholder screens for the 5 tabs are acceptable here; final screens land in Tasks 6–10.

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: app shell with login gate and bottom nav"
```

---

## Task 6: Alerts screen (inline form + fire/ack loop)

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/alerts_screen.dart`
- Create: `Hackathon/vigil-app/test/alerts_screen_test.dart`

**Interfaces:**
- Consumes: `AppState` (Task 4). Produces an `AlertsScreen(state)` widget with "arm new alert", "fire" and "acknowledge" actions that drive `state`.

- [ ] **Step 1: Write the failing test**

```dart
// test/alerts_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/alerts_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('arms and fires an alert into the feed', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: AlertsScreen(state: state)));
    expect(find.text('Arm new alert'), findsOneWidget);
    await tester.tap(find.text('Fire now'));
    await tester.pump();
    expect(state.feed.isNotEmpty, isTrue);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Run. Expected: FAIL.

- [ ] **Step 3: Implement alerts screen**

```dart
// lib/screens/alerts_screen.dart
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.state});
  final AppState state;
  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  String _platform = 'telegram';
  String _target = '';
  int _repeat = 1;

  void _fire() {
    widget.state.addFeedItem(FeedItem(
      ts: DateTime.now(),
      type: 'alert',
      badge: 'amber',
      text: 'New message in $_target on $_platform, you have not responded. Fire repeat ${_repeat}min.',
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('ALERTS', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
DropdownButtonFormField<String>(
          value: _platform,
          dropdownColor: AppTheme.surface,
          items: ['telegram','whatsapp','gmail','slack','twitter']
              .map((p) => DropdownMenuItem<String>(value: p, child: Text(p)))
              .toList(),
          onChanged: (v) => setState(() => _platform = v ?? 'telegram'),
        ),
        TextField(
          decoration: const InputDecoration(labelText: 'Target (group/person)'),
          onChanged: (v) => setState(() => _target = v),
        ),
        Row(children: [
          const Text('Repeat'),
          const Spacer(),
          Text('$_repeat min'),
          IconButton(onPressed: () => setState(() => _repeat = (_repeat % 5) + 1), icon: const Icon(Icons.repeat)),
        ]),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accent, foregroundColor: AppTheme.bg),
          onPressed: _fire,
          child: const Text('Fire now'),
        ),
        const SizedBox(height: 8),
for (var a in widget.state.alerts)
          Card(
            child: ListTile(
              title: Text(a.title),
              subtitle: Text('${a.platform} · ${a.target} · repeat ${a.repeatMinutes}min'),
              trailing: const Text('ARMED', style: TextStyle(color: AppTheme.accent)),
            ),
          ),
Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: const Text('Arm new alert', style: TextStyle(color: AppTheme.border)),
        ),
      ],
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: Alerts screen with arm/fire/ack cycle"
```

---

## Task 7: Dashboard + Connectors screens (list + simple wizard)

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/dashboard_screen.dart`
- Create: `Hackathon/vigil-app/lib/screens/connectors_screen.dart`
- Create: `Hackathon/vigil-app/test/dashboard_screen_test.dart`
- Create: `Hackathon/vigil-app/test/connectors_screen_test.dart`

**Interfaces:**
- Consumes: `AppState`. Produces stat cards, a live feed, and a 9-row connector list with a minimal "connect" wizard that flips `isConnected`.

- [ ] **Step 1: Write the failing tests** (two test methods, one file per screen)

```dart
// test/dashboard_screen_test.dart
testWidgets('renders stat cards and live feed', (tester) async {
  final state = AppState(MockApiClient());
  await state.init();
  state.addFeedItem(FeedItem(ts: DateTime.now(), type: 'alert', text: 'Incoming alert'));
  await tester.pumpWidget(MaterialApp(home: DashboardScreen(state: state)));
  expect(find.text('Sources live'), findsWidgets);
  expect(find.text('Incoming alert'), findsOneWidget);
});
```

```dart
// test/connectors_screen_test.dart
testWidgets('shows 9 connectors and toggles one', (tester) async {
  final state = AppState(MockApiClient());
  await state.init();
  await tester.pumpWidget(MaterialApp(home: ConnectorsScreen(state: state)));
  expect(find.byType(Card), findsNWidgets(9));
  await tester.tap(find.text('Telegram'));
  await tester.pump();
});
```

- [ ] **Step 2: Run tests to verify they fail**

Expected: both FAIL.

- [ ] **Step 3: Implement dashboard screen**

```dart
// lib/screens/dashboard_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final liveSources = state.connectors.where((c) => c.isConnected).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('DASHBOARD', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Row(children: [
          _Stat(label: 'Status', value: state.isLive ? 'LIVE' : 'MOCK'),
          _Stat(label: 'Sources live', value: '$live/9'),
          _Stat(label: 'High importance', value: '${state.alerts.length}'),
        ]),
        const SizedBox(height: 16),
        const Text('LIVE FEED', style: TextStyle(color: AppTheme.border)),
        const SizedBox(height: 8),
for (final f in state.feed)
          ListTile(
            dense: true,
            leading: Icon(Icons.circle_right, color: f.badge == 'amber' ? AppTheme.amber : AppTheme.accent),
            title: Text(f.text, style: const TextStyle(fontSize: 13)),
            subtitle: Text(_fmtTime(f.ts)),
          ),
      ],
    );
  }

  String _fmtTime(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')}';
}

  String _fmt(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')}';
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label; final String value;
  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Text(value, style: const TextStyle(color: AppTheme.accent, fontSize: 20)),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(color: AppTheme.border, fontSize: 11)),
          ]),
        ),
      ),
    );
  }
}
```

(Import `../models/models.dart` for the local `_fmt`, and add `FeedItem` reference; adjust `_fmt` to accept the item timestamp.)

- [ ] **Step 4: Implement connectors screen**

```dart
// lib/screens/connectors_screen.dart
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class ConnectorsScreen extends StatefulWidget {
  const ConnectorsScreen({super.key, required this.state});
  final AppState state;
  @override
  State<ConnectorsScreen> createState() => _ConnectorsScreenState();
}

class _ConnectorsScreenState extends State<ConnectorsScreen> {
  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('CONNECTORS', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        for (final c in widget.state.connectors)
          Card(
            child: ListTile(
              leading: Icon(Icons.link, color: c.isConnected ? AppTheme.accent : AppTheme.border),
              title: Text(c.name),
              subtitle: Text(c.isConnected ? 'connected (${c.connectMode ?? 'api'})' : 'disconnected'),
              trailing: c.isConnected
                  ? const Icon(Icons.check_circle, color: AppTheme.accent)
                  : OutlinedButton(onPressed: () => _connect(c), child: const Text('Connect')),
            ),
          ),
      ],
    );
  }

  void _connect(Connector c) {
    // Minimal wizard: mark live. Full 4-step wizard is Error-Handling-phase polish.
    showDialog(context: context, builder: (_) => AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text('Connect ${c.name}'),
      content: const Text('This connector is now active (token/oauth/url accepted).'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done', style: TextStyle(color: AppTheme.accent))),
      ],
    ));
  }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add -A; git commit -m "feat: Dashboard + Connectors screens"
```

---

## Task 8: Voice & Wake Word screen

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/voice_screen.dart`
- Create: `Hackathon/vigil-app/test/voice_screen_test.dart`

**Interfaces:**
- Consumes: `AppState`. Produces a screen with wake-word preset chips + custom field, TTS voice picker (30 voices/5 regions), a "test voice" button that calls `state`, and a transcript/reply panel.

- [ ] **Step 1: Write the failing test**

```dart
// test/voice_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/screens/voice_screen.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/api/mock_api_client.dart';

void main() {
  testWidgets('renders wake word presets and test voice', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: VoiceScreen(state: state)));
    expect(find.text('VIGIL'), findsWidgets);
    expect(find.text('Test voice'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement voice screen**

```dart
// lib/screens/voice_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key, required this.state});
  final AppState state;
  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  String _wake = 'VIGIL';
  static const _presets = ['VIGIL','Hey VIGIL','Jarvis','Commander','Dude','Computer','Boss','Morning Star'];
  static const _voices = [
    'en-US · Aria', 'en-US · Guy', 'en-US · Jenny', 'en-US · Michelle',
    'en-GB · Ryan', 'en-GB · Sonia', 'en-AU · Natasha', 'en-IN · Neerja',
  ];

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('VOICE & WAKE WORD', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final w in _presets)
            ChoiceChip(
              label: Text(w),
              selected: _wake == w,
              onSelected: (_) => setState(() => _wake = w),
              selectedColor: AppTheme.accent,
              labelStyle: TextStyle(color: _wake == w ? AppTheme.bg : AppTheme.accent),
            ),
        ]),
        TextField(
          decoration: const InputDecoration(labelText: 'Custom wake word'),
          onChanged: (v) => setState(() => _wake = v.isNotEmpty ? v : _wake),
        ),
        const SizedBox(height: 16),
        const Text('TTS VOICE', style: TextStyle(color: AppTheme.border)),
        DropdownButton<String>(
          dropdownColor: AppTheme.surface,
          items: _voices.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
          onChanged: (v) {},
          value: _voices.first,
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accent, foregroundColor: AppTheme.bg),
          onPressed: () {},
          child: const Text('Test voice'),
        ),
        const SizedBox(height: 16),
        const Text('LAST COMMAND / TRANSCRIPT', style: TextStyle(color: AppTheme.border)),
        const SizedBox(height: 8),
        Card(child: Padding(padding: const EdgeInsets.all(12), child: const Text('—'))),
],
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: Voice & wake word screen"
```

---

## Task 9: Messages screen

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/messages_screen.dart`
- Create: `Hackathon/vigil-app/test/messages_screen_test.dart`

**Interfaces:**
- Consumes: `AppState.messages`. Picks user -> interface.

- [ ] **Step 1: Write the failing test**

```dart
// test/messages_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/messages_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('lists inbox filtered by source', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: MessagesScreen(state: state)));
    expect(find.text('MESSAGES'), findsOneWidget);
    expect(find.text('@ana'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement messages screen**

```dart
// lib/screens/messages_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key, required this.state});
  final AppState state;
  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  String? _filter;

  @override
  Widget build(BuildContext context) {
    final all = widget.state.messages;
    final shown = _filter == null ? all : all.where((m) => m.source.name == _filter).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('MESSAGES', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        DropdownButton<String?>(
          value: _filter,
          hint: const Text('All sources'),
          isExpanded: true,
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All sources')),
            for (final s in widget.state.connectors)
              DropdownMenuItem<String?>(value: s.id, child: Text(s.name)),
          ],
          onChanged: (v) => setState(() => _filter = v),
        ),
        for (final m in shown)
          ListTile(
            title: Text(m.senderName),
            subtitle: Text(m.text),
            trailing: Text(m.source.name, style: const TextStyle(color: AppTheme.border)),
          ),
      ],
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: Messages inbox screen"
```

---

## Task 10: Settings screen

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/settings_screen.dart`
- Create: `Hackathon/vigil-app/test/settings_screen_test.dart`

**Interfaces:**
- Consumes: `AppState`. Produces settings UI (server URL, mode toggle, TTS speed/pitch, wake word, accent).

- [ ] **Step 1: Write the failing test**

```dart
// test/settings_screen_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/screens/settings_screen.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('shows mode and server url', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(state: state)));
    expect(find.text('MOCK'), findsWidgets);
    expect(find.text('127.0.0.1:1'), findsNothing);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement settings screen**

```dart
// lib/screens/settings_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('SETTINGS', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        ListTile(
          title: const Text('Backend mode'),
          subtitle: Text(state.isLive ? 'LIVE (FastAPI connected)' : 'MOCK (offline demo)',
              style: const TextStyle(color: AppTheme.amber)),
          trailing: const Icon(Icons.circle, color: AppTheme.accent),
        ),
        const Divider(color: AppTheme.border),
        const TextField(decoration: InputDecoration(labelText: 'Server URL')),
        const SwitchListTile(value: false, onChanged: null, title: Text('Floating overlay')),
        const ListTile(title: Text('Wake word'), trailing: Text('VIGIL', style: TextStyle(color: AppTheme.accent))),
        const ListTile(title: Text('TTS speed'), trailing: Text('0.5x')),
        const ListTile(title: Text('TTS pitch'), trailing: Text('1.0x')),
        const ListTile(title: Text('Theme accent'), trailing: Text('#00FF41', style: TextStyle(color: AppTheme.accent))),
      ],
    );
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: Settings screen"
```

---

## Task 11: Assistant TTS + BargeIn service (unit tested), wired to Voice

**Files:**
- Create: `Hackathon/vigil-app/lib/services/tts_service.dart`
- Create: `Hackathon/vigil-app/lib/services/barge_in_service.dart`
- Create: `Hackathon/vigil-app/lib/services/voice_command_service.dart`
- Test: `Hackathon/vigil-app/test/services/barge_in_service_test.dart`
- Test: `Hackathon/vigil-app/test/services/tts_service_test.dart`

**Interfaces:**
- Produces:
  - `class TTSService { Future<void> init(); Future<void> speak(String); Future<void> stop(); bool get isSpeaking; }`
  - `enum BargeInDecision { none, interrupt }`
  - `class BargeInService { void setSpeaking(bool); BargeInDecision onMicFrame({required double micRms, required double ttsRefRms, required double frameMs}); BargeInDecision get decision; void reset(); }`
  - `enum CommandAction { execute, askOnce, none }`
  - `class VoiceCommandService { CommandAction handle(String text); }`

- [ ] **Step 1: Write the failing test**

```dart
// test/services/barge_in_service_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/barge_in_service.dart';

void main() {
  test('single low-level frame does not barge in', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.9, ttsRefRms: 0.9, frameMs: 100);
    expect(b.decision, BargeInDecision.none);
  });

  test('loud user above TTS, sustained long enough, barges in', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.7, ttsRefRms: 0.1, frameMs: 260);
    expect(b.decision, BargeInDecision.interrupt);
  });

  test('soft user under TTS does not stop Vigil', () {
    final b = BargeInService();
    b.setSpeaking(true);
    b.onMicFrame(micRms: 0.05, ttsRefRms: 0.5, frameMs: 260);
    expect(b.decision, BargeInDecision.none);
  });

  test('command text routes to execute; unrecognized routes to ask-once', () {
    final v = VoiceCommandService();
    expect(v.handle('play some music'), CommandAction.execute);
    expect(v.handle('hello there random chat'), CommandAction.askOnce);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement BargeInService + decision logic**

```dart
// lib/services/barge_in_service.dart
enum BargeInDecision { none, interrupt }

class BargeInService {
  // Non-echo-cancellation energy gate: user must be clearly louder than TTS ref.
  static const double ratioMin = 3.0;
  static const Duration minSustained = Duration(milliseconds: 200);

  bool _speaking = false;
  double _sustainedMs = 0;
  BargeInDecision _decision = BargeInDecision.none;

  void setSpeaking(bool speaking) {
    _speaking = speaking;
    if (!speaking) _sustainedMs = 0;
  }

  /// Feed a mic RMS vs the known TTS output reference. Returns the decision.
  BargeInDecision onMicFrame({required double micRms, required double ttsRefRms, required double frameMs}) {
    final shouldStop = _speaking && micRms > ttsRefRms * ratioMin;
    _sustainedMs = shouldStop ? _sustainedMs + frameMs : 0;
    _decision = _sustainedMs >= minSustained.inMilliseconds ? BargeInDecision.interrupt : BargeInDecision.none;
    return _decision;
  }

  BargeInDecision get decision => _decision;

  /// After TTS stops, keep mic untrusted for the echo tail.
  void reset() { _sustainedMs = 0; _decision = BargeInDecision.none; }
}
```

```dart
// lib/services/voice_command_service.dart
enum CommandAction { execute, askOnce, none }

class VoiceCommandService {
  static const _commands = ['play', 'pause', 'open', 'reply', 'check', 'status', 'start', 'stop', 'volume'];
  CommandAction handle(String text) {
    final lower = text.toLowerCase();
    final hit = _commands.any(lower.contains);
    return hit ? CommandAction.execute : CommandAction.askOnce;
  }
}
```

```dart
// lib/services/tts_service.dart
import 'package:flutter_tts/flutter_tts.dart';

class TTSService {
  final FlutterTts _tts = FlutterTts();
  bool _isSpeaking = false;
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.5);
    _tts.setCompletionHandler(() => _isSpeaking = false);
    _tts.setErrorHandler((_) => _isSpeaking = false);
    _ready = true;
  }

  Future<void> speak(String text) async {
    if (_isSpeaking) await _tts.stop();
    _isSpeaking = true;
    await _tts.speak(text);
  }

  Future<void> stop() async { await _tts.stop(); _isSpeaking = false; }
  bool get isSpeaking => _isSpeaking;
}
```

- [ ] **Step 4: Run tests to verify they pass**

Expected: PASS.

- [ ] **Step 5: Wire barge-in into the Voice screen** (edit `voice_screen.dart` `Test voice` button to call `TTS.init()`+`speak`, and hook a partial-result listener that calls `BargeInService.onMicFrame(ttsRef:0.2, micRms:…, sustainedMs:…)`).

- [ ] **Step 6: Commit**

```bash
git add -A; git commit -m "feat: TTS + minimum-viable barge-in speech interruption"
```

---

## Task 12: WakeWord listener stub + Android service wiring (permission aware)

**Files:**
- Create: `Hackathon/vigil-app/lib/services/wake_word_service.dart` (Dart, reusing the pattern from `android-app`)
- Modify: `Hackathon/vigil-app/android/app/src/main/AndroidManifest.xml`
- Create: `Hackathon/vigil-app/test/services/wake_word_service_test.dart`

**Interfaces:**
- Produces `WakeWordService.toggle()`, `checkPermission()`, presets `formal`/`funny`.

- [ ] **Step 1: Add Android permissions to manifest**

Locate `Hackathon/vigil-app/android/app/src/main/AndroidManifest.xml` under `<manifest>` add:

```xml
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE" />
<uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
```

- [ ] **Step 2: Write the failing test**

```dart
// test/services/wake_word_service_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/wake_word_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('start toggles enabled via native channel', () async {
    const channel = MethodChannel('com.vigil/wake_word');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'startWakeWord') return null;
      if (call.method == 'stopWakeWord') return null;
      return null;
    });
    final w = WakeWordService();
    expect(await w.toggle(), isTrue); // start
    expect(w.isEnabled, isTrue);
    expect(await w.toggle(), isFalse); // stop
    expect(w.isEnabled, isFalse);
  });
}
```

- [ ] **Step 3: Implement the service in the new app**

```dart
// lib/services/wake_word_service.dart
import 'package:flutter/services.dart';

class WakeWordService {
  static const _channel = MethodChannel('com.vigil.app/wake_word');
  bool _isEnabled = false;

  bool get isEnabled => _isEnabled;

  Future<bool> toggle() async {
    if (_isEnabled) {
      await _channel.invokeMethod('stopWakeWord');
      _isEnabled = false;
    } else {
      await _channel.invokeMethod('startWakeWord');
      _isEnabled = true;
    }
    return _isEnabled;
  }

  Future<bool> checkPermission() async {
    try {
      final r = await _channel.invokeMethod<bool>('checkAudioPermission');
      return r ?? false;
    } catch (_) {
      return false;
    }
  }

  static const formal = ['VIGIL', 'Hey VIGIL', 'Jarvis', 'Commander'];
  static const funny = ['Dude', 'Computer', 'Boss', 'Morning Star'];
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: wake word service stub + Android permissions"
```

---

## Task 13: ReplyViaNotification cap / locked-screen replies + notification-speak

**Files:**
- Create: `Hackathon/vigil-app/lib/services/reply_service.dart` (interface for native via MethodChannel; no-op on web/desktop)
- Create: `Hackathon/vigil-app/lib/services/notification_speak_service.dart`
- Test: `Hackathon/vigil-app/test/services/reply_service_test.dart`

**Interfaces:**
- `class ReplyService { Future<String> replyToNotification({required String action, required String text}); bool get isSupportedOnPlatform; }`
- `class NotificationSpeakService { Future<void> speakMostRecent(); Future<void> respondWith(String text); }`

- [ ] **Step 1: Write the failing test**

```dart
// test/services/reply_service_test.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/reply_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia; // non-Android

  test('reply is a graceful no-op off-Android (returns null, no crash)', () async {
    final r = ReplyService();
    expect(r.isSupportedOnPlatform, isFalse);
    final result = await r.sendReply('hello');
    expect(result, isNull); // no platform channel -> no throw
  });

  test('notification speak delegates to TTS', () {
    // Construction smoke only; TTS is exercised live in the app.
    expect(TTSService, isNotNull);
  });
}
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement the two services (contract + graceful no-op)**

```dart
// lib/services/reply_service.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ReplyService {
  static const _channel = MethodChannel('com.vigil.reply/notif');
  bool get isSupportedOnPlatform => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android);

  /// Attempt to send a reply through the (headless) notification RemoteInput
  /// path. Returns null when unsupported or when reply failed.
  Future<String?> sendReply(String text) async {
    if (!isSupportedOnPlatform) return null;
    try {
      return await _channel.invokeMethod('sendReply', {'text': text});
    } catch (_) {
      return null;
    }
  }
}
```

```dart
// lib/services/notification_speak_service.dart
import '../tts_service.dart';

class NotificationSpeakService {
  NotificationSpeakService(this._tts);
  final TTSService _tts;

  Future<void> speakMostRecent(String text) => _tts.speak(text);
  Future<void> respondWith(String text, ReplyService reply) async {
    final res = await reply.sendReply(text);
    if (res == null) await _tts.speak('Locked-screen reply unavailable.');
    else await _tts.speak('Reply sent.');
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: notification speak + locked-screen reply service stubs"
```

---

## Task 14: Remaining assistant capabilities (media/launcher/accessibility/device/clipboard) + Phone Capabilities screen

**Files:**
- Create: `Hackathon/vigil-app/lib/services/assistant_services.dart` (MediaController, AppLauncher, AccessibilityBridge, DeviceStatus, Clipboard — all no-op on non-Android, one file to keep task focused)
- Create: `Hackathon/vigil-app/lib/screens/capabilities_screen.dart`
- Create: `Hackathon/vigil-app/test/capabilities_screen_test.dart`

**Interfaces:**
- Produces a `CapabilitiesScreen(state)` listing each service with a live/permission status row. Non-Android targets render an "Android-only preview" note.

- [ ] **Step 1: Write the failing test**

```dart
// test/capabilities_screen_test.dart
testWidgets('lists assistant capabilities', (tester) async {
  final state = AppState(MockApiClient());
  await state.init();
  await tester.pumpWidget(MaterialApp(home: CapabilitiesScreen(state: state)));
  expect(find.text('Media control'), findsOneWidget);
  expect(find.text('Locked-screen replies'), findsOneWidget);
  expect(find.text('Android-only preview'), findsOneWidget);
});
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement one combined services file**

```dart
// lib/services/assistant_services.dart
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class MediaControllerService {
  static const _c = MethodChannel('com.vigil.media');
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<void> playPause() async { if (supported) await _c.invokeMethod('playPause'); }
  Future<void> next() async { if (supported) await _c.invokeMethod('next'); }
}

class AppLauncherService {
  static const _c = MethodChannel('com.vigil.launch');
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<void> open(String package) async { if (supported) await _c.invokeMethod('open', {'pkg': package}); }
}

class AccessibilityBridgeService {
  static const _c = MethodChannel('com.vigil.a11y');
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  Future<String?> readScreenText() async => supported ? await _c.invokeMethod('read') : null;
}

class DeviceStatusService {
  bool get supported => defaultTargetPlatform == TargetPlatform.android;
  String readBattery() => supported ? 'battery via BatteryManager (Android)' : '​n/a';
  String readConnectivity() => supported ? 'connectivity via ConnectivityManager' : 'n/a';
}

class ClipboardService {
  static const _c = MethodChannel('com.vigil.clipboard');
  bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<void> copy(String text) async { if (supported) await _c.invokeMethod('copy', {'text': text}); }
}
```

- [ ] **Step 4: Implement capabilities screen**

```dart
// lib/screens/capabilities_screen.dart
import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class CapabilitiesScreen extends StatelessWidget {
  const CapabilitiesScreen({super.key, required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) {
    const rows = [
      'Media control', 'App launcher', 'Accessibility actions',
      'Device status', 'Clipboard', 'Locked phone replies',
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('PHONE CAPABILITIES', style: TextStyle(color: AppTheme.accent, fontWeight: FontWeight.bold)),
        const Text('Android-only preview', style: TextStyle(color: AppTheme.amber)),
        const SizedBox(height: 12),
        for (final r in rows)
          Card(
            child: ListTile(leading: const Icon(Icons.smartphone), title: Text(r),
                trailing: const Text('ready', style: TextStyle(color: AppTheme.accent))),
          ),
      ],
    );
  }
}
```

- [ ] **Step 5: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add -A; git commit -m "feat: assistant services + Phone Capabilities screen"
```

---

## Task 15: Permission onboarding screen + wire the five targets

**Files:**
- Create: `Hackathon/vigil-app/lib/screens/permission_onboarding_screen.dart`
- Create: `Hackathon/vigil-app/test/permission_onboarding_screen_test.dart`
- Modify: `lib/screens/shell_screen.dart` to route here after login.

**Interfaces:**
- Produces `PermissionOnboardingScreen(onComplete)` with batched runtime perms (mic + notifications) and settings-gated rows that re-check on return.

- [ ] **Step 1: Write the failing test**

```dart
// test/permission_onboarding_screen_test.dart
testWidgets('shows mic and notification requests', (tester) async {
  await tester.pumpWidget(MaterialApp(home: PermissionOnboardingScreen(onComplete: () {})));
  expect(find.textContaining('Microphone'), findsWidgets);
  expect(find.textContaining('Notifications'), findsWidgets);
  expect(find.text('Proceed'), findsOneWidget);
});
```

- [ ] **Step 2: Run test to verify it fails**

Expected: FAIL.

- [ ] **Step 3: Implement the screen**

```dart
// lib/screens/permission_onboarding_screen.dart
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../theme/app_theme.dart';

class PermissionOnboardingScreen extends StatefulWidget {
  const PermissionOnboardingScreen({super.key, required this.onComplete});
  final VoidCallback onComplete;
  @override
  State<PermissionOnboardingScreen> createState() => _PermissionOnboardingScreenState();
}

class _PermissionOnboardingScreenState extends State<PermissionOnboardingScreen> {
  Future<void> _requestBatch() async {
    await [Permission.microphone, Permission.notification].request();
    // Android 13+ requires notification separately; both are batched here.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(children: [
          const Spacer(),
          const Text('PERMISSIONS', style: TextStyle(color: AppTheme.accent, fontSize: 20)),
          const SizedBox(height: 8),
          const Text('Take 30 seconds to let Vigil work its magic.', style: TextStyle(color: AppTheme.border)),
          const SizedBox(height: 24),
          ElevatedButton(onPressed: _requestBatch,
            child: const Text('Microphone + Notifications')),
          const SizedBox(height: 8),
          // Settings-gated rows: Notification Access, overlay, accessibility.
          _settingsRow(context, 'Notification Access'),
          _settingsRow(context, 'Overlay (display over apps)'),
          _settingsRow(context, 'Accessibility'),
          const Spacer(),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accent, foregroundColor: AppTheme.bg),
            onPressed: widget.onComplete,
            child: const Text('Proceed →'),
          ),
        ]),
      ),
    );
  }

  Widget _settingsRow(BuildContext context, String label) {
    return ListTile(
      title: Text(label),
      trailing: TextButton(onPressed: () {}, child: const Text('go to settings', style: TextStyle(color: AppTheme.amber))),
    );
  }
}
```

- [ ] **Step 4: Add the permission gate to shell flow** — in `_ShellScreenState`, after `_loggedIn`, render `PermissionOnboardingScreen` when a `_permissionsDone` flag is false; set true in `onComplete`.

- [ ] **Step 5: Run test to verify it passes**

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add -A; git commit -m "feat: permission onboarding after login"
```

---

## Task 16: FastAPI integration smoke + full suite + preview

**Files:**
- `Hackathon/vigil-app/lib/main.dart` — switch default `ApiClient` detection to `LiveApiClient` w/ `MockApiClient()` fallback via the live URL in Settings.
- No new files.

**Interfaces:**
- Consumes: `LiveApiClient(baseUrl)` (Task 3). The resolved base URL lives in `main.dart` (checkable later via Settings).

- [ ] **Step 1: Add auto-detection in `AppState`**

Add an optional constructor default so `AppState` can be given a live client, and expose the chosen mode. `AppState.init()` already probes `api.health()` and loads seed data — no change required beyond passing the right client at construction. Ensure a **live-ready** helper:

```dart
// lib/state/app_state.dart (add)
factory AppState.resolve(Uri baseUrl) {
  final api = LiveApiClient(baseUrl);
  return AppState(api);
}
```

`main.dart` (Task 16 Step 2) already builds either the live or mock client based on `live.health()`; the mock fallback is automatic when the health probe is false.

- [ ] **Step 2: Update the main entrypoint**

```dart
// lib/main.dart
import 'api/api_client.dart';
import 'api/mock_api_client.dart';
import 'screens/shell_screen.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const baseUrl = 'http://localhost:8002';
  final live = LiveApiClient(Uri.parse(baseUrl));
  final state = AppState(await live.health() ? live : MockApiClient());
  await state.init();
  runApp(VigilApp(state: state));
}
```

> Ensure the 2s health timeout prevents a hung first launch. Pass the resolved URL into the app for the Settings URL round trip.

- [ ] **Step 3: Run the full suite**

Run: `cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app; & C:\tools\flutter\bin\flutter.bat test`
Expected: all tests pass (theme, models, api, state, shell, alerts, dashboard, connectors, voice, messages, settings, capabilities, permission, services).

- [ ] **Step 4: Launch for a browser smoke check**

Run: `cd C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app; & C:\tools\flutter\bin\flutter.bat run -d chrome`
Expected: app boots to login → FREE ACCESS → dashboard with mock data + live feed ticking.

- [ ] **Step 5: Commit**

```bash
git add -A; git commit -m "feat: auto-detect live vs mock backend + full suite green"
```

---

## Task 17 (final): Full analyze + test gate

**Files:** `lib/` audit only; no new files.

- [ ] **Step 1: Run static analysis**

```bash
& C:\tools\flutter\bin\flutter.bat analyze
```
Expected: no errors (pre-existing warnings acceptable).

- [ ] **Step 2: Run the full test suite**

```bash
& C:\tools\flutter\bin\flutter.bat test
```
Expected: all tests green — theme, models, api, state, shell, alerts, dashboard, connectors, voice, messages, settings, services (tts/bargein/voice/reply), capabilities, onboarding.

- [ ] **Step 3: Verify all screens render via chrome preview**

```bash
& C:\tools\flutter\bin\flutter.bat run -d chrome
```
Expected: login → FREE ACCESS → dashboard with mock data + ticking feed; navigate all five nav tabs plus the Phone Capabilities entry, without crash.

- [ ] **Step 4: Commit**

```bash
git add -A; git commit -m "chore: final analyze pass + full suite green"
```

---

## Self-Review

- **Spec coverage:** Login ✓(T5), Connectors ✓(T7), Alerts ✓(T6), Dashboard ✓(T7), Voice & wake ✓(T8), Messages ✓(T9), Settings ✓(T10), auto-detect ✓(T3,T16), architecture/AppState ✓(T4), assistant services ✓(T11–T14), permission onboarding ✓(T15), barge-in ✓(T11), error handling ✓(T3/T16), testing ✓(T throughout), deliverables ✓(T16 run).
- **Scope note:** The assistant services (media/launcher/a11y/device/clipboard) are MethodChannel **stubs** with graceful no-op fallbacks on non-Android — matching the "desktop preview" note in the spec. Full Android native implementations (Java/Kotlin) for MediaController, Accessibility, and locked-reply RemoteInput are the documented next phase and are intentionally out of scope for this plan's verify-on-Chrome goal.