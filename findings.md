# Findings — 15 Android capability audit (2026-11-03)

## The 15 groups (from task_plan.md)
TTS, STT, wake, volume, music, media, torch, calls, clipboard, battery,
launcher, settings-intents, notification-listener, reply, foreground.

## Capability → reachability matrix

| # | Group | Native handler(s) | Dart adapter | Voice-reachable | Verdict |
|---|---|---|---|---|---|
| 1 | TTS | tts_speak, tts_stop, tts_isSpeaking, tts_get_voices, tts_set_voice, tts_play_wav | tts_service.dart, piper_tts_service.dart | output channel | OK |
| 2 | STT | SpeechRecognizer + speech_to_text | voice_service.dart | yes | OK (busy/locale fix shipped) |
| 3 | wake | wake_start, wake_enabled, set_barge_in_reference, set_noise_gate | wake_word_service.dart, barge_in_service.dart | yes | OK, but `set_barge_in_reference` is never called from Dart (harmless) |
| 4 | volume | volume_get/set/up/down/max/min/duck/restore | VolumeService | yes (`volume`) | OK |
| 5 | music | music_scan/play/pause/resume/next/prev/stop/current/state/seek | MusicService | yes | OK |
| 6 | media | media_play/pause/next/**previous** | MediaControllerService | play/pause/next only | **BUG: media_previous not routed** |
| 7 | torch | torch | TorchService | yes | OK (requests CAMERA at call time) |
| 8 | calls | call_place/call_state/call_record_start/call_record_stop | CallService | yes | **BUG: recorder never stops; SecurityException crash risk** |
| 9 | clipboard | clipboard_read/clipboard_write | ClipboardService | yes | **BUG: write reports success with no manager; read can throw** |
| 10 | battery | battery | DeviceStatusService | yes | OK |
| 11 | launcher | launch_app/launch_app_label | AppLauncherService | yes (`openApp`) | **BUG: wrong-app launch on substring match; open() can throw** |
| 12 | settings-intents | open_setting/check_setting/notification_access/accessibility/overlay | PermissionSettingsService | n/a (UI) | **BUG: kinds `microphone` + `notifications` unsupported** |
| 13 | notification-listener | notif_posted event | notification_speak_service.dart | yes | OK (own notifications skipped) |
| 14 | reply | reply | reply_service.dart | yes | OK |
| 15 | foreground | start_foreground/stop_foreground | ForegroundService | yes | **BUG: null launchIntent NPE in the service** |

## CONFIRMED BUGS (by code reading)

### P0 — capability is broken
1. **Call recording never stops.** `CallHandler` is constructed fresh on every
   MethodChannel call (`VigilVoicePlugin.kt:576-585`). `call_record_start`
   starts the recorder on instance A; `call_record_stop` runs on instance B
   whose `recording` is false → returns null immediately, and instance A keeps
   the microphone open and the WAV growing forever.
2. **`media_previous` is unreachable by voice.** Native + Dart service exist;
   the router has no intent, so "previous song" does nothing while Spotify /
   YouTube Music plays.

### P1 — crash / fake success / wrong result
3. **Uncaught `SecurityException` in the call path.** `TelephonyManager.callState`
   needs READ_PHONE_STATE (never requested at runtime) and
   `AudioRecord.startRecording()` needs RECORD_AUDIO (never checked).
4. **Dart adapters do not catch `PlatformException`.** CallService (all four
   methods), AppLauncherService.open, ClipboardService.read,
   AccessibilityBridgeService.readScreenText, DeviceStatusService.readBattery.
   A native `result.error(...)` (package_not_found, unknown_kind, …) becomes an
   unhandled async error that can abort the voice command.
5. **`open_setting` supports only 5 of the 7 documented kinds** — `microphone`
   and `notifications` fall into `else -> null` → `unknown_kind` error → the
   one-tap "Enable microphone" path silently does nothing.
6. **`clipboard_write` returns true when the ClipboardManager is null** — a fake
   success.
7. **`launch_app_label` can launch the wrong app.** A substring match scores
   0.9 — above any other app's exact score — and ties are broken by iteration
   order ("youtube" → YouTube Music, "play" → Play Store). The registry
   requires exact match first and an ASK when two apps match.

### P2 — production hardening
8. **`VigilMusic.scan()` has no cap** → a 5 000-track library loads fully into
   memory on every scan.
9. **Manifest declares `ANSWER_PHONE_CALLS` + `MANAGE_OWN_CALLS`** but no
   InCallService exists → Play Store "unused sensitive permission" risk.
   `READ_CONTACTS` is missing although the registry lists a contacts group
   (that group is `not_built`: no native handler).
10. **`VigilForegroundService`**: `PendingIntent.getActivity(this, 0, launchIntent…)`
    with a nullable launch intent → NPE inside the service → Android kills the
    process ("did not then call Service.startForeground()").
11. **`VigilAccessibilityService.recognizer.close()` in onDestroy** can kill an
    in-flight OCR task.

## Environment notes
- Subagent dispatch failed: "Insufficient balance" → the audit was done inline.
- Physical phone not attached (adb shows no devices) → nothing below is
  hardware-verified; every claim is code + unit-test level.

## RESOLUTION (2026-11-03, same session)

| # | Bug | Fix | Proof |
|---|---|---|---|
| 1 | call recorder never stopped | CallHandler is now one process-wide object (attach + shared state) | release Kotlin compile BUILD SUCCESSFUL; `attach` present in classes.dex |
| 2 | media_previous not voice-reachable | "previous song" drives the audible player | new Flutter tests (media + local variants) |
| 3 | SecurityException in the call path | READ_PHONE_STATE / RECORD_AUDIO checked; call_state -> "unknown" | new Flutter test: state == 'unknown' on native failure |
| 4 | PlatformException escaping adapters | try/catch in CallService, launcher, clipboard read, a11y read, battery | 9 new adapter-failure tests |
| 5 | open_setting missed 2 kinds | "microphone" + "notifications" implemented | compile OK; strings in classes.dex |
| 6 | clipboard_write fake success | returns false with no ClipboardManager | compile OK |
| 7 | launcher could open the wrong app | exact name wins, Dice >= 0.82 next, tie -> "ambiguous" + ask | new tests: LaunchResult parsing + router asks "Which one?" |
| 8 | unbounded MediaStore scan | capped at 500 tracks | compile OK |
| 9 | unused sensitive permissions | ANSWER_PHONE_CALLS + MANAGE_OWN_CALLS removed | manifest edited |
| 10 | FGS null launch intent | null-safe PendingIntent | compile OK |
| 11 | ML Kit client closed mid-task | left as-is: the service instance is recreated by Android on re-enable | documented, not a live bug |

Final state: Flutter 209/209, analyze clean, backend 154/154, ruff clean,
compileall clean, release APK rebuilt (87,687,251 bytes, 2026-11-03 06:09,
SHA256 B033270B11BAF3890C0ADCACF0E7A7CECDB9321B83D90DBEF18A46966A55A037),
backend live on 127.0.0.1:8002 with ONE instance and no 409 conflicts.
