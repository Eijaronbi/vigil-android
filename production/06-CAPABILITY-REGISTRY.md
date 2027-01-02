# 06 — Capability Registry

This is the canonical list of things VIGIL can do on the device and on the server.
The Dart layer, Kotlin handlers, tool schemas and Settings UI are all generated from
or checked against this list. A capability that is not here does not exist.

Machine-readable source: `capabilities.yaml` (to be created in the app repo). CI
compares this document, the YAML and the Kotlin `when` branches.

---

## 1. Capability states

Every capability reports one of:

| State | Meaning | UI |
|---|---|---|
| `available` | permission granted, handler present, last probe ok | ready |
| `permission_missing` | handler present, OS permission not granted | "Enable X" |
| `unsupported` | device/OS cannot do it | "Not supported on this device" |
| `not_built` | declared but no handler | hidden from users |
| `degraded` | worked before, last probe failed | reason + retry |

The Settings screen must never show `ready` unless the state is `available`.

---

## 2. Confirmation classes

| Class | Use | UX |
|---|---|---|
| `none` | read-only, reversible | execute |
| `soft` | reversible but visible | speak plan, 2 s cancel window |
| `hard` | send, delete, call, change setting | screen tap or explicit "yes" |
| `payment` | money, trade, withdrawal | summary card + tap + partner PIN/biometric |

`payment` can never be downgraded by a model, a client flag or a plan.

---

## 3. Registry

### 3.1 Voice and speech

| ID | Native / route | Args | Returns | Permission | Confirm | Offline | Timeout | Notes |
|---|---|---|---|---|---|---|---|---|
| `device.tts.speak` | `tts_speak` | `text` | bool | none | none | yes | 3 s | stops current utterance first |
| `device.tts.stop` | `tts_stop` | — | bool | none | none | yes | 3 s | |
| `device.tts.status` | `tts_isSpeaking` | — | bool | none | none | yes | 1 s | |
| `device.tts.voices` | `tts_get_voices` | — | list | none | none | yes | 5 s | may be empty before init; retry once |
| `device.tts.set_voice` | `tts_set_voice` | `name` | bool | none | none | yes | 3 s | English filter in UI |
| `device.voice.start` | `wake_start` | `enabled`, `word` | bool | RECORD_AUDIO | none | yes | 3 s | continuous mode; wake word optional |
| `device.voice.stop` | `wake_start` | `enabled:false` | bool | RECORD_AUDIO | none | yes | 3 s | |
| `device.voice.status` | `wake_enabled` | — | bool | RECORD_AUDIO | none | yes | 1 s | |
| `device.voice.barge_in_reference` | `set_barge_in_reference` | `rms` | bool | none | none | yes | 1 s | echo threshold |
| `device.noise_gate` | `set_noise_gate` | `minVoicedMs`, `rms` | bool | RECORD_AUDIO | none | yes | 1 s | native VAD tuning |

Events: `tts_done`, `tts_error`, `wake_result`, `voice_state`.

### 3.2 Foreground and lifecycle

| ID | Native | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.foreground.start` | `start_foreground` | `title`, `text` | bool | FOREGROUND_SERVICE, POST_NOTIFICATIONS (13+) | none | yes | 3 s |
| `device.foreground.stop` | `stop_foreground` | — | bool | — | none | yes | 3 s |

Android 14 requires a declared foreground service type. VIGIL declares `microphone`
for voice sessions and `dataSync` for feed sync, each started only when needed.

### 3.3 Volume and media

| ID | Native | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.volume.up` | `volume_up` | `percent` (1–100) | int | none | none | yes | 3 s |
| `device.volume.down` | `volume_down` | `percent` | int | none | none | yes | 3 s |
| `device.volume.set` | `volume_set` | `percent` (0–100) | int | none | none | yes | 3 s |
| `device.volume.get` | `volume_get` | `stream` (music/ring/alarm) | int | none | none | yes | 1 s |
| `device.volume.max` | `volume_max` | — | int | none | none | yes | 3 s |
| `device.volume.min` | `volume_min` | — | int | none | none | yes | 3 s |
| `device.volume.duck` | `volume_duck` | — | bool | none | none | yes | 3 s | lowers music during TTS |
| `device.volume.restore` | `volume_restore` | — | bool | none | none | yes | 3 s | restores only if duck was applied |
| `device.media.play` | `media_play` | — | bool | notification access (media session) | none | yes | 3 s |
| `device.media.pause` | `media_pause` | — | bool | notification access | none | yes | 3 s |
| `device.media.next` | `media_next` | — | bool | notification access | none | yes | 3 s |
| `device.media.previous` | `media_previous` | — | bool | notification access | none | yes | 3 s |

Media keys are best-effort broadcasts. If no active session exists, return
`no_session`; the router says "nothing is playing".

`device.media.previous` is voice-reachable: "previous song" / "previous track"
drives the **audible** player — the media session when another app is playing,
otherwise Vigil's own library.

### 3.4 Local music

