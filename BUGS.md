# VIGIL — Bug Log

Format: newest first. Statuses: `open` / `reproduced` / `fixing` / `fixed` / `verified` / `wontfix`.

---

## BUG-010 — "Stop music" pauses instead of stopping (manual mic ignores it entirely)

- **Reported:** 2026-10-12 by HP — "stop music doesn't stop music but increases volume"
- **Status:** `fixed` (2026-10-12) — routing half proven by failing-then-passing tests; volume-increase half has no proven mechanism in current source (see below); on-device confirmation pending reinstall of the 2026-10-12 APK
- **Severity:** High (basic transport command does the wrong thing / nothing)

### Symptom

Saying "stop music" / "stop the music" paused the track ("Music paused.") instead of stopping it, and on the
manual-mic path every stop phrasing was ignored completely ("not a command — ignored").

### Confirmed root causes (repro test, 28 utterances × method-call recording)

1. **Classifier shadowed `musicStop`:** `_classifyIntent` is first-match-wins, and the `musicPause` rule
   (`app_state.dart`, `\b(pause|stop)\b` + `\b(music|song|track)\b`) sits above the `musicStop` rule, so every
   "stop … music/song/track" phrasing resolved to `musicPause` and the `musicStop` branch was unreachable.
2. **Mic gate had no `stop`:** `VoiceCommandService._commands` (`voice_command_service.dart`) lacked `'stop'`,
   so Path A (manual mic) returned `CommandAction.none` for ALL stop phrasings.

### Fix (2026-10-12)

- `app_state.dart`: removed `stop` from both `musicPause` regexes — "stop … music" now reaches `musicStop`
  (`music_stop` → "Music stopped."), "stop that song" falls through to `pauseSmart` which stops the live
  player; `pause` phrasings still pause.
- `voice_command_service.dart`: added `'stop'` to the command lexicon.

### Verification

- New regression tests, written to FAIL first (confirmed red: `music_pause` where `music_stop` expected,
  gate `none` where `execute` expected), green after the fix: `stop music routing (regression)` group in
  `app_state_test.dart` (stop-the-music / stop-music / stop-that-song → `music_stop`, pause guard,
  back-to-back commands each complete) + `stop phrasings route to execute` in `barge_in_service_test.dart`.
- Volume half: traced every stop phrasing through the pipeline — **none invokes any `volume_*` method**,
  native `music_pause`/`music_stop` contain no volume writes (all volume writes live in `VigilVolume.kt`,
  whose restore logic was audited correct). No proven volume-increase mechanism in current source; added
  `VIGIL_VOLUME` `Log.d` lines to `duck()`/`restoreIfUntouched()` (saved/current/restored levels) so the
  next on-device repro captures the evidence. Possibilities left: stale-duck restore on the installed
  (older) APK, or the installed APK predating the 2026-10-01 `VigilVolume` rewrite.
- Full suite 160/160 green, `dart analyze lib` + `dart analyze test` clean, release APK rebuilt
  2026-10-12 (`app-release.apk`, 65.4 MB, includes BUG-001 fix + this fix + volume logging).

### Latent defect noted (NOT fixed — out of scope, no reported symptom)

- Volume regex `app_state.dart` (`\bvolume|sound|loud|quiet|quieter|louder\b`) is missing its group: the
  inner alternatives match as substrings anywhere. Currently harmless because `_volumeSlotFrom` returns an
  empty slot for those inputs (verified by repro rows), but any slot-parser change reactivates it. Fix:
  `\b(volume|sound|loud|quiet|quieter|louder)\b`.

---

## BUG-009 — `flutter test` hangs forever at "loading" (stale incremental compiler cache)

- **Found:** 2026-10-12 — every test file incl. known-good baselines hung at `00:00 +0: loading`, blocking all verification
- **Status:** `fixed` (2026-10-12)
- **Severity:** High (toolchain — no tests could run at all)

### Confirmed root cause

Verbose run showed the hang is inside the frontend server: it never answers the first `<- compile`
after `--initialize-from-dill …/build/test_cache/build/cache.dill.track.dill`. That 58 MB cache dated
from 2026-10-01, predating ~1800 lines of uncommitted tree changes — the incremental compiler wedged on
the stale dill. (`flutter --version` worked, SDK healthy, no orphaned processes, no `.dart_tool` locks,
95 GB disk free — all ruled out first. A trivial no-import test hung identically, ruling out app code.)

