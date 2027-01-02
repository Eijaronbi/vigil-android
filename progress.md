# VIGIL Live-Readiness â€” Progress

- [x] task_plan.md created (phases defined)
- [x] findings.md created (issues + known facts + open questions)
- [x] Phase 1: Flutter audit â€” connector truthfulness, mock removal, wake-word wiring, Android capability paths
- [x] Phase 2: Backend audit â€” watchers live, /api/sources truthful, extension web.whatsapp path
- [x] Phase 3: Fixes (app + backend + extension)
  - Backend: truthful /api/sources, telegram bot from env, discord/gmail/whatsapp live wiring, chat /query +/reply +/summary, WhatsApp reply for extension
  - App: mock removed (truthful offline), live connectConnector for all 9 connectors, wake word wiring (Dart + Kotlin wake_start word arg), async connect wizard
  - Extension: message-id dedup, 1:1 sender resolve, compose-box typing + send, config popup
- [ ] Phase 4: Setup guide (env/bot tokens, GitHub init, VPS quick-start, WhatsApp webhook + Chrome)
  - [x] .env.example, .gitignore + .dockerignore updated, README VPS deploy guide
  - [ ] Commit/push to GitHub (waiting on user)
- [x] Phase 5: Verify â€” pytest 66/66, flutter analyze clean, flutter test 85/85, boot smoke (/api/sources telegram connected, /api/chat/* 200)
- [x] Phase 6: Build release APK (vigil-app) - `build/app/outputs/flutter-apk/app-release.apk` (historical 22.0MB debug build; current build is release-signed)

## Session 08/13 status
- Kotlin `wake_start` accepts `word`; analyze clean; all 85 app tests pass (3 stale tests updated for truthful mock).
- GitHub-ready prep done: .env.example, .gitignore, .dockerignore, README deploy guide.
- Fixed release build: `getEnabledNotificationListeners`/`ENABLED_NOTIFICATION_LISTENERS` unresolved â†’ replaced with cross-API `enabled_notification_listeners` secure-string check.
- Remaining: commit + push (needs user OK).

## Session 2026-10-14
- Skills loaded: planning-with-files, systematic-debugging, test-driven-development,
  verification-before-completion.
- Recon: 18 files uncommitted (+1408/-308, all voice/mic path); BUGS-001..010 logged,
  suite was 160/160 green 2026-10-12; APK on disk 68.5 MB (BUGS.md says 65.4 â€” discrepancy noted).
- Flutter SDK = C:\tools\flutter (needs CI=true env; extracted copy unusable).
- Next: exact mic symptom from user â†’ root cause â†’ TDD fix.

## Session 2026-10-14 â€” mic re-arm fix (manual path; wake path audited OK)
- Symptom (user): manual mic re-arms visually but ignores next command.
- Hypothesis H8: plugin stop()/listen() future never completes on-device,
  stranding the mic while UI shows listening.
- TDD: `mic re-arms even when the plugin stop() hangs` â€” RED (5s strand),
  then GREEN after bounding all direct plugin awaits (3s `_pluginOpTimeout`).
- Fix scope (voice_service.dart only): SpeechPlugin seam + bounded
  initialize/stop/listen + retry on failed start. No behavior change otherwise.
- Wake path (Kotlin): onResults/onError/onEndOfSpeech + watchdog all reschedule;
  no defect found â€” left untouched per do-not-break rule.

## Session 2026-10-21 - production doc set complete
- Wrote canonical spec in `VIGIL/docs/production/` (17 files):
  README, 00-PRD, 01-ARCHITECTURE, BACKEND, schema.sql, 02-DATA-MODEL,
  03-API-CONTRACTS, 04-VOICE-ROUTER, 05-APP-AGENT, 06-CAPABILITY-REGISTRY,
  07-CONNECTORS, 08-SECURITY-PRIVACY-COMPLIANCE, 09-TESTING, 10-ROADMAP,
  11-AI-BUILD-RULES, 12-DESIGN-REQUIREMENTS, GROQ-TEST-PROMPTS.
- Locked: FastAPI+Postgres16+Redis+Celery modular monolith; Groq behind a
  provider-agnostic gateway with deterministic fallback; Android executes,
  server plans; partner-exchange delegated trading (no custody/keys/PIN);
  connector = manifest + fixed runtime (HTTP/OpenAPI/MCP).
- Agent: OPAY skill pack (balance/airtime/data/bill/transfer-draft) with
  propose -> user confirms, secure-screen stop, 20 steps/90 s, replay tests.
- Verified: no TODO/TBD placeholders; README map matches files.
- Baseline unchanged: flutter test 162/162, analyze clean (2026-10-14).
- Device: not run (no emulator; physical phone only).
- Next: rebuild release APK, then P0 backend skeleton (auth + tenant RLS +
  migrations) per docs/production/10-ROADMAP.md.

## Session 2026-10-21 - release APK rebuilt
- `flutter build apk --release --no-pub` -> success in 989s.
- Artifact: build/app/outputs/flutter-apk/app-release.apk, 68,581,968 bytes (65.4 MB),
  2026-10-21 16:56. Replaces the stale 68,578,914-byte 10-Oct build.
- Not installed: no adb device attached in this session.

## Session 2026-10-21 - P0 backend foundation
- Added core: errors taxonomy, uuid7 ids, startup safety checks (11 tests).
- Added auth: Argon2id passwords, JWT access + rotating opaque refresh with
  reuse detection, 6-digit HMAC pairing codes (26 tests).
- Added db: tenant context + SET LOCAL app.tenant_id, Postgres engine/session,
  schema loader, drop path; Alembic 0001 applies docs/production/schema.sql.
- Added /healthz, /readyz, X-Request-ID middleware, AppError handler.
- Tests: pytest -q -> 124 passed (baseline 76). Alembic offline SQL verified.
- Not verified: Postgres/RLS integration (no Docker/Postgres on this machine).
- Flutter untouched; APK from earlier this session remains valid.
- State: PLAN_PROGRESS_APP_STATE.md (renamed from handoff)


## Session 2026-10-26 - connector V1
- Backend framework in backend/integrations/: registry, Fernet credentials,
  SSRF-safe HTTP, executor, approvals, audit, rate limit, OpenAI provider.
- Connectors: OpenAI, n8n, OpenClaw (n8n-compatible), GitHub, generic HTTP.
- /api/integrations/* + chat dynamic tools + /api/chat/stream.
- Flutter: catalog/wizard/icons for OpenAI/n8n/OpenClaw/GitHub, connect payload,
  ask() and connector voice intent to the backend planner.
- Tests: pytest -q -> 149 passed (25 new); flutter test -> 165/165; analyze clean.
- Not verified: live provider APIs, Postgres RLS, device install/voice behavior.
- Docs updated: 03, 07, 08, 09, 10, BACKEND, README, PLAN_PROGRESS_APP_STATE.
- Release APK rebuilt with connector changes: 68,590,360 bytes (65.4 MB),
  2026-10-26 10:49, SHA256 7B0882F92BE36DBD05AF643410A24A2EC12BD7477E60DEA60224928BA4187748.

## Session 2026-10-27 - music seek + screen OCR plan
- Music seek: timestamp/spoken parsing, native `music_seek(seconds)`, error
  tokens, and 42 focused tests green; full Flutter suite 169/169.
- Screen OCR plan: AccessibilityService.takeScreenshot (Android 11+) + on-device
  ML Kit -> clipboard; explicit voice trigger, no upload/storage/logging of screen
  text. Existing `read the screen` stays untouched.
- Optional vision fallback documented only: GMI 429/402, Groq/OpenRouter 401,
  OpenAI not configured; NVIDIA NIM requires NVIDIA_API_KEY and consent.
- Background chaining: `_openApp` does not stop recognition; unit tests planned.
  Device microphone/accessibility behavior remains unverified (no adb/emulator).
- Plan file: docs/superpowers/plans/2026-10-27-screen-ocr-clipboard.md
  Not installed (no adb device/emulator).

## Session 2026-10-27 - screen OCR implemented + APK rebuilt
- Dart: ScreenOcrResult/ScreenOcrService, screenOcr intent, clipboard handler;
  "copy screen text" no longer collides with clipboard_copy.
- Android: AccessibilityService.takeScreenshot + bundled ML Kit OCR; 15 s
  timeout, 20,000-char cap, single-flight guard; secure windows -> secure_window.
- Config: res/xml/accessibility_service_config.xml with canTakeScreenshot;
  manifest metadata + strings; ML Kit text-recognition 16.0.1.
- Privacy: no upload, no image/OCR text to disk, no screen text in logs/TTS.
- Tests: Flutter 179/179, analyze clean; backend 149 passed; Kotlin release
  compile successful.
- APK: 87,513,443 bytes (83.5 MB), 2026-10-28 15:18,
  SHA256 06F180683DB227FF1FF2B9E010878521CD08DCB8BC37065E19244E61EA569704.
- Signing: release key CN=VIGIL (verified with apksigner); keystore outside git.
  Signing values are in .env (VIGIL_KEYSTORE_PATH/ALIAS/PASSWORDS).
- APK static check: accessibility service + v22 `canTakeScreenshot=true` and ML Kit
  registrars are packaged (aapt). Runtime capture still needs a device.
- Not installed; real screenshot/OCR, secure-window, and background mic path
  still need the physical phone.

## Session 2026-10-30 / 2026-11-03 - mic fix, dead LLM chain, production pass
- Mic root cause (from device logcat, not guesswork): speech_to_text 6.6.2 marks
  EVERY error "permanent: true", including Android ERROR_RECOGNIZER_BUSY. Our
  wrapper trusted the flag, so one busy answer killed the mic for good. A 250 ms
  restart storm then produced "startListening ... capacity is full", the native
  always-listen listener asked for the missing en-NG pack (error 12) and spun in
  a 150 ms loop, and native + manual mic competed for the single microphone.
- Fix: Dart treats busy/no-match/timeout/network as transient with exponential
  backoff (250 ms -> 4 s cap, busy 2 s gap), single-flight guard, network-STT
  fallback, no more bogus "(permanent)". Kotlin falls back en-NG -> en-US ->
  device default. Manual mic and native always-listen are now mutually
  exclusive, and the toggle reads the real native state. 6 regression tests.
- Backend AI was dead: GMI 402 (no balance), OpenRouter 401, Groq model
  qwen/qwen3.6-27b 404. Verified working: Groq qwen/qwen3.8-27b (chat + JSON).
  Provider chain is now Groq-first with real failover, empty completions are
  treated as provider failures, failures are logged under "vigil.llm"
  (provider name + status code, never the key).
- Backend hardening: CORS_ORIGINS honoured, /api/health reports the real
  engine, per-user Telegram watcher reports the real bot username, AUTH_PASSWORD
  replaced the unsafe default "vigil" (value stays in .env only), startup
  refuses unsafe defaults in production.
- Test isolation: pytest used to drop_all on the configured engine and wiped the
  live demo DB. Tests now point at a throwaway SQLite file; live DB verified
  intact (24 messages, 1 user).
- Android: network_security_config.xml (cleartext refused everywhere except
  localhost/127.0.0.1/10.0.2.2/demo LAN IP) - without it the app could not
  reach any http backend on Android 9+; app label "Vigil"; hardcoded admin
  password removed from the one-tap button (the server-set password is stored
  locally instead); device.media.previous implemented (VigilMedia.prev +
  media_previous + MediaControllerService.previous()); accessibility screen-text
  cache cleared on service teardown.
- Fonts: IBM Plex Mono/Sans are now bundled as assets. google_fonts otherwise
  fetched them over HTTPS on first launch, which failed offline and made the
  suite flaky (the unhandled async font error landed on whichever test was
  running - it failed app_theme_test only in a full run).
- Test failures fixed properly: the new login test hung because
  SharedPreferences.getInstance() never completes inside testWidgets' fake-async
  zone without setMockInitialValues (proved with a 20 s timeout probe); the
  theme flake was a real latent race, fixed by bundling the fonts.
- Lint: ruff backend tests -> All checks passed (was 20 findings, all in files
  unrelated to this work; SQLAlchemy boolean filters now use .is_(True/False)).
- Verified: Flutter 187/187, analyze clean; backend 149/149; live backend smoke
  (/healthz, /readyz, /api/health, /api/ping, admin-login, /api/sources,
  /api/messages, /api/dashboard/stats, /api/chat/query with a real AI answer).
- APK: 87,676,655 bytes (83.6 MB), 2026-10-30 04:06,
  SHA256 1846596E3F2E604085187EAC6C82488FB6AFCA9DD4308EEBBF04EBE8225C1D95,
  release-signed CN=VIGIL (verified with apksigner). aapt confirms label
  "Vigil", networkSecurityConfig and the bundled fonts.
- NOT verified: the phone was not attached, so the mic fix, OCR clipboard and
  always-listen still need an on-device run; GMI/OpenRouter need credit/key;
  Postgres/Alembic/RLS need a database; n8n/OpenClaw/GitHub/OpenAI are mocked.
- Status report for the grant/demo: VIGIL/VIGIL_STATUS_PROTO.txt (rewritten).

## Session 2026-11-03 - Telegram 409 fix + natural seek phrasings
- Root cause of the recurring "terminated by other getUpdates request" 409:
  the env token and the admin user's stored token are the SAME bot, and both
  the global watcher and the per-user watcher polled it. Telegram allows one
  getUpdates poller per token and kills the second one, which silently stops
  message delivery.
- Fix: backend/watchers/telegram_watcher.py gained telegram_poll_plan(), which
  plans exactly one poller per distinct token (user tokens win over the env
  token, duplicate user tokens get one poller). main.py's lifespan uses it.
  Verified live: 0 conflicts in the log, /api/sources shows the real bot
  username, message delivery path unchanged. 5 new tests.
- Voice: "forward song the 2nd minute" did not work - the parser had no
  ordinals ("2nd") and the seek gate demanded "to/at/from". Now supported:
  ordinal minutes ("the 2nd minute", "the 3rd minute"), clock positions,
  "minute 3", plus relative movement ("skip forward 30 seconds", "go back 10
  seconds") which the native player applies from the real playback position
  (music_seek gained a `relative` flag in VigilMusic/VigilVoicePlugin).
  "skip this track" still changes the track, not the position.
- Follow-up hardening (same day): phone speech recognition frequently spells
  ordinals out ("the second minute" instead of "the 2nd minute"), which the
  first version did not understand. Spelled-out ordinals before a minute are
  now parsed as positions, while "twenty seconds" stays a 20-second duration.
  3 new tests.
- Tests: Flutter 196/196 (9 new seek tests), analyze clean; backend 154/154
  (5 new poll-plan tests), ruff clean.
- Release APK rebuilt with the seek work: 87,684,354 bytes, built 2026-11-03
  03:07, SHA256 558543062DE13104D21D96826DEAEF5765924078F439D3C6F3932F40152EC0BA,
  signed CN=VIGIL.

## Session 2026-11-03 - 15 Android capability audit + backend runbook
- Audited all 15 Android groups end to end (native -> Dart adapter -> voice
  intent -> executor -> spoken confirmation). Matrix in findings.md; the
  capability registry (docs/production/06-CAPABILITY-REGISTRY.md) was updated
  to match the real behaviour.
- Bugs found and fixed:
  - P0 call recording never stopped: CallHandler was constructed per
    MethodChannel call, so `call_record_stop` ran on a fresh instance and the
    original recorder kept the microphone open forever. It is now one
    process-wide handler (like VigilMusic).
  - P0 `media_previous` had no voice intent: "previous song" now drives the
    audible player (media session when another app plays, else the library).
  - P1 Dart adapters let PlatformException escape (call service, launcher,
    clipboard read, a11y read, battery) and aborted the voice command. All
    now degrade to a truthful value; `call_state` returns `unknown` when the
    state cannot be read, and the spoken reply says so.
  - P1 `open_setting` did not support the `microphone` / `notifications`
    kinds (the registry lists both).
  - P1 `clipboard_write` reported success with no clipboard service.
  - P1 the launcher could open the WRONG app: a substring match scored 0.9,
    above every exact match. Now exact name wins, Dice >= 0.82 is next, and a
    tie returns `ambiguous` so the app asks "Which one?".
  - P1 call path could throw SecurityException (READ_PHONE_STATE /
    RECORD_AUDIO are now checked).
  - P2 MediaStore scan capped at 500 tracks; foreground service PendingIntent
    is null-safe; unused ANSWER_PHONE_CALLS / MANAGE_OWN_CALLS permissions
    removed from the manifest.
- Backend production: new docs/production/13-BACKEND-RUNBOOK.md with only the
  commands that work against this code (docker compose and the celery worker
  command do not exist and are now marked as such in BACKEND.md section 8).
  .env.example no longer ships AUTH_PASSWORD=vigil or the dead
  llama-3.3-70b-versatile Groq model.
- Tests: Flutter 209/209 (13 new), analyze clean; backend 154/154, ruff clean;
  release Kotlin compile BUILD SUCCESSFUL.

## Session 2027-01-02 — Android release checks
- Changed: auth, agent lifecycle, native probes, bridge serialization, Android config and APK workflow. See production/CONFORMANCE.md for the acceptance gap.
- Tests: python -m pytest -q --ignore=tests/test_e2e_live.py → 269 passed, 3 warnings; node --test wa-bridge/test/*.js → 2 passed.
- Device: not run (no SDK/device locally). Follow the PR checks for Flutter and release compilation.
- Blocked: direct Actions dispatch denied; signing and live external services unverified.
- Next: verify PR artifacts, then configure the HTTPS origin and signing secrets for a trusted build. Do not distribute legacy binaries.

## Session 2027-01-02 — voice and overlay follow-up
- Integrated upstream overlay and speech changes. Added wake phrase filtering,
  locked local allowlist, bounded recognizer recovery, seek parsing and scoped
  Facebook navigation. Native wake tests now require the phrase and an unlocked
  authenticated session; ambient speech must not execute.
- Isolated local FastAPI + Redis + SQLite: tests/test_e2e_live.py → 15 passed.
  No production accounts, hardware or provider round trips tested.
- The earlier PR build at 1109ae0e compiled debug and unsigned release APKs;
  use only the current head checks to judge later changes. No signing on PRs.

Expanded scope: named agent routing, Slack auth validation, channel status, read-only n8n/OpenClaw-compatible workflow discovery, and attended PC client handoff. Windows reverse handoff is separate in vigil-pc PR 1. No live peer, account, transaction, or spreadsheet acceptance yet. Test gates in task_plan.md.
