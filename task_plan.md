# VIGIL Live-Readiness Plan

## Goal
Make VIGIL fully live and testable by the user with a real Telegram bot token — **no mock data**, real connector state, verified end-to-end. Then give the user the exact backend + GitHub setup and build the APK.

## Phases
1. **Audit Flutter app** for remaining mock/fake behavior + Android capabilities — find everything not live-ready.
2. **Audit backend** for real Telegram connection path + source/connector state reporting.
3. **Fix app:** connectors must reflect real backend state (no fake "connected"), live mode default, no mock fallback in demo flow.
4. **Fix backend:** ensure telegram watcher + token config actually works, sources endpoint reports truthful status.
5. **Setup docs:** backend run guide (env vars, bot token), GitHub setup, VPS quick-start.
6. **Verify:** backend boots + tests pass; flutter analyze + tests pass.
7. **Build release APK** with all fixes.

## Decisions
- Live-first: app defaults to live backend; mock only as explicit offline fallback in Settings.
- Connector "connected" state must come from backend /api/sources truthfully.

## Status
- Phase 1: complete
- Phase 2: complete
- Phase 3: complete
- Phase 4: complete
- Phase 5: complete
- Phase 6: complete (299 tests total; analyze clean)
- Phase 7: complete (APK 2026-10-27; device install pending)

## Session 2026-10-14 — mic re-arm + capabilities MVP (user: mic malfunctions after executing)
0. **Inventory what works first** (do not touch working code): method table (~50 native methods),
   re-arm paths (Dart hold/execute-timeout-20s/waitUntilSilent-8s/release; native watchdog+restart),
   suite baseline, APK-on-disk check.
1. **Mic root cause**: exact on-device symptom → trace → single hypothesis → minimal test.
2. **Fix with TDD**: failing test first, single fix, suite green, analyze clean.
3. **Capabilities audit**: all ~15 Android groups live (TTS/STT/wake/volume/music/media/torch/
   calls/clipboard/battery/launcher/settings-intents/notification-listener/reply/foreground).
4. **Connectors to truthful live** (per AGENTS.md: state from /api/sources).
5. **Handoff sync**: compare handoff-kimi3/ + MVP_AUDIT docs against code, update docs.
6. **MVP verify**: flutter analyze + full suite + release APK rebuild.
7. **duck.ai note**: Claude Haiku 4.5 (reasoning) or GPT-5 mini (reasoning) for code debug.

## Session 2026-11-03 — 15 Android capability audit + fixes + backend runbook
Goal: every one of the 15 Android capability groups must be executable, the
confirmed bugs fixed, and the backend must have a runnable production path.

Phases
1. **Inventory** — build the capability matrix (native handler → Dart adapter →
   voice route → permission → test → verdict). DONE (findings.md).
2. **Fix P0/P1** — TDD on the Dart side, compile-verified on the Kotlin side:
   - call recording never stopped (CallHandler was re-created per call)
   - `media_previous` had no voice intent
   - adapters let PlatformException escape (call/launcher/clipboard/a11y/battery)
   - `open_setting` missed the `microphone` + `notifications` kinds
   - `clipboard_write` reported success with no clipboard service
   - launcher could open the WRONG app (substring scored above exact)
   - `call_state`/recording could throw SecurityException
3. **Harden** — MediaStore scan cap, null-safe foreground PendingIntent,
   drop unused sensitive manifest permissions.
4. **Backend prod** — runnable runbook (docs/production/13-BACKEND-RUNBOOK.md),
   `.env.example` fixed (unsafe password + dead Groq model), BACKEND.md §8
   corrected (no compose file / no celery worker package exists).
5. **Verify** — full Flutter suite + analyze, backend pytest + ruff, release
   Kotlin compile, release APK rebuild + signature/hash verification.

Errors encountered
| Error | Attempt | Resolution |
|---|---|---|
| Subagent dispatch → "Insufficient balance" | 1 | audited inline instead of dispatching 4 agents |
| `Start-Process '.\gradlew.bat'` → file not found | 1 | relative path resolves against the process CWD, not -WorkingDirectory; used the absolute path |

## Session 2026-10-27 — music seek + screen OCR
1. Music seek: timestamp/minute parsing, native `music_seek`, 42 focused tests.
2. Screen OCR: explicit trigger, AccessibilityService screenshot (Android 11+),
   bundled ML Kit, clipboard-only; no upload/disk/log/TTS of content.
3. Native config: `res/xml/accessibility_service_config.xml` (`canTakeScreenshot`),
   manifest metadata, ML Kit 16.0.1.
4. Tests: Flutter 179/179, backend 149/149, analyze clean, release Kotlin compile OK.
5. APK rebuilt: 87,513,443 bytes, SHA256 `06F18068...9704`; release-signed.
6. Remaining: physical-device checks (screenshot/OCR, secure window, background mic),
   Postgres/RLS, live provider/connector calls.

## Expanded acceptance gates
- Verify per-owner connector status, named agent isolation, workflow discovery and disconnect. Require authenticated live accounts and confirmed writes before sign-off.
- Android to Windows: begin with attended visual client handoff; verify remote session, consent, launch, file retrieval, CSV and Excel workflows on owned devices before claiming remote automation.
- Windows to Android: separate vigil-pc PR for attended handoff. Verify with phone and Windows host. No unattended grants.
- Keep OPAY and P2P blocked until approved sandbox, transaction review, replay prevention and receipts are available.
