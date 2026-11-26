# 01 — Architecture

Status: build-ready
Date: 2026-10-21
Related: `BACKEND.md`, `02-DATA-MODEL.md`, `03-API-CONTRACTS.md`

---

## 1. Principles

1. **On-device execution, cloud coordination.** Private content and closed-app
   control stay on the phone. The cloud stores what the user connects, coordinates
   connectors and provides history.
2. **Modular monolith first.** One deployable API with hard module boundaries and
   explicit interfaces. Split services only when a measured bottleneck demands it.
3. **Event-driven at the edges, synchronous where the user waits.** Ingest and
   classification are queued; voice routing and confirmations are synchronous with
   tight timeouts.
4. **One source of truth per concern.** Capability registry, connector manifest,
   tool schema and Postgres schema are each canonical in exactly one place.
5. **Fail closed on money and permissions; fail open on convenience.**
6. **Everything bounded.** Timeouts, retries, budgets, rate limits, queue depths.

---

## 2. System context

```
                         ┌──────────────────────────────┐
                         │  User (voice, screen, taps)  │
                         └──────────────┬───────────────┘
                                        │
                 ┌──────────────────────▼───────────────────────┐
                 │        VIGIL Android app (Flutter)           │
                 │  voice UI · confirmation overlay · feed      │
                 │  Kotlin: STT/TTS · capabilities · agent      │
                 └───────┬───────────────────────────┬──────────┘
                         │ HTTPS/WSS                 │ Accessibility,
                         │ device token              │ notifications,
                         │                           │ media, calls
                 ┌───────▼───────────────┐   ┌───────▼─────────────────┐
                 │   VIGIL Cloud API     │   │  Other apps on device   │
                 │  FastAPI modular      │   │  WhatsApp, OPAY, bank,  │
                 │  monolith             │   │  music, phone           │
                 └──┬────┬────┬────┬─────┘   └─────────────────────────┘
                    │    │    │    │
        ┌───────────┘    │    │    └──────────────┐
        │                │    │                   │
┌───────▼──────┐ ┌───────▼────┐ ┌───▼─────────┐ ┌─▼──────────────┐
│ Postgres     │ │ Redis      │ │ Object      │ │ External       │
│ (RLS)        │ │ queues,    │ │ storage     │ │ providers      │
│              │ │ pub/sub,   │ │ (opt-in     │ │ Groq, Telegram,│
│              │ │ rate limits│ │  artifacts) │ │ Meta, Gmail,   │
│              │ │            │ │             │ │ Jina, crypto   │
└──────────────┘ └────────────┘ └─────────────┘ └────────────────┘
```

Trust boundaries:
- **Device boundary:** OS permissions and the user's screen. The backend cannot
  reach the accessibility service.
- **Tenant boundary:** enforced by Postgres RLS plus application checks.
- **Provider boundary:** every external payload is untrusted; webhooks are verified.
- **Model boundary:** LLM output is untrusted input to a validator, never code.

---

## 3. Containers

### 3.1 Android app

```
lib/
  app/            routing, shell, theme
  features/       dashboard, connectors, alerts, messages, voice, settings, agent
  domain/         entities, use cases, router contracts, capability contracts
  platform/       MethodChannel adapters (voice, tts, capabilities, agent)
  data/           api client, local cache, settings store
android/.../
  VigilVoicePlugin.kt            STT/TTS/volume/media/foreground/notification bridge
  VigilAccessibilityService.kt   read tree + perform actions (session-gated)
  VigilNotificationListener.kt   notification ingest + RemoteInput reply
  AgentExecutor.kt               observation/action loop, redaction, gating
  CallHandler.kt, VigilVolume.kt, VigilMusic.kt
```

Rules:
- Dart never invokes an unknown method name string; capability IDs come from the
  generated registry.
- Kotlin never decides policy. It executes a typed action plus a session token and
  returns a typed result.
- The agent executor refuses actions when no active, confirmed session exists.

### 3.2 Backend modules (one deployable)

