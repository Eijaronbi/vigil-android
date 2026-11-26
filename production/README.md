# VIGIL Production Doc Set

Status: **approved direction, build-ready specification**
Owner: HP / Airnomics
Last updated: 2026-10-28
Audience: the human owner, coding agents (Claude/GPT/Groq-driven), reviewers, and future contributors.

This folder is the single source of truth for what VIGIL must become. It replaces
conflicting claims in `handoff-kimi3/01-06` (2026-08-07 snapshots) and
`MVP_AUDIT_HANDOFF.txt` (2026-08-20). When this folder and an older document
disagree, this folder wins. When this folder and the code disagree, the code is
wrong until proven otherwise.

## Current build status (2026-10-27)

- Flutter: **179/179 tests**, `flutter analyze` clean.
- Backend: **149 tests passing**, including 25 connector/runtime tests.
- Music seek and screen OCR-to-clipboard are implemented. OCR is explicit-trigger,
  on-device ML Kit, Android 11+, clipboard-only; no upload, disk write, logging, or
  TTS of screen text. Secure windows return `secure_window`.
- Connectors shipped as a V1 subset: OpenAI, n8n, OpenClaw, GitHub, generic HTTP,
  with encrypted credentials, SSRF guard, per-request approvals, audit and rate
  limits. Manifest YAML, OpenAPI import, MCP, webhooks, polling and exchange rails
  are still spec-only. See `07-CONNECTORS.md` 1.1.
- P0 auth/tenancy/schema code exists; Postgres migrations/RLS are **unverified** here
  (no Docker/Postgres). The 83.5 MB release APK is built (2026-10-28) and
  **release-signed (CN=VIGIL), but not installed or tested on a physical device**.
  Do not claim device behavior as working.

## Read order

| # | File | What it decides |
|---|------|-----------------|
| 00 | `00-PRD.md` | Problem, users, scope, feature requirements, metrics, risks |
| 01 | `01-ARCHITECTURE.md` | System boundaries, data flows, deployment, scale, failure modes |
| 02 | `BACKEND.md` | Backend module layout, runtime, migrations, jobs, config, CI/CD |
| 03 | `02-DATA-MODEL.md` + `schema.sql` | Postgres schema, tenancy, RLS, retention, indexes |
| 04 | `03-API-CONTRACTS.md` | REST, WebSocket, webhooks, tool-call schema, error taxonomy |
| 05 | `04-VOICE-ROUTER.md` | Four-tier routing, Groq tool calling, contact resolution, re-arm |
| 06 | `05-APP-AGENT.md` | OPAY + generic closed-app agent, observation, skills, safety gates |
| 07 | `06-CAPABILITY-REGISTRY.md` | Every Android capability, permission, timeout, confirmation class |
| 08 | `07-CONNECTORS.md` | Any API endpoint as a connector; crypto on/off-ramp adapters |
| 09 | `08-SECURITY-PRIVACY-COMPLIANCE.md` | Threat model, secrets, PII, payments, Play/Android policy |
| 10 | `09-TESTING.md` | Test pyramid, device matrix, agent replay, release gates |
| 11 | `10-ROADMAP.md` | Phases, exit criteria, workstreams, launch gates |
| 12 | `11-AI-BUILD-RULES.md` | Non-negotiable rules for AI agents building this |
| 13 | `12-DESIGN-REQUIREMENTS.md` | Screens, states, terminal design language, a11y, confirmation UX |
| 14 | `GROQ-TEST-PROMPTS.md` | Golden utterances + harness for testing the router on Groq |

## What VIGIL is, in one paragraph

VIGIL is the attention and action layer for the phone. It watches every channel
the user cares about, ranks each message by importance, speaks what matters, and
executes the next step inside real apps by voice. It works on the device for
private data and closed apps, and in the cloud for connectors, history and scale.
Anything that moves money stops at a human confirmation gate; the agent never
handles a PIN. Every automated action is auditable, and important records can be
attested on-chain without exposing content.

## Three product surfaces, one platform

1. **VIGIL Personal (Android)** — the voice-first companion. Notification
   listening, on-device capabilities, OPAY/closed-app agent, offline TTS.
2. **VIGIL Business (dashboard + API)** — multi-tenant monitoring, classification,
   auto-reply, digests, connectors, per-user credentials.
3. **VIGIL Connect (connector platform + crypto rails)** — turn any HTTP/OpenAPI
   endpoint into a connector; on-ramp/off-ramp through licensed providers with
   no custody.

## Non-negotiables

- Truthfulness: no fake "connected", "ready", "sent" or metrics. Unknown is shown
  as unknown.
- Consent: no money movement, message send, or destructive action without the
  confirmation policy in `06-CAPABILITY-REGISTRY.md`.
- Privacy: screenshots are opt-in and ephemeral; PIN/payment credential fields are
  never read, stored or transmitted.
- Determinism: the LLM proposes validated tool calls. It never executes directly.
- Bounded waits: every network, plugin and agent step has a timeout and a retry
  or fail-closed path.
- One capability registry: Dart, Kotlin, backend tools and docs are generated from
  or checked against the same list.

## How to use this with an AI builder

1. Give the agent `11-AI-BUILD-RULES.md` and the one doc for the area it touches.
2. Require it to quote the requirement ID in the commit or PR.
3. Reject any change that adds a fake state, an unbounded await, a second source of
   truth for capability names, or a secret outside `.env`.
4. Run the gates in `09-TESTING.md` before accepting work.

## Change control

- A change to a requirement ID, tool name, table or endpoint requires updating this
  folder in the same commit.
- `schema.sql` is the canonical first migration. Later changes ship as numbered
  migrations; `schema.sql` is regenerated, never hand-edited out of sync.
- Architecture decisions are recorded as short ADRs at the bottom of
  `01-ARCHITECTURE.md`. Do not silently reverse one.
