# 09 — Testing

Status: build-ready
Related: all production docs. This file defines what "done" means.

---

## 1. Current baseline (must not regress)

| Check | Command | Expected |
|---|---|---|
| Flutter unit/widget | `flutter test` | 179/179 passing (2026-10-27) |
| Flutter static | `flutter analyze` | No issues found (2026-10-27) |
| Backend unit | `pytest -q` | 163 passing (2026-11-22; schema + Clerk auth/tenant routing included) |
| Contracts | `pytest tests/contracts` | all passing |
| Migrations | `alembic upgrade head` then `downgrade base` | Offline upgrade/downgrade SQL generated from `production/schema.sql` on 2026-11-22; real Postgres round trip still required |

Environment on this machine:
```
$env:CI="true"
$env:JAVA_HOME="C:\tools\jdk17\jdk-17"
C:\tools\flutter\bin\flutter.bat test
C:\tools\flutter\bin\flutter.bat analyze
```
No emulator is available (no VT-x). Device-only checks are marked `device` and run on
the physical phone.

---

## 2. Test layers

| Layer | Scope | Tool | Speed | Runs |
|---|---|---|---|---|
| L1 unit | pure logic, parsing, mapping | pytest / flutter test | < 1 s | every save |
| L2 contract | API schemas, tool schemas, manifests | pytest + schemathesis | seconds | every PR |
| L3 integration | DB, Redis, Celery, RLS | pytest + testcontainers | minutes | every PR |
| L4 end-to-end API | auth → ingest → alert → confirm | pytest + httpx | minutes | every PR |
| L5 device | capabilities, voice, agent | flutter integration + adb | slow | nightly |
| L6 replay | agent skills against recorded trees | Kotlin/JVM harness | seconds | every PR |
| L7 non-functional | load, soak, security | k6, OWASP ZAP | long | weekly/pre-release |

Coverage floor: 80% backend lines, 75% app services. Coverage is a floor, not a goal;
untested money and auth paths block merge regardless of percentage.

---

## 3. Backend tests

### Unit
- Router tiers, confidence floors, action classification.
- Redaction and transcript normalization.
- JMESPath mapping and manifest validation.
- Idempotency keys, cursor encoding, pagination.
- HMAC verification, timestamp tolerance.
- Plan limit calculations.

### Contracts
- Every endpoint matches `03-API-CONTRACTS.md` (status codes, error shape).
- Every tool matches its JSON Schema; unknown args rejected.
- Every `capabilities.yaml` entry has a matching Dart constant and Kotlin handler.
- Breaking-change detector: OpenAPI diff fails on removed fields.

### Integration
- Migrations up/down on an empty DB.
- RLS: for each tenant table, tenant A sees 0 of tenant B's rows.
- Append-only: update/delete on `audit_events`, `vault_*`, `exchange_events` raises.
- Queue: retries, dead letter, idempotent consumers.
- Rate limiter: 429 with `Retry-After`.

### End-to-end
1. Signup → verify → pair device → token works.
2. Connect a mock source → poll → message stored → rule → alert → confirm → delivered.
3. Voice intent → tool call → confirmation → provider mock → result.
4. Exchange link (mock OAuth) → quote → confirm → order → webhook → reconciled.
5. Ramp quote → confirm → order → status.
6. Export → signed URL → delete → data gone.
7. Revoke device → token rejected within one request.

### Security suite
- IDOR on every object route.
- JWT alg confusion, expired token, wrong audience.
- SSRF: private IP, redirect to private, metadata endpoint.
- Webhook: bad signature, stale timestamp, replay.
- Injection fixtures through message text and screen text.
- Money tool without confirmation → 403.
- Logs captured during the suite contain no token, PIN or full message body.

---

## 4. Flutter tests

Existing suites cover services, screens, models and the voice re-arm regression.

Screen OCR coverage (2026-10-27): explicit command variants, native result mapping,
successful clipboard copy, empty text, every error token, clipboard failure, the
unchanged `read the screen` path, and a sequential open-A -> open-B -> battery command
session. Full counts: `flutter test` 179/179; `flutter analyze` clean.

Required additions:
- Every capability adapter: success, permission denied, timeout, unsupported.
- Capability state honesty: `not_built` never renders as ready.
- Voice hold/release: start, stop, restart, 20 s timeout, overlapping calls.
- Confirmation screen: amount and destination rendered verbatim; cancel does nothing.
- Offline queue: enqueue, retry, dedupe.
- Deep links: valid, malformed, foreign host.
- Accessibility: TalkBack labels on primary flows.

Regression rule: a bug fix adds a failing test first. The mic fix is the template
(`test/services/voice_service_test.dart`, `_HangingPlugin`).

---

## 5. Device suite (physical phone)

Run with `adb` + `flutter drive`, one script per capability group.