| Module | Owns | Depends on |
|---|---|---|
| `core` | config, logging, errors, time, ids | — |
| `auth` | users, sessions, devices, API keys, bootstrap | core, db |
| `tenancy` | orgs, memberships, roles, RLS context | core, db |
| `connectors` | definitions, instances, credentials, health, manifests | core, db, secrets, queue |
| `ingest` | webhooks, polling scheduler, raw events, dedupe | connectors, queue, db |
| `messages` | groups, messages, search, digests | ingest, db |
| `classifier` | rules, LLM scoring, explainability | messages, llm |
| `alerts` | thresholds, quiet hours, dispatch, TTS text | messages, devices |
| `voice` | transcript normalization, routing tiers, tool validation | capabilities, llm, agent |
| `agent` | sessions, observations, skills, planning, confirmations | llm, capabilities, audit |
| `ramp` | crypto providers, quotes, orders, webhooks, limits | connectors, audit |
| `vault` | merkle batches, attestation | messages, chain |
| `billing` | plans, entitlements, usage | tenancy, db |
| `audit` | append-only events, export | core, db |
| `workers` | scheduler, connector jobs, classification jobs, digests | all domain modules |

Dependency rule: domain modules import `core`, `db` and *interfaces* of other
modules. No circular imports. Routers are thin adapters over module services.

### 3.3 Stores

- **Postgres 16:** system of record, RLS, JSONB for manifests and observations.
- **Redis 7:** queue, pub/sub for WebSocket fan-out, rate limits, idempotency cache,
  short-lived voice sessions.
- **Object storage (S3-compatible):** opt-in agent artifacts and exports, encrypted,
  short retention.
- **No SQLite in production.** Local backend dev may use Postgres in Docker.

---

## 4. Key flows

### 4.1 Message ingest → alert

```
provider webhook/poll
  → verify signature / auth
  → resolve connector instance (tenant, user)
  → idempotent insert connector_event
  → enqueue classify
  → rules pass (fast)
  → LLM pass only if ambiguous
  → insert message + score
  → threshold check + quiet hours
  → insert alert
  → enqueue dispatch
      → push (FCM) to devices
      → WebSocket fan-out (dashboard)
      → device pulls pending / receives push and speaks via TTS
  → audit
```

Target p95 ingest→device alert: <3 s. Classification must never block ingest.

### 4.2 Voice command

```
mic (manual or wake)
  → on-device STT + transcript gate (echo, dedupe)
  → normalize
  → T0 grammar (local, offline)
  → T1 alias/contact match (local)
  → T2 Groq tool call (cloud, 1.2 s budget)  ── fail → T0/T1 disambiguation
  → schema validation + policy (confirmation class)
  → execute on device (capability) OR open agent session (T3)
  → speak result (TTS)
  → re-arm mic (bounded)
```

The backend only sees the text and tool metadata the user allows; raw audio is not
uploaded in V1.

### 4.3 Closed-app agent

```
user: "buy 1GB data on OPAY"
  → router selects agent.start(app=opay, goal=buy_data, slots={plan:1GB})
  → device checks accessibility permission + battery + session budget
  → observation (tree, redacted) ── no match → OCR ── no match → vision (opt-in)
  → skill state machine / Groq planner returns {action, args}
  → executor validates action + policy
  → action via accessibility
  → verify postcondition
  → repeat until done | confirmation required | budget exhausted
  → user confirms payment on screen
  → result + audit
```

### 4.4 Exchange link and voice trading

```
user: "link my exchange"
  → app opens the partner OAuth 2.0 + PKCE flow (or partner link page)
  → user logs in and completes KYC at the exchange
  → exchange returns a scoped delegated token (read, trade, optional withdraw)
  → backend encrypts the token, stores customer ref + kyc_status
  → device shows "linked, KYC approved"

user: "sell 50 dollars of bitcoin"
  → T2 tool: exchange.quote(side=sell, asset=BTC, notional=50 USD)
  → backend calls the partner quote endpoint
  → confirmation card: asset, amount, price, fee, destination
  → user confirms
  → backend submits with a client_order_id (idempotent)
  → partner webhook/poll → status transitions
  → device speaks the fill + audit entry

withdrawal:
  → destination must be allowlisted
  → a new address needs enhanced confirmation and a 24-hour delay
  → exchange 2FA is completed by the user in the partner app when required
```

If the partner app has no API for a screen, the closed-app agent navigates the UI with
the same confirmation gates. VIGIL never holds funds, private keys, passwords or 2FA
secrets, and never signs a transaction on the user's behalf.

---

## 5. Deployment

### 5.1 Local / V1

- One API container + one worker container + Postgres + Redis (Docker Compose).
- Android app points at a LAN or tunnel URL.
- Backend on `:8002` for continuity with the current app.
- Fly.io or a VPS behind Caddy/nginx with TLS.

