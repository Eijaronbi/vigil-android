VIGIL - PLAN, PROGRESS AND APP STATE
Updated: 2026-11-03

====================================================================
1. APP STATE (what exists and is verified right now)
====================================================================

ARTIFACTS
- Release APK: Hackathon/vigil-app/build/app/outputs/flutter-apk/app-release.apk
  Size: 87,676,655 bytes (83.6 MB)
  Built: 2026-10-30 04:06
  SHA256: 1846596E3F2E604085187EAC6C82488FB6AFCA9DD4308EEBBF04EBE8225C1D95
  Signing: release key CN=VIGIL (SHA256 969f7de7...dce8); keystore outside git
  Installed: NO - the phone was not attached for the last session
  Contents verified with aapt: label "Vigil", android:networkSecurityConfig
  -> @xml/network_security_config, IBM Plex fonts packaged.
- Canonical spec: VIGIL/docs/production/ (17 files)
  README, 00-PRD, 01-ARCHITECTURE, BACKEND, schema.sql, 02-DATA-MODEL,
  03-API-CONTRACTS, 04-VOICE-ROUTER, 05-APP-AGENT, 06-CAPABILITY-REGISTRY,
  07-CONNECTORS, 08-SECURITY-PRIVACY-COMPLIANCE, 09-TESTING, 10-ROADMAP,
  11-AI-BUILD-RULES, 12-DESIGN-REQUIREMENTS, GROQ-TEST-PROMPTS.
- Grant/demo status report: VIGIL/VIGIL_STATUS_PROTO.txt (achieved vs not working).

VERIFIED
- Flutter: 209/209 tests pass, `flutter analyze` -> No issues found.
- Backend: pytest -q -> 154 passed; `ruff check backend tests` -> All checks
  passed; `python -m compileall backend` clean.
- Android release Kotlin compile: BUILD SUCCESSFUL.
- Live backend on 127.0.0.1:8002: /healthz, /readyz, /api/health, /api/ping all
  200; admin-login works; /api/sources, /api/messages, /api/dashboard/stats 200;
  /api/chat/query returns a real AI answer written from the live messages.
- Live AI provider: Groq (qwen/qwen3.8-27b) - chat and JSON verified.
  GMI = 402 (no balance), OpenRouter = 401 (invalid key): both need user action.
- Mic busy / language-fallback fix is in the APK and covered by 6 regression
  tests. Device re-test still pending (phone not attached).
- Tests no longer touch the live database: pytest points at a throwaway SQLite
  file; live DB verified intact afterwards (24 messages, 1 user).
- Backend test suite uses in-memory SQLite + mocked HTTP; no live provider calls
  except the explicit chat smoke test above.

NEW BACKEND MODULES (additive; legacy SQLite app untouched)
- backend/core/errors.py      AppError taxonomy -> contract JSON shape
- backend/core/ids.py         RFC 9562 UUIDv7, monotonic
- backend/core/startup.py     production unsafe-default checks
- backend/auth/passwords.py   Argon2id, policy 12..1024 chars
- backend/auth/tokens.py      JWT access + opaque refresh rotation/reuse detection
- backend/auth/pairing.py     6-digit pairing codes, HMAC-hashed, 5 min, single use
- backend/db/tenant.py        tenant context + transaction-local set_config
- backend/db/session.py       Postgres engine, tenant_session()
- backend/db/schema.py        load/apply/drop docs/production/schema.sql
- backend/scripts/init_db.py  python -m backend.scripts.init_db [--drop]
- alembic.ini + backend/db/migrations/  revision 0001_initial
- backend/main.py             /healthz, /readyz, X-Request-ID, AppError handler
- backend/config.py           production env names added
- backend/requirements.txt    alembic, psycopg[binary], argon2-cffi
- .env.example                production env section (names only)

INTEGRATIONS V1 (2026-10-26)
- backend/integrations/       registry, encrypted credentials, SSRF HTTP client,
                              execution, approvals, audit, model providers
