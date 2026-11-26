# Now Playing + Lyrics Card Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a self-contained Now Playing + Lyrics card at the top of the Voice screen (transport controls + collapsible offline lyrics), fully separate from the transcript panel.

**Architecture:** New stateful widget `NowPlayingCard` polls `AppState.currentTrack()` every 2 s via `Timer.periodic` (cancelled in `dispose`). Transport buttons call the existing `AppState.music` (`pause/resume/prev/next`). Lyrics read/write go through the existing `AppState.readLyrics/writeLyrics` offline cache — no network, no backend changes, no new native channels. Mounted once in `VoiceScreen.build` above the always-listen (transcript) panel.

**Tech Stack:** Flutter 3.24.3 / Dart 3.5, `flutter_test`, existing `TermPanel`/`TermButton` terminal widgets, `path_provider_platform_interface` (dev-only, test fake for the offline lyrics cache).

**Spec:** `docs/superpowers/specs/2026-09-25-voice-music-panel-design.md` (approved by HP).

## Global Constraints

- No new runtime dependencies (exactly one dev dependency added: `path_provider_platform_interface: ^2.1.0` for the test fake — AGENTS.md requires pubspec.yaml updates for any dependency, done in Task 1).
- No backend endpoints, no network lyric fetching (auto-fetch explicitly deferred by spec), no dashboard/overlay changes.
- Poll interval exactly `Duration(seconds: 2)`; timer cancelled in `State.dispose`; every async continuation guarded by `if (!mounted) return;`.
- Track label format exactly `'${title} — ${artist}'` (em dash U+2014, space on both sides).
- Empty-lyrics state text exactly `no lyrics cached — paste` (em dash).
- Null/error track renders exactly `no track playing` with all transport + lyrics controls disabled (`onPressed: null`).
- Use existing theme tokens only (`AppTheme.bg/surface/border/text/dim/accent`, `AppTheme.mono` — note: `mono` is `static final`, so `TextStyle`s using it are never `const`).
- Gates (all must pass before the final commit): `dart analyze lib` → 0 issues, `dart analyze test` → 0 issues, `flutter test` → all green (currently 115, expected 119 after this plan).
- Shell quirk on this machine: long/pipe-buffered commands time out with no output. Run test commands via file redirect: `cmd /c "`"C:\tools\flutter\bin\flutter.bat`" test <args> > <logfile> 2>&1"` then read the logfile. Working directory for all commands: `C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon\vigil-app`. Git commands run from `C:\Users\HP\Documents\OPENCODE\VIGIL\Hackathon` with `C:\Program Files\Git\cmd\git.exe` (or `git` if on PATH).

---

### Task 1: Failing widget tests + dev dependency (red)

**Files:**
- Modify: `vigil-app/pubspec.yaml` (dev_dependencies)
- Create (test): `vigil-app/test/now_playing_card_test.dart`