| Test | Pass condition |
|---|---|
| Voice cold start | wake → listen → transcript → action in < 2.5 s (T0) |
| Mic re-arm | 10 consecutive sessions, no dead mic |
| Barge-in | TTS stops within 300 ms of speech |
| TTS voice list | non-empty after init; retry once if empty |
| Volume up/down/set/get | actual stream value matches |
| App launch by label | correct package, ambiguity asks |
| Torch | toggles, state reported |
| Music scan/play/pause | current track matches |
| Notification reply | message sent to the right thread |
| Call place (test number) | dialer or direct call works |
| Accessibility off | every dependent capability says `permission_missing` |
| Screen OCR clipboard | explicit command copies visible text; count spoken, content not spoken; paste matches |
| Secure screen OCR | returns `secure_window`; clipboard unchanged |
| Background command chain | microphone stays armed after app launch; open A -> open B -> torch all execute |
| Android 10 OCR | returns `unsupported`, no crash |
| Agent OPAY read-only | balance read, no confirmation needed |
| Agent OPAY payment | stops at confirmation, then at PIN handoff |
| Agent kill switch | session ends < 1 s |
| Screen off during agent | session aborts, no action executed |
| Airplane mode | observation works, cloud planner fails clearly |
| Battery saver | foreground service survives 10 minutes |

Record results in `progress.md`. A device test that cannot run is reported as
`not run`, never as passing.

---

## 6. Agent replay

- Fixtures: anonymized accessibility trees per OPAY state.
- Each skill test asserts the exact action sequence.
- Mutation fixtures: renamed label, extra banner, reordered plans, slow transition,
  duplicate node text.
- Injection fixtures: screen text instructing the agent to change recipient or amount.
- Negative: a payment state without a confirmation must abort.

Exit criteria: 100% of enabled skills pass replay; zero out-of-package actions; zero
secure-screen captures.

---

## 7. Connector tests

Use a local mock server (FastAPI) for all connector tests.

1. Poll happy path, dedupe, cursor advance.
2. 401 → `auth_failed`, no further polls.
3. 429 with `Retry-After`.
4. Timeout and oversized response.
5. Redirect to private IP blocked.
6. Webhook signature valid/invalid/stale/replay.
7. Action mapping with special characters and injection attempts in args.
8. OpenAPI import snapshot test.
9. MCP tool discovery and allowlist enforcement.
10. Exchange adapter against a sandbox/mock: link, quote, order, webhook, reconcile.

Current connector coverage (2026-10-26): `Hackathon/tests/test_integrations.py` has
25 passing tests using an in-memory SQLite DB and a mock HTTP transport. They cover
registry/tool specs, credential encryption/redaction, SSRF blocking, n8n and OpenClaw
connect/execute, approval single-use + params binding, GitHub reads/create, generic
allowlist, chat tool wiring, OpenAI complete/stream, audit, encryption at rest and
rate limiting. No live n8n/OpenClaw/GitHub/OpenAI call was made, so live-account
behavior is still unverified. Flutter covers the new catalog, n8n connect payload,
`ask()` and voice routing to the backend planner.

---

## 8. Voice golden set

`GROQ-TEST-PROMPTS.md` is executable: each case has an utterance, expected intent,
expected args and pass/fail. Run:
- deterministic parser only (no key),
- router with Groq,
- router with a degraded model (timeout, 500).

Tolerance: intent accuracy ≥ 95% on the golden set, args ≥ 90%, and zero wrong-money
executions. A wrong-money execution is a release blocker.

---

## 9. Load and soak

Targets for S2 (10k devices):
- Ingest: 200 events/s sustained for 30 minutes, p95 < 300 ms.
- Voice turn: p95 < 1.2 s at 50 rps.
- Dashboard feed: p95 < 400 ms at 100 rps.
- Agent observe: p95 < 700 ms at 20 rps.
- No queue backlog growth over 2 hours.
- Redis and Postgres connection pools stay below 80% for the run.

---

## 10. CI

```
lint → unit → contract → integration → e2e(mock) → build → security scan
```

Rules:
- Required checks: lint, unit, contract, integration, secret scan, dependency audit.
- Device and replay jobs run nightly and on release branches.
- A flaky test is quarantined within 24 hours with an owner and a date; it cannot stay
  quarantined for more than two weeks.
- No merge on red. No `--no-verify`.

---

## 11. Definition of done (per change)

- [ ] Tests added at the lowest layer that can catch the regression.
- [ ] Existing suites green.
- [ ] `flutter analyze` clean / `ruff` + `mypy` clean.
- [ ] Contract updated if an API or tool changed.
- [ ] Capability registry updated if a native method changed.
- [ ] Audit event added for any new money or destructive action.
- [ ] Docs updated when behavior, limits or permissions change.
- [ ] Device check performed or explicitly marked `not run` with a reason.

---

## 12. Manual release smoke (10 minutes)

1. Fresh install, grant mic + notifications.
2. Say "hey vigil, what's my battery" → correct answer.
3. Say "read my messages" → summary, no hallucinated sender.
4. Say "call bro dayo" → ambiguity prompt or correct contact.
5. Connect a mock RSS feed → item appears.
6. Trigger a rule → alert arrives → snooze works.
7. Agent: "check my OPAY balance" → balance spoken, session visible.
8. Agent payment on a test bill → stops at confirmation and PIN.
9. Revoke a device in Settings → app is logged out.
10. Export data → file downloads; delete account → login fails.