- backend/integrations/connectors/  n8n, openclaw, github, generic_http, openai
- backend/routers/integrations.py   /api/integrations/* (connect/test/execute/audit)
- backend/routers/chat.py     OpenAI provider, /api/chat/stream, dynamic tools
- backend/routers/sources.py  five connector statuses merged into /api/sources
- tests/test_integrations.py  25 tests (encryption, SSRF, approvals, connectors)
- vigil-app: catalog/wizard/icons for OpenAI/n8n/OpenClaw/GitHub; ask() + voice
  intent routes connector questions to /api/chat
- Not implemented: manifest YAML/OpenAPI/MCP, webhooks/polling scheduler, exchange
  adapters, KEK rotation, RLS on integration tables, generic_http endpoint editor

SCREEN OCR + BACKGROUND CHAIN (2026-10-27, implemented; device verification pending)
- Music seek is implemented and tested: timestamp/minute parsing, native
  music_seek(seconds), seeked/no_track/out_of_range/unsupported/error mapping.
- Screen OCR: explicit voice trigger -> AccessibilityService.takeScreenshot
  (Android 11+) -> on-device ML Kit text recognition -> clipboard. No upload, no
  image or OCR text on disk, and no screen text in TTS or logs.
- Commands: "screenshot", "copy screen text", "OCR this screen",
  "read the screen into my clipboard". Existing "read the screen" (a11y_read)
  remains unchanged.
- Errors: accessibility_off, unsupported, secure_window, empty_text, busy,
  timeout, ocr_failed, capture_failed (15 s capture/OCR timeout; 20,000-char cap).
- Native config: res/xml/accessibility_service_config.xml sets
  canTakeScreenshot="true"; the capability is declared in XML because
  AccessibilityServiceInfo.capabilities is read-only.
- Tests: 7 app-state OCR/intent tests + 3 ScreenOcrService tests. Full Flutter
  suite 179/179, analyze clean; release APK rebuilt with ML Kit (83.5 MB).
- APK static check: manifest has the accessibility service; compiled
  `res/xml` v22 config includes `canTakeScreenshot=true`; ML Kit registrars are
  packaged. This does not prove runtime capture works on a phone.
- Optional cloud vision fallback (documented, not in the copy path): GMI vision
  returned 429/402 on 2026-10-27; Groq/OpenRouter returned 401; OpenAI not
  configured. NVIDIA NIM (OpenAI-compatible, https://integrate.api.nvidia.com/v1)
  would require NVIDIA_API_KEY, a chosen vision model, explicit consent, and
  upload of a user-selected screenshot.
- Chained commands: recognizer is independent of the activity; _openApp does not
  stop it. Unit tests cover open A -> open B -> torch. Real background mic and
  Accessibility screenshot behavior still require the physical phone (no adb).

NOT VERIFIED (do not claim these work)
- Any live n8n/OpenClaw/GitHub/OpenAI connection: tests use mocked HTTP only.
- Postgres RLS / migrations against a real database: no Docker, no Postgres here.
- Device behavior of the APK: the phone was not attached for the last session, so
  the mic fix, the OCR clipboard command and always-listen are unit-tested only.
- Flutter connector screens on a real device: analyze/tests only.
- generic_http app UI: backend supports declared endpoints, app has no editor.
- In-app approval screen for connector actions: backend approvals exist, no UI.
- GMI and OpenRouter providers: 402 / 401 today - only Groq is entitled.
- Cloud vision: unavailable (no key). On-device ML Kit is the OCR path.

KNOWN GOTCHAS
- Schema path resolves Hackathon/docs/production, then ../docs/production.
  Override with VIGIL_SCHEMA_SQL.
- JWT expiry is validated against the injected clock, not PyJWT's wall clock.
- apply_schema uses the DBAPI cursor: psycopg rejects multi-statement through
  SQLAlchemy's extended protocol. Alembic 0001 is Python-driven on purpose.
- Pairing has no per-code attempt counter. The 6-digit space is protected by API
  rate limiting + a 5-minute TTL. A counter that only increments on a correct
  guess does nothing; do not re-add it.
- Python here is 3.14; production target is 3.12 (psycopg/kokoro wheels).
- Never run init_db or alembic upgrade against the live SQLite file.
- No emulator (no VT-x). Device checks need the physical phone over adb.
- `a11y_read` keeps the last accessibility text in a static field
  (`VigilAccessibilityService.lastScreenText`) for the "read the screen" feature.
  It is not part of the OCR path and is never written to disk; the cache is now
  cleared in onDestroy() so it cannot be read after the service is disabled.
- Release signing is configured from VIGIL_KEYSTORE_PATH / VIGIL_KEY_ALIAS /
  VIGIL_KEYSTORE_PASSWORD / VIGIL_KEY_PASSWORD in .env. The keystore is outside git; back it up.
- google_fonts looks for bundled fonts by the exact api filename prefix
  (<Family>-<Variant>.ttf). Renaming assets/fonts/IBMPlexMono-Regular.ttf breaks
  the lookup and the app falls back to a runtime HTTPS fetch.
- Inside `testWidgets`, `SharedPreferences.getInstance()` never completes unless
  `SharedPreferences.setMockInitialValues({})` was called first - the real
  platform channel is not served inside the fake-async zone. This hangs the
  test until the timeout; it is not an app bug.
- The app refuses cleartext HTTP for every host except localhost, 127.0.0.1,
  10.0.2.2 and the demo laptop IP (10.212.224.248). A backend on another
  address needs an entry in res/xml/network_security_config.xml, or HTTPS.
- Only ONE uvicorn instance may bind port 8002. A stale instance silently serves
  the old code and makes Telegram log "terminated by other getUpdates request".

====================================================================
2. PROGRESS (chronological, newest first)
====================================================================

2026-11-03  15 Android capability audit + fixes + backend runbook
- All 15 groups traced end to end (native -> Dart -> voice intent ->
  executor -> confirmation); matrix in findings.md, registry updated.
- Fixed: call recorder never stopped (per-call handler instance),
  media_previous had no voice intent, PlatformException escaping 9 adapters,
  open_setting missing microphone/notifications kinds, clipboard_write fake
  success, launcher opening the wrong app, call-path SecurityException,
  MediaStore scan cap, foreground-service null PendingIntent, unused
  sensitive manifest permissions.
- Backend: docs/production/13-BACKEND-RUNBOOK.md (runnable steps only);
  .env.example fixed (unsafe password, dead Groq model); BACKEND.md section 8
  corrected (no compose file / no celery worker package exists).
- Tests: Flutter 209/209, analyze clean; backend 154/154, ruff clean;
  release Kotlin compile BUILD SUCCESSFUL.

2026-11-03  Telegram 409 fix + natural seek phrasings
- The recurring "terminated by other getUpdates request" 409 was the env token
  and the admin user's stored token polling the SAME bot. Telegram allows one
  getUpdates poller per token; the second one gets killed and message delivery
  stops silently. backend/watchers/telegram_watcher.py::telegram_poll_plan()
  now plans one poller per distinct token and main.py's lifespan uses it.
  Verified live: 0 conflicts, /api/sources shows the real bot username.
- Voice seek: "forward song the 2nd minute" did not work (no ordinal parsing,
  and the gate required "to/at/from"). Now: ordinal minutes, clock positions
  and "minute 3" seek to that position; "skip forward 30 seconds" / "go back 10
  seconds" move the playhead (native `music_seek` gained a `relative` flag);
  "skip this track" still changes the track.
- Same day: phone STT often spells ordinals out ("the second minute"), so
  spelled-out ordinals before a minute are parsed as positions too, while
  "twenty seconds" stays a duration (3 new tests).
- Tests: Flutter 196/196, analyze clean; backend 154/154, ruff clean.

2026-10-30 / 2026-11-03  Mic fix, dead LLM chain, production hardening
- Mic "error_busy (permanent)" root-caused from device logcat: the plugin marks
  every error permanent; busy is transient. Dart backoff + Kotlin language
  fallback + mutual exclusion of native and manual mic + real always-listen
  state + 6 regression tests.
- LLM chain revived: Groq first (qwen/qwen3.8-27b verified), empty-content
  failover, "vigil.llm" failure logging, CORS_ORIGINS honoured, truthful
  /api/health and Telegram bot username, AUTH_PASSWORD no longer "vigil".
- Tests isolated from the live DB; ruff clean (was 20 findings).
- Android: cleartext policy for localhost/LAN only, label "Vigil", no hardcoded
  password in the APK, device.media.previous implemented, screen-text cache
  cleared on teardown, IBM Plex fonts bundled (no runtime font fetch).
- Verified: Flutter 187/187 + analyze clean; backend 149/149 + ruff clean;
  live backend smoke incl. a real /api/chat/query answer.
- APK: 87,676,655 bytes, 2026-10-30 04:06,
  SHA256 1846596E3F2E604085187EAC6C82488FB6AFCA9DD4308EEBBF04EBE8225C1D95,
  release-signed CN=VIGIL.
- Unverified: on-device behaviour (phone not attached), GMI/OpenRouter (need
  credit/key), Postgres/RLS (no DB), live n8n/OpenClaw/GitHub/OpenAI (mocked).
- VIGIL/VIGIL_STATUS_PROTO.txt rewritten: achieved vs not working.

2026-10-27  Screen OCR to clipboard + music seek
- Music seek: parser + native music_seek + state handling; 42 focused tests.
- Screen OCR: explicit "screenshot" voice intent, AccessibilityService capture,
  on-device ML Kit OCR, clipboard write; content never logged/spoken/uploaded.
- Android 11+ only; secure windows surface secure_window; ML Kit bundled.
- Docs/plans updated: screen OCR plan, production docs 04/06/07/08/09/10/12,
  BACKEND, this file, progress.md.
- Tests: Flutter 179 passed; backend 149 passed; analyze clean; Kotlin release
  compile successful.
- APK rebuilt: 87,513,443 bytes, SHA256 06F18068...9704; release-signed, not installed (no adb).
- Unverified: real screenshot/OCR, secure-window behavior, background mic chain.

2026-10-26  Connector V1 (OpenAI, n8n, OpenClaw, GitHub, generic HTTP)
- Added backend integration framework: registry, Fernet credentials, SSRF HTTP,
  executor, approvals, audit, rate limit, OpenAI provider.
- Added routers: /api/integrations/*; chat dynamic tools + /api/chat/stream.
- Fixed full-suite isolation: integration tests now scope the DB dependency override.
- Tests: pytest 149 passed (25 new); Flutter 165 passed; analyze clean.
- Flutter: catalog/wizard/icons + n8n connect payload + ask()/voice routing.
- Docs updated: 03, 07, 08, 09, 10, BACKEND, README, this file, progress.md.
- Unverified: live provider calls, Postgres RLS, device install/voice behavior.

2026-10-21  P0 backend foundation
- Docs set completed and checked for placeholders/contradictions.
- Core auth/tenancy/schema modules added (48 new tests).
- /healthz, /readyz, request IDs, AppError handler wired into the legacy app.
- Release APK rebuilt after the interrupted build.

2026-10-14  Mic re-arm fix
- Root cause: plugin stop()/listen() could hang, stranding the mic while the UI
  showed listening.
- Fix: SpeechPlugin seam + 3s bounded awaits + restart on failed start.
- Regression test: "mic re-arms even when the plugin stop() hangs".
- 162/162 green, analyze clean.

Before 2026-10-14
- Live-readiness pass: truthful connector state, backend watchers, extension
  WhatsApp capture, wake-word wiring.
- Baseline at that time: pytest 66, flutter test 85 (later grew to 162).

====================================================================
3. PLAN (ordered; each step keeps the app runnable)
====================================================================

P0 - finish foundations
1. Provision Postgres 16 (local service or CI container).
2. Run: alembic upgrade head; alembic downgrade base; confirm clean round trip.
3. Add two-tenant RLS integration test for every scoped table (zero cross-reads).
4. Add SQL stores: refresh tokens, pairing codes, devices, sessions.
5. Add /api/v2 auth: signup, login, refresh, pairing-code, pair, logout.
6. Add tenancy dependency + audit middleware; keep /api as compatibility shim.
7. Exit: signup -> pair -> authenticated /me on staging; CI green.

P1 - core loop + voice + read-only agent
8. Ingest pipeline on the new schema + one RSS connector.
9. Rules v1 + alerts (in-app, local notification, TTS) with quiet hours.
10. Voice router T0/T1 deterministic, T2 Groq tool calling, T3 handoff.
11. 12 device capabilities end to end; confirmation framework (soft/hard).
12. OPAY read-only skills: check_balance, history.
13. Exit: 10 alpha users, >=90% voice success, zero money actions.

P2 - payments, connectors, alert quality
14. Telegram, Gmail, Discord, RSS connectors + notification ingestion.
15. OPAY write skills (airtime, data, bill, transfer draft) with payment gate.
16. Connector runtime: polling, webhooks, backoff, OpenAPI import.
17. Exit: 50 beta users, 20 test payments with zero skipped confirmations.

P3 - money rails, vault, dashboard
18. Partner exchange link (OAuth/PKCE), quote -> confirm -> order, reconciliation.
19. Fiat ramp adapter; withdrawal allowlist + 24h delay.
20. Memory Vault on Monad testnet; dashboard parity with the HTML reference.
21. Exit: sandbox round trip reconciled, 500 public beta users.

P4 - scale and GA
22. S2 deployment (3 API, 3 workers, PgBouncer, replica, partitions).
23. Load targets, compliance automation, SSO, marketplace, on-call.
24. Exit: 10k devices, 99.9% availability, zero Sev1 in 30 days.

IMMEDIATE NEXT COMMAND
  alembic upgrade head   # only after DATABASE_URL points at Postgres