| ID | Native | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.music.scan` | `music_scan` | — | tracks | READ_MEDIA_AUDIO (13+) | none | yes | 10 s |
| `device.music.play` | `music_play` | `query` or `track_id` | bool | READ_MEDIA_AUDIO | none | yes | 5 s |
| `device.music.pause` | `music_pause` | — | bool | — | none | yes | 3 s |
| `device.music.resume` | `music_resume` | — | bool | — | none | yes | 3 s |
| `device.music.next` | `music_next` | — | bool | — | none | yes | 3 s |
| `device.music.previous` | `music_prev` | — | bool | — | none | yes | 3 s |
| `device.music.stop` | `music_stop` | — | bool | — | none | yes | 3 s |
| `device.music.current` | `music_current` | — | track/state | — | none | yes | 1 s |
| `device.music.state` | `music_state` | — | state | — | none | yes | 1 s |
| `device.music.seek` | `music_seek` | `seconds`, `relative` (bool, default false) | `seeked` / `no_track` / `out_of_range` | — | none | yes | 3 s |

`current` returns `{title, artist, playing, position_ms}`. Bare "pause" prefers local
music when `playing=true`, otherwise pauses alerts.

`music_seek` is absolute by default: `seconds` is the target position in the
current track ("the 2nd minute", "3:20"). With `relative=true` the native
player moves the playhead from its real current position ("skip forward 30
seconds" -> `seconds: 30`, "go back 10 seconds" -> `seconds: -10`), clamping
at 0 and refusing a target past the end of the track.

### 3.5 Apps, screen and input

| ID | Native | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.app.launch` | `launch_app` | `package` or `label` | bool | QUERY_ALL_PACKAGES (declared) | none | yes | 5 s |
| `device.app.label` | `launch_app_label` | `label` | bool | QUERY_ALL_PACKAGES | none | yes | 5 s |
| `device.screen.read` | `a11y_read` | — | text | Accessibility | none | yes | 1 s |
| `device.screen.capture_text` | `capture_screen_text` | none | `{text, chars}` or `{error}` | Accessibility + Android 11+ | soft | yes | 15 s |
| `device.clipboard.read` | `clipboard_read` | — | text | none (foreground only on 10+) | none | yes | 1 s |
| `device.clipboard.write` | `clipboard_write` | `text` | bool | none | soft | yes | 1 s |
| `device.torch.set` | `torch` | `on` | bool | CAMERA (13+ may not require) | none | yes | 3 s |
| `device.battery.get` | `battery` | — | int | none | none | yes | 1 s |

Launch by label uses exact match first, then Dice similarity ≥0.82 (both after
filler words such as "my"/"the"/"app" are removed). If two apps match equally
well, nothing is launched: the capability returns `ambiguous` with the
candidate labels and the app asks the user which one. Never launch a package
outside the resolved candidate set, and never let a substring match outrank an
exact one.

`device.screen.capture_text` is a single-flight, explicit-command capability. It uses
`AccessibilityService.takeScreenshot` (API 30+) and bundled ML Kit recognition on the
device, then returns text to Flutter; the Dart path copies it with
`device.clipboard.write`. It never uploads, stores, logs, or speaks the extracted text.
Secure windows may return `secure_window`. Android 10 and older return `unsupported`.

### 3.6 Settings and permissions