### Fix

Deleted the regenerable `vigil-app/build/test_cache/` directory. Trivial test passed immediately after;
root cause confirmed, not worked around. If it recurs: clear `build/test_cache` again (never the whole
`build/` — the APK outputs live there).

---

## BUG-006 — Sing lyrics get executed as commands (music leaks into the command queue)

- **Reported:** 2026-10-01 by HP, during MVP demo prep (code trace + suite; on-device confirmation pending)
- **Status:** `fixed` — root cause confirmed by code trace (2026-10-01); on-device verification pending phone
- **Severity:** High (music plays during the demo; a sung word hijacks the assistant and can stop the song or trigger arbitrary actions)

### Symptom

With music audible (Vigil's own library or any other app), the STT stream hears the *lyrics* and the
title spoken by the track and feeds them into the same queue as real voice commands, so a song line
like "…stop…", "…call me…", "…next time…" is executed as a command (music cuts out, torch toggles,
replies fire). Every transcript — sung or spoken — went to `handleVoiceCommand` unconditionally.

### Confirmed root cause

Single command queue: `VoiceEventKind.command` → `state.handleVoiceCommand(t)` had no notion of *what
audio is currently audible*. The pipeline did not know a track was playing, so it could not tell a
lyric from an order.

### Fix — two-channel design (command channel vs. music channel)

* `CommandTranscriptGate.setMusicContext(title, artist)` / `isMusicTranscript()` (`lib/services/command_transcript_gate.dart`):
  a transcript that shares **≥2 distinctive words** with the audible track's title/artist is classified
  as music and routed to the **music channel**, never executed. Short control words (`stop`, `pause`,
  `next`) are exempt from the "distinctive" weighting, so a genuine `stop` still survives and stops
  the music.
* `AppState.musicLog` / `addMusicLine()` / `onMusicEvent()` hold the music-channel feed; the Voice
  screen shows it in its own music-channel panel (`ListenableBuilder`), keeping the command feed clean.
* The gate is kept told about the track by the same merged `music_state()` poll the now-playing card
  uses (`NowPlayingCard._poll` → `state.musicState()`), so isolation survives engine restarts.
* Music-channel `wake_result` events are routed separately (never into the command reply path).

### Verification

* New `test/services/music_channel_isolation_test.dart` (lyric → music channel, real command survives,
  `MediaService` token contract) plus updated `command_transcript_gate_test.dart`.
* On-device pending: play a song with recognizable lyrics, confirm the Voice feed shows them under the
  music panel and the command feed stays silent.

---

## BUG-007 — Mic treats non-voice as speech (background noise/chatter becomes commands)

- **Reported:** 2026-10-01 by HP, during MVP demo prep (code trace + suite; on-device confirmation pending)
- **Status:** `fixed` — root cause confirmed by code trace (2026-10-01); on-device verification pending phone
- **Severity:** Medium-High (TV/room chatter or fan noise triggers phantom commands and spams the feed)

### Symptom

Any sound loud enough to trip the recognizer — TV dialogue, another conversation, a door slam — is
delivered as a final transcript and executed like a spoken command. There was no distinction between
"the user said something" and "the mic heard something".

### Confirmed root cause

`SpeechToText` callbacks accepted every final result: RMS was used only for display, never as a gate;
`onResults` fired for noise-only segments too, and nothing on the Dart side could ask the native
recognizer to require an actual voice.

### Fix — native voice-only gate

* `VigilVoicePlugin.kt`: new `set_noise_gate(enabled)` + `speech_rejected` event. While enabled,
  `passesSpeechGate()` requires a minimum amount of **voiced** audio (voiced-ms accumulated in
  `onRmsChanged` while RMS sits above a noise-floor threshold) before a result is released; failing
  results are dropped and reported as `speech_rejected`. Tracking resets in `onReadyForSpeech` /
  `onResults` so one loud noise cannot prime the next segment. Also fixed `onBeginningOfSpeech`
  ordering so the gate sees the segment start before results arrive.
* Dart: `AppState.setVoiceOnly()` / `applyVoiceGate()` push the setting to native; the Settings
  screen exposes the voice-only toggle and the capabilities row reflects it (`settings_store` persists
  it, default-on, with tests updated).

### Verification

* `settings_store_test` (persisted default), `app_state_test` (gate wiring), suite green.
* On-device pending: fan/TV on → no phantom commands; speak normally → command accepted.

---

## BUG-008 — Volume and music controls are dead (placeholders / racing duck)

- **Reported:** 2026-10-01 by HP, during MVP demo prep (code trace + suite; on-device confirmation pending)
- **Status:** `fixed` — root causes confirmed by code trace (2026-10-01); on-device verification pending phone
- **Severity:** High (the demo's headline interactions — "volume up", "pause", "next track" — silently do nothing)

### Symptom

1. `volume up` / `volume down` while music plays: music volume does not change (or jumps back).
2. Play/pause/next from the app: no effect on Vigil's player *or* on Spotify/YouTube; the play button
   sometimes resumes nothing because the card only knew its own track id.
3. `pause` hits an app that is already paused while the *audible* player keeps playing.

### Confirmed root causes

1. **Three racing Dart restore sites** around duck/restore (`duck()` before confirmations, `restore()`
   after, plus a second path) could restore volume *after* an absolute-volume command, cancelling it —
   the "does nothing while music plays" root cause.
2. `music_*` / `media_*` / absolute `volume_*` had **no real native implementation** (stubs/placeholders);
   Dart called methods that resolved to nothing useful.
3. No "who is audible" concept: pause did not prefer Vigil's own player, then the active media session.

### Fix

* **Kotlin owns volume now:** new `VigilVolume.kt` — reference-counted duck/restore (one shared
  restore point, no races), absolute volume control, a watchdog that re-applies a lost restore. Dart no
  longer ducks around confirmations (that code was removed — it was the racing restore).
* New `VigilMusic.kt` — process-wide `MediaPlayer` owner that survives engine restarts
  (`play/resume/pause/stop/next/prev/current/scan`), and `VigilMedia.kt` — `MediaController` transport
  for *other apps'* sessions. `pauseAnything()` prefers Vigil's own player, else the active media
  session — fixes "pause hits a paused app".
* `VigilVoicePlugin.kt` delegates `volume_*` / `music_*` / `media_*` to the three new modules;
  `tts_speak` / `tts_play_wav` duck natively and release on done/cancel/error/stop.
* `now_playing_card.dart` consumes the merged `music_state` (source / volume / ducked): smarter
  play-pause-stop that routes to `music.resume/pause/stop` or `media` based on who is audible.

### Verification

* Dart: `now_playing_card_test` (new status line), `app_state_test` (no-Dart-duck contract),
  `music_channel_isolation_test` (`MediaService` token contract) — suite green; `dart analyze lib test`
  clean. Kotlin compile verification in this environment is blocked (Gradle cannot resolve the
  Kotlin/AGP plugin jars offline; see HANDOVER) — release APK build on a networked machine + on-device
  check of volume/next/pause pending phone.

---

## BUG-001 — Voice command pipeline gets stuck on "executing…" and stops accepting further commands

- **Reported:** 2026-09-25 by HP, on-device (Redmi 2409BRN2CA / pond_global, Android 14, app-release.apk built 2026-09-25 19:17)
- **Status:** `fixed` — root cause confirmed by code trace (2026-09-26); see "Confirmed root cause" below
- **Severity:** High (voice is the product's primary interface; blocks all follow-up commands)

### Symptom (verbatim)

> "i just put my torch on with voice but its still executing and not giving way for other commands"

### Repro steps (as reported)

1. App open, voice/wake listener active.
2. Speak a torch command → torch physically turns on.
3. Voice transcript panel shows `executing…` and never advances to the confirmation.
4. Subsequent voice commands are not picked up / do not execute.

### Expected

`executing…` is transient (see `voice_screen.dart:_executeCommand`); it must be replaced by the
confirmation (`"Torch on."`) once `handleVoiceCommand` returns, and the mic/wake listener must keep
accepting the next command.

### Evidence collected so far

- **No crash:** logcat `-b crash` buffer empty (0 bytes).
- **No ANR:** no `ANR in` / `not responding` / `Watchdog` entries in the log window covering the report.
- **No Dart/Kotlin exception:** no `FATAL EXCEPTION`, `AndroidRuntime`, or Dart error lines.
- **App process was killed** at `09-25 23:16:40` — `ActivityManager: Killing com.vigil.vigil_app (adj 200): SwipeUpClean`
  (MIUI swipe-to-clean / user closed it), not a crash. Process was not running when re-checked.
- Flutter tag produced **no logcat output at all** — the release build has **zero instrumentation**,
  so the exact hanging await cannot be identified from logs as-is.

### Code path involved

```
VoiceEventKind.command                (voice_screen.dart:121)
  → setState(_reply = 'executing…')    (voice_screen.dart:125)
  → unawaited(_executeCommand(t))      (voice_screen.dart:130)
      → state.handleVoiceCommand(t)    (app_state.dart:676)
          → case 'torch': await torch.set(on)          (app_state.dart:730)
          → await volume.duck()                        (app_state.dart:891)
          → await _speakConfirmation(...)              (app_state.dart:894)
          → await volume.restore()                     (app_state.dart:897)
      → setState(_reply = result)      (voice_screen.dart:151)   ← never reached
```

### Candidate causes (UNCONFIRMED — do not "fix" until reproduced with instrumentation)

1. `handleVoiceCommand` never returns → `executing…` never replaced.
   Most likely suspects for a non-returning await: `torch.set` (Kotlin `CameraManager.setTorchMode`
   blocking on the platform main thread), `volume.duck/restore`, or `_speakConfirmation`.
2. Platform main thread blocked → no further MethodChannel traffic → wake/STT events also stop
   (explains "not giving way for other commands"). *Disproved-adjacent:* no ANR was logged, so a
   block >5s did not occur while the window was captured — needs live confirmation.
3. STT keep-alive loop died (`SpeechToTextRecognizer._scheduleRestart`) so no new transcripts arrive
   while the panel stays frozen at the previous `executing…`.

### Note for reproduction

The app has **no non-voice command entry point** (no broadcast receiver, no quick-settings tile, no
deeplink, no command text field), and `adb shell input` is blocked on this device
(`SecurityException: Injecting input events ... INJECT_EVENTS` — MIUI "USB debugging (Security
settings)" not enabled). So reproducing requires either enabling that MIUI toggle, or speaking the
commands manually while logcat is captured.

### Next step

Add instrumentation at each await boundary (Dart `debugPrint` + Kotlin `Log.d`), rebuild, have HP
speak the torch command, and read logcat to see which await does not return.

---

### Confirmed root cause (2026-09-26) — self-echo execution loop

The release build was not frozen on a hanging `await`. It was **re-executing its own spoken
confirmation, forever**, which is why the panel never left `executing…` and the mic never came free.

```
1. mic on  → SpeechToTextRecognizer._scheduleRestart() re-opens the session after every result
2. "on my torch" → VoiceService._onTranscript → CommandAction.execute
3. _reply = 'executing…'  → handleVoiceCommand → torch.set(true)  ✓ torch physically on
4. _speakConfirmation('Torch on.') → Android TTS speaks the reply
5. microphone is ALREADY re-listening (nothing checks that Vigil is speaking)
6. mic hears "Torch on." → voice_command_service matches the `torch` keyword → execute
7. → back to step 3, forever
```

Step 6 is the trigger: the confirmation text itself contains an intent keyword (`torch`, `pause`,
`play music`, `volume`), so the loop is self-sustaining. The native always-listen path already
defended against this (it refuses to `startRecognition()` while `tts.isSpeaking`, has a
`bargeInCooldownUntil` echo gate, and de-dupes transcripts in `CommandTranscriptGate`); the Dart
manual-mic path (`speech_to_text`) had none of those guards, and the UI had no re-entry protection
either. Candidate cause 3 in the original report ("STT keep-alive loop died") is the visible
symptom of the same loop: the recognizer was permanently busy hearing Vigil talk.

### Fix (2026-09-26)

| Layer | Change |
|-------|--------|
| `command_transcript_gate.dart` | `suppressPhrase()` / `isEcho()`: a line Vigil just spoke is dropped by `accept()` for `echoWindow` (3 s). Kills the loop on **both** recognition paths. |
| `app_state.dart` | `_speakConfirmation()` registers every confirmation, alert and read-aloud line with the gate **before** speaking. New public getters `tts` and `transcriptGate`. |
| `voice_service.dart` | New `VoiceRecognizerSpeechHold` seam; `SpeechToTextRecognizer` closes the mic for the duration of a reply (`holdForSpeech` / `releaseForSpeech`, `_scheduleRestart` respects the hold). `VoiceService` now routes transcripts through the shared gate (wake prefix + dedupe + echo) and accepts an injected gate. |
| `tts_service.dart` | `waitUntilSilent()` — completes on native `tts_done`/`tts_error` (bounded by a timeout), so the mic re-arms at real end-of-speech instead of when the utterance was merely queued. |
| `voice_screen.dart` | Single-flight `_executing` guard (a duplicate transcript while executing is ignored), 20 s timeout on `handleVoiceCommand` (a stuck await can never pin `executing…` again), mic held for the whole command and released after TTS silence → **auto-resume with no manual mic tap**. |
| `voice_trace.dart` | Opt-in release tracing: `flutter build apk --dart-define=VIGIL_TRACE=true` logs every boundary under the `VIGIL_VOICE` tag (addresses the "zero instrumentation" problem below). |
| `VigilVoicePlugin.kt` | `volume_duck` now saves the music level and drops it to 35 %; `volume_restore` (and the `tts_done`/`tts_error`/WAV-completion callbacks) put the exact level back — see BUG-002. |

### Verification

- `flutter analyze` — no issues.
- `flutter test` — all tests pass, including 8 new regression tests
  (`command_transcript_gate_test`: spoken-line echo, clipped echo, wake-prefixed echo;
  `voice_service_test`: hold/release forwarding, mic start clears a hold, shared-gate echo, dedupe;
  `tts_service_test`: `waitUntilSilent` immediate / on-done / timeout / stop).
- On-device confirmation still pending: rebuild and speak `on my torch`, then a follow-up command.
- **Update 2026-10-12:** rebuilt into `app-release.apk` (65.4 MB, 2026-10-12) together with BUG-010's fixes.
  Added `back-to-back commands each complete (never stuck)` regression test (sequential stop/play/stop all
  return promptly — green). On-device step now: install the new APK, speak a torch command + follow-up.

---

## BUG-002 — Spoken-reply volume ducking never covers the speech and drifts the volume up

- **Found:** 2026-09-26 during the BUG-001 audit (native + Dart volume pipeline)
- **Status:** `fixed`
- **Severity:** Medium (music volume creeps up ~1 step per voice command; ducking has no audible effect)

### Symptom

Every voice command nudged `STREAM_MUSIC` down one step (`volume_duck`) and up one step
(`volume_restore`). Because the two calls are not a save/restore pair:

1. **No real ducking.** `volume_duck` used `AudioManager.ADJUST_LOWER` (one step), not a duck to a
   low level, so the reply was barely quieter.
2. **The duck was already over before Vigil spoke.** `tts_speak` only *queues* the utterance and
   returns immediately, so `AppState.handleVoiceCommand` ran `volume.restore()` while the speech was
   still starting.
3. **Volume drifted upward.** Any unmatched `volume_restore` (barge-in, an error, TTS
   unavailable) raised the stream a step with nothing to offset it.

### Fix

- `VigilVoicePlugin.kt`: `volume_duck` saves the current music level (`duckedMusicLevel`) and drops
  it to `DUCK_FRACTION` (35 % of max). `volume_restore` puts the saved level back and is idempotent.
- Restore is now driven by **actual end-of-audio**, not by the Dart call order: the TTS
  `UtteranceProgressListener` (`onDone`/`onError`), `tts_stop` (barge-in), and the Piper WAV
  `setOnCompletionListener`/`setOnErrorListener` all call `restoreDuckedVolume()`.

---

## BUG-003 — Realtime WhatsApp message stream stopped being read aloud (silent regression)

- **Reported:** 2026-09-29 by HP, on-device — "notifications stop streaming / no voice of the messages"
- **Status:** `fixed` (2026-09-29)
- **Severity:** High (the realtime message stream is the product's headline feature)

### Symptom

Incoming WhatsApp messages produced **no spoken output**. The listener was still delivering them
(a message appeared in the in-app feed), so the bridge looked dead when the audio stage had in fact
been muted by a flag nobody could turn back on.

### Root cause (code trace)

`2ea072e` ("native offline reply + notification speech") wrapped the read-aloud block in a new flag:

```dart
// app_state.dart (before)
bool _speakNotifications = false;              // ← default silently switched the feature off
...
if (_speakNotifications && !_alertsPaused) {   // ← every message dropped here
  ... speakMostRecent(...)
}
```

Three defects compounded:

1. `setSpeakNotifications()` had **zero callers** — no `TermToggle` binds `state.speakNotifications`.
   The only switch in the UI ("Voice alerts (TTS)") drives `speakNewMessages`, a different flag, so
   the stream could **never be enabled**.
2. The flag was **not persisted**, so any value would reset to `false` on restart anyway.
3. The handler returns early on an empty body — and WhatsApp leaves `EXTRA_TEXT` empty for
   grouped/multi-line messages, which hits exactly that branch with no trace.

### Fix

| Layer | Change |
|-------|--------|
| `settings_store.dart` | New `speakNotifications` pref, **default `true`**, plus `speakMessages`; both persisted. |
| `app_state.dart` | `_speakNotifications` defaults to `true`, restored from the store in `init()`; `setSpeakNotifications` persists and logs to the feed; `_persistQuietly()` keeps storage errors out of the voice path. |
| `app_state.dart` | `_checkNotificationAccess()` runs at startup and writes a `high` feed alert when Android revoked notification access, instead of the stream looking silently dead. |
| `settings_screen.dart`, `voice_screen.dart` | New **"Read messages aloud"** toggle (`ValueKey('notif-stream-toggle')`) bound to `speakNotifications`. |
| `VigilNotificationListenerService.kt` | `bodyOf()` falls back `EXTRA_TEXT` → `EXTRA_TEXT_LINES` → `EXTRA_BIG_TEXT`, so grouped/multi-line messages are no longer dropped as empty. |
| `app_state.dart` | Spoken line is now `Message from <sender>. <text>` (sender from the title or a `Name:` prefix), clamped to ~220 chars so one long chat cannot block the queue. |

---

## BUG-004 — Voice reply announced "Reply sent." when WhatsApp never received anything

- **Reported:** 2026-09-29 by HP, on-device — voice replies reported success but no message left the phone
- **Status:** `fixed` (2026-09-29)
- **Severity:** High (a silently-lost reply is worse than a refused one)

### Root cause

```kotlin
// VigilVoicePlugin.kt (before)
"reply" -> result.success(replyToNotification("com.whatsapp", text))
...
val sbn = VigilNotificationListenerService.lastWhatsAppNotification ?: return false
if (sbn.packageName != packageName) return false          // hard-coded package
```

* The package was hard-coded to `com.whatsapp`. **WhatsApp Business** is `com.whatsapp.w4b`, so the
  guard `sbn.packageName != "com.whatsapp"` failed every attempt for Business users.
* `lastWhatsAppNotification` is one slot: once the chat was opened or the notification dismissed the
  stored `StatusBarNotification` was stale and its `actionIntent` threw.
* Boolean `false` was indistinguishable — "nothing to reply to", "no reply button" and "pending
  intent died" all looked the same to Dart, which then called
  `NotificationSpeakService.respondWith()`. That posts to the **Vigil backend feed** and spoke
  **"Reply sent."** — a truthful-looking confirmation of something that never happened.

### Fix

* `replyToNotification(text, contact, appHint)` returns a **status token**: `sent` · `no_target` ·
  `not_found` · `no_reply_action` · `failed` (Dart adds `unavailable` when the channel is missing).
* Targets come from `VigilNotificationListenerService.recentFor(contact, appHint)` — a bounded
  (16 chats / 30 min) sender→notification map covering WhatsApp, WhatsApp Business **and**
  Telegram — instead of a hard-coded package. Only notifications that actually carry a reply action
  and a body are remembered.
* Candidates are tried in recency order; a dead `actionIntent` falls through to the next match.
* `respondWith()` now *returns* its line instead of speaking (one confirmation per command) and no
  longer claims success: the fallback says **"Sent through your Vigil inbox: …"**.
* `app_state.dart` maps each token to a distinct confirmation ("Replied to priya: …", "No waiting
  message to reply to right now.", "That message has no reply button…", "WhatsApp did not accept the
  reply."). **No path says "sent" unless the native `send()` returned.**

---

## BUG-005 — Cannot reply to a named contact ("reply to Priya …")

- **Requested:** 2026-09-29 by HP — "reply by voice so replies speak the contact's name"
- **Status:** `fixed` (2026-09-29)
- **Severity:** Medium (with two people messaging, the reply always went to whoever texted last)

### Root cause

`_replyTextFrom()` stripped `reply\s+to\s+\w+` and **discarded the name**, and the native side only
ever had `lastWhatsAppNotification` to work from — so the reply went to the newest chat regardless,
and the confirmation ("Reply sent.") named nobody.

### Fix

* New `lib/services/reply_utterance.dart`: pure `parseReplyUtterance(spoken, knownContacts:)` →
  `ReplyUtterance(text, contact)`. Handles `reply to priya: on my way`,
  `send a message to amit that i am coming`, `reply thanks a lot to sara`, and `reply to rohit`
  (no body → the app asks "What should I say to rohit?"). Names seen in recent notifications match
  longest-first, so a two-word contact ("priya sharma") is not cut in half.
* `app_state.dart` keeps `_recentContacts` (last 8 senders, newest first) from `notif_posted` and
  feeds them to the parser; `_lastNotifTitle` stores the resolved **sender**, not the raw title.
* Native side matches too: `recentFor()` scores exact-normalized first, then containment, so a
  spoken "priya" finds a chat titled "Priya Sharma".
* Confirmation names the person — **"Replied to priya: on my way"** — and the feed logs
  `reply sent · priya`.
* `_appLabel(pkg)` replaced `pkg.split('.').last`, which yielded `"w4b"` / `"messenger"` and so could
  never match an app family as the reply hint.

### Verification

* `flutter test` — new coverage: `reply_utterance_test` (parser), `native_wiring_test` (streams by
  default, Business packages stream, muting keeps the feed, reply names the contact, `not_found` /
  `failed` reported honestly), `settings_store_test` (default-on + persistence).
* On-device pending: rebuild, receive two WhatsApp messages, say `reply to <name>: <text>`.

---

## Verification pass — 2026-09-29

`flutter test` **148/148 green** (was 136 + 12 failures), `flutter analyze` **no issues**.

Three further defects surfaced while getting the suite green — all real, all fixed:

1. **`_appLabel` returned `"w4b"`.** `if (pkg.contains('whatsapp')) return pkg.contains('w4b') ? 'w4b' : 'whatsapp';`
   kept the family distinction in the wrong place: that string *is* the native reply hint, and
   `recentFor()` matches it with `packageName.contains(hint)` — `"w4b"` would only ever match the
   Business package and never plain WhatsApp, so a hint learned from a Business notification could
   mis-route later replies. It now returns the family (`whatsapp`) for both packages.
   *(Symptom in the run: `notif · w4b — Amit: invoice is ready`.)*
2. **`AppState` used after `dispose()`.** The new `_checkNotificationAccess()` is `unawaited()` and its
   platform call resolves *after* `init()` returns, so it wrote a feed item into a model the widget
   tree had already disposed → `A AppState was used after being disposed`, which cascaded into five
   unrelated `app_state_test` cases. Added a `_disposed` flag, set first thing in `dispose()`, and
   guarded both `_checkNotificationAccess` and `addFeedItem` (the feed is also written by late async
   work elsewhere). Production equivalent: Android task-killing the activity mid-check.
3. **`google_fonts` poisoned the whole suite from one file.** `AppTheme` builds styles with
   `GoogleFonts.ibmPlexSans()`, which downloads the TTF over HTTPS on first use. `TestWidgetsFlutterBinding`
   answers every HTTP request with 400, so the fetch throws — asynchronously, after the widget test that
   triggered it passed — and the runner blamed whichever suite was running last
   (`test/theme/app_theme_test.dart`, which passes perfectly on its own). Added
   `test/flutter_test_config.dart`, which `flutter test` loads around every suite, setting
   `GoogleFonts.config.allowRuntimeFetching = false`; no font metrics are asserted anywhere, so the
   fallback font is fine and the late-error roulette is gone.