**Interfaces:**
- Consumes: `AppState(MockApiClient())`, `state.init()`, `state.dispose()` (existing, see `test/voice_screen_test.dart`); `AppState.writeLyrics(title, artist, lyrics)`; native channel `com.vigil/native` method `music_current` → `Map{id,title,artist,playing} | null`.
- Produces: test file with 4 widget tests; dev dep `path_provider_platform_interface` (Task 2's widget must satisfy these tests).

- [ ] **Step 1: Add the dev dependency to `vigil-app/pubspec.yaml`**

In `dev_dependencies`, directly below the `flutter_lints: ^4.0.0` line, add:

```yaml
  path_provider_platform_interface: ^2.1.0
```

- [ ] **Step 2: Resolve packages**

Run (workdir `vigil-app`):

```
C:\tools\flutter\bin\flutter.bat pub get
```

Expected: `Resolving dependencies...` → `Got dependencies!` (pubspec.lock flips `path_provider_platform_interface` from `dependency: transitive` to `dependency: "direct dev"`).

- [ ] **Step 3: Write the failing test**

Create `vigil-app/test/now_playing_card_test.dart` with exactly:

```dart
// test/now_playing_card_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/state/app_state.dart';
import 'package:vigil_app/widgets/now_playing_card.dart';

const _native = MethodChannel('com.vigil/native');

class _FakePathProvider extends PathProviderPlatform {
  String base = '';
  @override
  Future<String?> getApplicationDocumentsDirectory() async => base;
}

void main() {
  late List<MethodCall> calls;
  Map<String, dynamic>? current;
  late Directory tmp;

  setUp(() {
    calls = <MethodCall>[];
    current = null;
    tmp = Directory.systemTemp.createTempSync('vigil_lyrics');
    PathProviderPlatform.instance = _FakePathProvider()..base = tmp.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, (call) async {
      calls.add(call);
      if (call.method == 'music_current') return current;
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, null);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<AppState> makeState() async {
    final state = AppState(MockApiClient());
    await state.init();
    return state;
  }

  Future<void> pumpCard(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: NowPlayingCard(state: state))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('renders no track playing when the channel returns null',
      (tester) async {
    final state = await makeState();
    await pumpCard(tester, state);
    expect(find.text('no track playing'), findsOneWidget);
    expect(find.text('idle'), findsOneWidget);
    state.dispose();
  });

  testWidgets('renders title, artist and playing status', (tester) async {
    current = {
      'id': 7,
      'title': 'Mr. Brightside',
      'artist': 'The Killers',
      'playing': true,
    };
    final state = await makeState();
    await pumpCard(tester, state);
    expect(find.text('Mr. Brightside — The Killers'), findsOneWidget);
    expect(find.text('playing'), findsOneWidget);
    state.dispose();
  });

  testWidgets('play/pause invokes music_pause then music_resume',
      (tester) async {
    current = {
      'id': 7,
      'title': 'Mr. Brightside',
      'artist': 'The Killers',
      'playing': true,
    };
    final state = await makeState();
    await pumpCard(tester, state);

    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    expect(calls.map((c) => c.method), contains('music_pause'));

    current = {...current!, 'playing': false};
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(calls.map((c) => c.method), contains('music_resume'));
    state.dispose();
  });

  testWidgets('lyrics section shows cached text after writeLyrics',
      (tester) async {
    final state = await makeState();
    await state.writeLyrics('Mr. Brightside', 'The Killers',
        'Coming out of my cage\nDoing just fine');
    current = {
      'id': 7,
      'title': 'Mr. Brightside',
      'artist': 'The Killers',
      'playing': true,
    };
    await pumpCard(tester, state);

    await tester.tap(find.text('[ lyrics ]'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Coming out of my cage'), findsOneWidget);
    state.dispose();
  });
}
```

Notes for the implementer:
- `MusicService.supported` requires `defaultTargetPlatform == TargetPlatform.android`; widget tests default to Android, so the native channel is exercised.
- `MockApiClient()` starts a periodic timer; `state.dispose()` must run at the end of each test body (see comment in `test/voice_screen_test.dart`).
- The `_FakePathProvider` intercepts `LyricsService`'s `getApplicationDocumentsDirectory()` regardless of which platform implementation would win in the test host.

- [ ] **Step 4: Run the test to verify it fails**

Run (workdir `vigil-app`):

```
cmd /c "`"C:\tools\flutter\bin\flutter.bat`" test test\now_playing_card_test.dart > t_card_out.txt 2>&1"
Get-Content t_card_out.txt -Tail 30
```

Expected: FAIL — compile error `Error: Error when reading 'package:vigil_app/widgets/now_playing_card.dart'` (URI doesn't exist). The file is not created yet.

---

### Task 2: Implement NowPlayingCard (green) + commit

**Files:**
- Create: `vigil-app/lib/widgets/now_playing_card.dart`
- Test: `vigil-app/test/now_playing_card_test.dart` (already written in Task 1)

**Interfaces:**
- Consumes: `AppState.currentTrack() → Future<TrackInfo?>`, `AppState.music` (`pause/resume/next/prev`, all `Future<void>`), `AppState.readLyrics(title, artist) → Future<String>` (never throws), `AppState.writeLyrics(title, artist, lyrics) → Future<String>`, `TrackInfo{id:int,title:String,artist:String,playing:bool}`, `TermPanel`/`TermButton` from `../theme/terminal_widgets.dart`.
- Produces: `class NowPlayingCard extends StatefulWidget` with `const NowPlayingCard({super.key, required this.state})` and `final AppState state` — consumed by Task 3's mount.

- [ ] **Step 1: Write the implementation**

Create `vigil-app/lib/widgets/now_playing_card.dart` with exactly:

```dart
// lib/widgets/now_playing_card.dart
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/assistant_services.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/terminal_widgets.dart';

/// Now Playing + Lyrics card for the Voice screen.
///
/// Shows the current local track with transport controls and a collapsible
/// offline-lyrics section, fully separate from the transcript panel: the two
/// panels share only [AppState]. Polls `music_current` every 2 s while
/// mounted; the timer is cancelled on dispose. Never fetches lyrics from the
/// network — reads/writes the offline cache only.
class NowPlayingCard extends StatefulWidget {
  const NowPlayingCard({super.key, required this.state});
  final AppState state;

  @override
  State<NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends State<NowPlayingCard> {
  static const _pollEvery = Duration(seconds: 2);

  Timer? _timer;
  TrackInfo? _track;
  String _lyrics = '';
  bool _lyricsOpen = false;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(_pollEvery, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    final t = await widget.state.currentTrack();
    if (!mounted) return;
    final changed =
        t?.title != _track?.title || t?.artist != _track?.artist;
    setState(() => _track = t);
    if (changed) {
      _lyrics = '';
      if (_lyricsOpen) unawaited(_loadLyrics());
    }
  }

  Future<void> _loadLyrics() async {
    final t = _track;
    if (t == null || t.title.trim().isEmpty) return;
    final l = await widget.state.readLyrics(t.title, t.artist);
    if (!mounted) return;
    setState(() => _lyrics = l);
  }

  void _toggleLyrics() {
    if (_track == null) return;
    final open = !_lyricsOpen;
    setState(() => _lyricsOpen = open);
    if (open) unawaited(_loadLyrics());
  }

  void _togglePlay() {
    final t = _track;
    if (t == null) return;
    if (t.playing) {
      unawaited(widget.state.music.pause());
    } else {
      unawaited(widget.state.music.resume());
    }
    // Optimistic flip so the button reacts instantly; the next 2 s poll
    // replaces it with the real state from music_current.
    setState(() {
      _track = TrackInfo(
          id: t.id, title: t.title, artist: t.artist, playing: !t.playing);
    });
  }

  Future<void> _paste() async {
    final t = _track;
    if (t == null) return;
    final controller = TextEditingController(text: _lyrics);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Paste lyrics'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: controller,
            maxLines: 14,
            minLines: 6,
            style: TextStyle(
                fontFamily: AppTheme.mono, fontSize: 12, color: AppTheme.text),
            decoration: const InputDecoration(
              hintText: 'Paste the lyrics for this song here…',
              isDense: true,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('save'),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    try {
      await widget.state.writeLyrics(t.title, t.artist, result);
    } catch (_) {
      return; // storage failure keeps the existing cached lyrics
    }
    if (!mounted) return;
    setState(() => _lyrics = result);
  }

  @override
  Widget build(BuildContext context) {
    final t = _track;
    final enabled = t != null;
    final status = t == null ? 'idle' : (t.playing ? 'playing' : 'paused');
    return TermPanel(
      title: 'now playing',
      status: status,
      statusLive: t?.playing ?? false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.music_note, color: AppTheme.accent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t == null ? 'no track playing' : '${t.title} — ${t.artist}',
                  style: TextStyle(
                    fontFamily: AppTheme.mono,
                    color: t == null ? AppTheme.dim : AppTheme.text,
                    fontSize: 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: Icon(Icons.skip_previous,
                    color: enabled ? AppTheme.accent : AppTheme.dim),
                onPressed: enabled
                    ? () => unawaited(widget.state.music.prev())
                    : null,
              ),
              IconButton(
                icon: Icon(
                  (t?.playing ?? false) ? Icons.pause : Icons.play_arrow,
                  color: enabled ? AppTheme.accent : AppTheme.dim,
                ),
                onPressed: enabled ? _togglePlay : null,
              ),
              IconButton(
                icon: Icon(Icons.skip_next,
                    color: enabled ? AppTheme.accent : AppTheme.dim),
                onPressed: enabled
                    ? () => unawaited(widget.state.music.next())
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TermButton(
                label: _lyricsOpen ? '[ hide lyrics ]' : '[ lyrics ]',
                small: true,
                onPressed: enabled ? _toggleLyrics : null,
              ),
              const SizedBox(width: 8),
              if (_lyricsOpen)
                TermButton(
                  label: '[ paste ]',
                  small: true,
                  onPressed: enabled ? _paste : null,
                ),
            ],
          ),
          if (_lyricsOpen) ...[
            const SizedBox(height: 8),
            _lyrics.trim().isEmpty
                ? Text(
                    'no lyrics cached — paste',
                    style: TextStyle(
                        fontFamily: AppTheme.mono,
                        color: AppTheme.dim,
                        fontSize: 11),
                  )
                : Container(
                    constraints: const BoxConstraints(maxHeight: 180),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.bg,
                      border: Border.all(color: AppTheme.border),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        _lyrics,
                        style: TextStyle(
                          fontFamily: AppTheme.mono,
                          color: AppTheme.text,
                          fontSize: 11,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
          ],
        ],
      ),
    );
  }
}
```

- [ ] **Step 2: Run the card test to verify it passes**

Run (workdir `vigil-app`):

```
cmd /c "`"C:\tools\flutter\bin\flutter.bat`" test test\now_playing_card_test.dart > t_card_out.txt 2>&1"
Get-Content t_card_out.txt -Tail 30
```

Expected: `All tests passed!` — 4/4 green.

- [ ] **Step 3: Analyze lib + test**

Run (workdir `vigil-app`):

```
C:\tools\flutter\bin\cache\dart-sdk\bin\dart.exe analyze lib
C:\tools\flutter\bin\cache\dart-sdk\bin\dart.exe analyze test
```

Expected: `No issues found!` for both (full-root analyze hangs on this machine — only ever analyze `lib`/`test`).

- [ ] **Step 4: Commit**

Run (workdir `Hackathon`):

```
git add vigil-app/lib/widgets/now_playing_card.dart vigil-app/test/now_playing_card_test.dart vigil-app/pubspec.yaml vigil-app/pubspec.lock
git commit -m "feat: now-playing + lyrics card widget (poll, transport, offline lyrics)"
```

Expected: 1 file group committed, working tree clean for these paths.

---

### Task 3: Mount card on Voice screen + full gates + commit

**Files:**
- Modify: `vigil-app/lib/screens/voice_screen.dart` (imports at top; `build` ListView children ~line 258)

**Interfaces:**
- Consumes: `NowPlayingCard` from Task 2.
- Produces: Voice screen renders the card between the screen header and the always-listen transcript panel.

- [ ] **Step 1: Add the import**

In `vigil-app/lib/screens/voice_screen.dart`, after the existing import block (after `import '../theme/terminal_widgets.dart';`), add:

```dart
import '../widgets/now_playing_card.dart';
```

- [ ] **Step 2: Mount the card above the transcript panel**

In `voice_screen.dart` `build`, replace:

```dart
          const TermHeader('voice', kicker: 'hands-free vigil'),
          const SizedBox(height: 14),
          _wakeListenerPanel(),
```

with:

```dart
          const TermHeader('voice', kicker: 'hands-free vigil'),
          const SizedBox(height: 14),
          NowPlayingCard(state: widget.state),
          const SizedBox(height: 18),
          _wakeListenerPanel(),
```

- [ ] **Step 3: Analyze**

Run (workdir `vigil-app`):

```
C:\tools\flutter\bin\cache\dart-sdk\bin\dart.exe analyze lib
```

Expected: `No issues found!`

- [ ] **Step 4: Run the full Flutter suite**

Run (workdir `vigil-app`):

```
cmd /c "`"C:\tools\flutter\bin\flutter.bat`" test > t_full_out.txt 2>&1"
Get-Content t_full_out.txt -Tail 15
```

Expected: `All tests passed!` — 119 tests (115 existing + 4 new). Known pre-existing tests that must stay green: `voice_screen_test` (card now also renders in it), `shell_test` (short nav labels).

- [ ] **Step 5: Commit**

Run (workdir `Hackathon`):

```
git add vigil-app/lib/screens/voice_screen.dart
git commit -m "feat: mount now-playing card on voice screen above transcript"
```

Expected: commit created; `git status --short` shows no pending changes for these files.

---

## Post-plan verification (outside tasks)

1. `git log --oneline -3` shows the two new commits.
2. Full suite + both analyzes already ran green in Task 3 Step 3/4.
3. Release APK rebuild is a SEPARATE follow-up job (owner-approved queue item): `JAVA_HOME=C:\tools\jdk17\jdk-17` + `flutter build apk --release --no-pub` (~25 min) — not part of this plan.