| ID | Native | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.settings.open` | `open_setting` | `kind` | bool | none | none | yes | 5 s |
| `device.settings.check` | `check_setting` | `kind` | state | none | none | yes | 2 s |
| `device.permission.notification_access` | `notification_access` | — | bool | none | none | yes | 2 s |
| `device.permission.accessibility` | `accessibility` | — | bool | none | none | yes | 2 s |
| `device.permission.overlay` | `overlay` | — | bool | none | none | yes | 2 s |
| `device.permission.battery_unrestricted` | `check_setting` | `battery` | bool | none | none | yes | 2 s |

`kind` values: `notification_access`, `overlay`, `accessibility`, `app`, `battery`,
`microphone`, `notifications`.

`microphone` and `notifications` open the app's details / notification settings
page (the microphone grant itself is the one-tap runtime dialog). An unknown
kind returns `unknown_kind`; the Dart layer turns that into "not opened"
instead of an unhandled error.

### 3.7 Notifications, calls and replies

| ID | Route | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `device.notification.listen` | service event | — | event | Notification access | none | yes | — |
| `device.notification.reply` | `reply` | `package`, `text` | bool | Notification access | hard | yes | 5 s |
| `device.call.place` | `call_place` | `number` or `contact_id` | bool | CALL_PHONE | hard | yes | 5 s |
| `device.call.state` | `call_state` | — | state | READ_PHONE_STATE | none | yes | 2 s |
| `device.call.record.start` | `call_record_start` | — | bool | RECORD_AUDIO + consent | hard | yes | 3 s |
| `device.call.record.stop` | `call_record_stop` | — | path/meta | — | none | yes | 3 s |
| `device.call.messages` | server `/call-messages` | `call_id` | summary | — | none | no | 10 s |

Call recording is unavailable or restricted on many Android 10+ devices. Report
`unsupported` honestly; never claim it works when the OS blocks it. The
recorder captures the **microphone** (the voice-mail the caller leaves), not
the call uplink — Android 10+ does not expose the call audio to a normal app.
`call_state` returns `unknown` when READ_PHONE_STATE is not granted, so the
user is never told "no incoming call" when the state simply could not be read.

### 3.8 Contacts

| ID | Route | Args | Returns | Permission | Confirm | Offline | Timeout |
|---|---|---|---|---|---|---|---|
| `contact.search` | device | `query` | candidates | READ_CONTACTS | none | yes | 2 s |
| `contact.call` | device | `contact_id` | bool | READ_CONTACTS + CALL_PHONE | hard | yes | 5 s |

Only a `contact_id` and display name leave the device when a cloud model helps resolve
an ambiguous name. The phone number never leaves the device.

### 3.9 Alerts

| ID | Route | Args | Returns | Confirm | Notes |
|---|---|---|---|---|---|
| `alerts.pause` | local + server | `minutes?` | bool | none | pauses spoken alerts, not messages |
| `alerts.resume` | local + server | — | bool | none | |
| `alerts.snooze` | server | `until` | bool | none | current alert only |

### 3.10 Exchange and ramp

| ID | Route | Args | Returns | Confirm | Notes |
|---|---|---|---|---|---|
| `exchange.link.start` | server | `provider` | auth URL | none | opens partner consent |
| `exchange.balances` | server | `link_id` | balances | none | cached 30 s |
| `exchange.quote` | server | `side`, assets, amount | quote | none | expires 30 s |
| `exchange.order` | server | `quote_id`, `client_order_id` | order | payment | requires confirmation |
| `exchange.withdraw` | server | `asset`, `amount`, `destination_ref` | order | payment | allowlist + delay |
| `exchange.addresses.add` | server | `chain`, `address`, `label` | address | hard | 24 h before use |
| `ramp.quote` | server | direction, amounts | quote | none | |
| `ramp.order` | server | `quote_id` | order | payment | provider KYC may follow |

### 3.11 Agent

| ID | Route | Args | Returns | Confirm | Notes |
|---|---|---|---|---|---|
| `agent.start` | device + server | `app_package`, `goal`, `slots` | session | none | visible session |
| `agent.observe` | server | `session_id`, redacted screen | action | none | secure screens blocked |
| `agent.result` | server | `session_id`, `step_index`, result | next | none | |
| `agent.confirm` | server | `confirmation_id` | status | payment | user tap |
| `agent.cancel` | device + server | `session_id` | status | none | kill switch |

---

## 4. Permission matrix

| Permission | Required by | Request type | Notes |
|---|---|---|---|
| `RECORD_AUDIO` | voice, wake, call record | runtime | denied → voice state `permission_missing` |
| `POST_NOTIFICATIONS` | alerts, foreground | runtime (33+) | denied → in-app alerts only |
| `BIND_NOTIFICATION_LISTENER_SERVICE` | notification listen, media session | Settings | special access |
| `SYSTEM_ALERT_WINDOW` | confirmation overlay, agent banner | Settings | not used for ads |
| `BIND_ACCESSIBILITY_SERVICE` | screen read, agent | Settings | user-initiated actions only |
| `CALL_PHONE` | call place | runtime | fallback to dialer intent |
| `READ_CONTACTS` | contact search | runtime | optional |
| `READ_PHONE_STATE` | call state | runtime | optional |
| `READ_MEDIA_AUDIO` | local music | runtime (33+) | optional |
| `CAMERA` | torch | runtime | optional |
| `FOREGROUND_SERVICE` + types | voice/sync | manifest | Android 14 type required |
| `QUERY_ALL_PACKAGES` | app launcher | manifest | Play policy declaration |

Every denied permission must produce a one-tap path to the correct Settings page and a
plain-language explanation.

---

## 5. Honesty checklist

A capability may be shown as ready only if all are true:
1. The Kotlin handler is present and reachable in the MethodChannel `when`.
2. The Dart constant matches the handler name.
3. The required permission is granted (checked live, not cached).
4. A probe in the last 24 hours succeeded.
5. The Settings label matches the actual behavior.

If any is false, show `permission_missing`, `unsupported`, `degraded` or `not_built`
with a reason. Never show a green tick as decoration.

---

## 6. Change control

Adding a capability requires, in one PR:
1. A row in this document and in `capabilities.yaml`.
2. A Kotlin handler and a Dart adapter.
3. A tool schema (if voice-reachable) and a router test.
4. A permission declaration and an onboarding row.
5. A unit test for the Dart adapter and a device smoke test.
6. An entry in `09-TESTING.md` if a new test layer is needed.

Removing a capability requires a deprecation note and a migration for any saved
automation that references it.

### FR-VOICE-14/20 — `facebook_navigate`

Requires the Android accessibility grant, a live interactive session, an unlocked
phone, and the Facebook foreground package. Accepts `action` = home, friends,
notifications, menu, reels, up or down. Only unambiguous exact navigation labels
or scrolling are supported; no posting, text entry, financial actions or screen
export. Returns false on mismatch. Device acceptance is pending.