### 5.2 Scale path

| Stage | Users | Changes |
|---|---|---|
| S0 personal | 1–100 | Single API, single worker, one Postgres |
| S1 early | 1k–10k | 2+ API replicas, 2 workers, Redis, read replica |
| S2 growth | 10k–100k | Partition `messages` by month, per-connector queues, autoscaling workers, CDN for dashboard |
| S3 millions | 1M+ | Shard by tenant hash, dedicated ingest tier, Kafka/NATS if Redis queue saturates, separate classification workers, regional read replicas |

The API stays stateless. Sticky sessions are not required. WebSocket fan-out uses
Redis pub/sub; at S2+ move to a dedicated gateway.

---

## 6. Failure modes and degradation

| Failure | Behavior |
|---|---|
| Groq down / no key | T2 falls back to T0/T1 + one clarifying question; never blocks T0 |
| Postgres unavailable | API returns 503 with retry-after; device queues outbound actions locally |
| Redis unavailable | Ingest falls back to synchronous classification with backpressure; alerts delayed, never dropped silently |
| Provider webhook replayed | Idempotency key rejects; audit records the attempt |
| Android kills the service | Device shows "voice paused"; on reopen restores state; no fake listening |
| STT plugin hangs | 3 s bounded await; re-arm retry; UI shows the failure |
| Accessibility tree empty | OCR fallback; then fail closed with a human-readable reason |
| Agent step fails 3x | Abort session, preserve audit, tell the user exactly where it stopped |
| Crypto provider timeout | Order stays `pending`; reconciliation job resolves; user sees pending, never a fake success |

---

## 7. Observability

- Structured JSON logs with `request_id`, `tenant_id`, `device_id`, `tool`, `tier`,
  `latency_ms`, `outcome`. Never log message text, credentials, PINs or addresses.
- Metrics: ingest rate, classify latency, alert latency, tool success by tier,
  confirmation rate, agent step count, provider error rate, queue depth, LLM tokens.
- Traces: OpenTelemetry across API → queue → worker → provider.
- Alerts: error budget burn, queue backlog, webhook failure rate, provider auth
  failures, money-movement anomaly (any payment without confirmation is a page).
- Audit export: per tenant, JSONL, signed.

---

## 8. Architecture decision records

**ADR-001 — Modular monolith, not microservices.**
Context: one small team, uncertain boundaries.
Decision: single FastAPI deployable with enforced module interfaces.
Consequences: simpler deploys and transactions; requires discipline to avoid a
tangled import graph. Revisit at S2 if a module needs independent scaling.

**ADR-002 — On-device accessibility execution.**
Context: closed apps have no APIs; cloud cannot drive a phone.
Decision: the device observes and acts; cloud only plans and validates.
Consequences: works offline and avoids streaming screens; requires a robust skill
format and on-device policy enforcement.

**ADR-003 — LLM as a proposer, never an executor.**
Decision: every model output is validated against a JSON Schema and a policy table
before execution.
Consequences: slightly more code; eliminates a class of prompt-injection failures.

**ADR-004 — Partner exchanges with delegated, scoped access.**
Decision: link once through the partner's OAuth/consent flow, let the exchange perform
KYC, and store an encrypted trade-scoped token. No custody, no passwords, no signing.
Consequences: trading works through official rails; coverage depends on partner API
scope; withdrawals need an allowlist and a delay; UI automation is the fallback, not
the default.

**ADR-005 — Postgres RLS plus application scoping.**
Decision: defense in depth; every request sets `app.tenant_id`.
Consequences: a missed `WHERE` cannot leak rows; RLS policies must be tested.

**ADR-006 — Bounded plugin awaits.**
Context: `speech_to_text` futures can hang on some devices.
Decision: every plugin call has a 3 s timeout and a recovery path.
Consequences: slightly slower worst case; the mic never strands.

**ADR-007 — Groq behind an LLM gateway interface.**
Decision: no vendor SDK calls in domain code; the gateway normalizes tool calls.
Consequences: provider swap is one adapter; tests use a fake gateway.

**ADR-008 — Manifest-driven connectors.**
Decision: connectors are declarative manifests plus a fixed runtime, not per-connector
Python files.
Consequences: users can connect arbitrary APIs without a deploy; transforms are
restricted to JMESPath to avoid arbitrary code execution.
