# 10 — Roadmap

Status: build-ready
Horizon: 24 weeks to GA, with a usable alpha at week 6.
Sequencing rule: every phase ships a working loop end to end. No phase is a pile of
half-built modules.

---

## 1. Phase overview

| Phase | Weeks | Theme | Audience |
|---|---|---|---|
| P0 | 1–2 | Foundations and doc freeze | none |
| P1 | 2–6 | Core loop + voice + read-only agent | private alpha (10) |
| P2 | 6–10 | Confirmations, payments, connectors, alerts | closed beta (50) |
| P3 | 10–16 | Exchange rails, ramp, vault, billing, dashboard | public beta (500) |
| P4 | 16–24 | Scale, compliance, marketplace, GA | GA (10k) |

### 1.1 Build status (2026-10-28)

| Area | State |
|---|---|
| Flutter app | 179/179 tests, analyze clean; release APK rebuilt and release-signed, but not installed on a device |
| Backend tests | 149 passing, including 25 connector/runtime tests |
| P0 auth/tenancy/schema | Code + tests added; Postgres/RLS round trip unverified (no Docker/Postgres) |
| Connectors | V1 runtime shipped for OpenAI, n8n, OpenClaw, GitHub, generic HTTP; manifest/OpenAPI/MCP/webhooks/polling still spec-only |
| Device capabilities | Music seek tested; screen OCR to clipboard implemented (Android 11+, on-device ML Kit); wake/mic/OCR behavior not verified on hardware |
| Exchange rails | Not started |

---

## 2. P0 — Foundations (weeks 1–2)

Goal: a deployable skeleton and a frozen spec.

Deliverables:
- Docs frozen (`docs/production/*`), ADRs accepted.
- FastAPI app skeleton with settings, logging, health, OpenAPI.
- Postgres 16 + Alembic, `schema.sql` applied via migrations.
- Redis + Celery wiring, one dummy task.
- Auth: signup, login, refresh, device pairing, tokens.
- Tenant model with RLS forced.
- CI: lint, unit, contract, integration, secret scan.
- Flutter app pointed at staging; capability registry generated.
- Release APK rebuilt and installed on the test phone.

Exit criteria:
- `alembic upgrade head` + `downgrade base` clean on empty DB.
- Signup → pair → authenticated `GET /me` passes on staging.
- RLS test with two tenants passes.
- CI green on `main`.
- One real device smoke: login, mic permission, TTS speaks.

Risks: schema churn. Mitigation: freeze `schema.sql` before writing services; changes
require a migration and a doc edit in the same PR.

---

## 3. P1 — Core loop + voice + read-only agent (weeks 2–6)

Goal: a user can connect nothing, talk to VIGIL, and get real device actions.

Deliverables:
- Message ingest pipeline (internal source + one RSS connector).
- Rules engine v1: sender/keyword/quiet hours.
- Alerts: in-app + local notification + TTS.
- Voice router: T0 deterministic, T1 rules, T2 Groq with strict schema, T3 handoff.
- 12 device capabilities wired end to end (TTS, volume, torch, battery, app launch,
  clipboard write, music, call place, contact search).
- Confirmation framework (soft/hard), screen + spoken yes.
- Agent OPAY read-only: `check_balance`, `history`.
- Settings: permissions with live state, honesty rules.
- Mic re-arm regression suite stays green.

Exit criteria:
- 10 alpha users complete 20 voice tasks each with ≥ 90% success.
- Zero wrong money actions (none exist yet, but the gate is tested).
- p95 T0 latency < 1 s on the test phone.
- Crash-free sessions ≥ 99%.

---

## 4. P2 — Payments, connectors, alert quality (weeks 6–10)

Goal: the assistant can finish real tasks and stay trustworthy.

Deliverables:
- Telegram, Gmail, Discord, RSS connectors.
- Android notification ingestion (WhatsApp, Instagram, Slack previews).
- OPAY write skills: airtime, data, bill, transfer draft, with payment confirmation.
- Payment limit and beneficiary rules.
- Connector runtime: polling, webhooks, backoff, health, OpenAPI import (draft only).
- Digest scheduling and quiet hours end to end.
- Audit log UI with redaction.
- Billing skeleton: plans, usage events, limits (no charges yet).

Exit criteria:
- 50 beta users; ≥ 40% weekly active.
- Payment flow: 20 test payments, zero without confirmation, zero PIN captured.
- Connector acceptance suite (12 tests in `07-CONNECTORS.md`) green.
- Alert precision (user-marked useful) ≥ 70%.

---

## 5. P3 — Money rails, vault, dashboard (weeks 10–16)

Goal: the differentiated product — voice-first money and verified memory.

Deliverables:
- Exchange adapter interface + one partner in sandbox, then production.
- Link flow with delegated OAuth/PKCE, KYC state, scoped tokens.
- Quote → confirm → order; order status; webhooks; reconciliation job.
- Withdrawal allowlist with 24 h delay; limits; anomaly detection.
- Fiat ramp adapter with one provider (sandbox → production).
- Memory Vault on Monad testnet: batch, leaf, anchor, verify.
- Dashboard parity with `ui-templates/vigil-terminal-app.html` for the six screens.
- Voice API (B2B) keys, scopes, usage metering.
- Push notifications (FCM) as a fallback for alerts.

Exit criteria:
- Sandbox trade round trip 50/50, reconciliation zero mismatch.
- Vault verify endpoint returns a valid proof for 1,000 leaves.
- Dashboard passes accessibility and pixel checks.
- Public beta: 500 users, < 2% error rate on voice actions.

Legal gate before production money: partner agreement, corridor review, disclosures.

---

## 6. P4 — Scale, compliance, GA (weeks 16–24)

Goal: serve millions without changing the architecture.

Deliverables:
- S2 deployment: 3 API replicas, 3 workers, PgBouncer, read replica, partitioned
  messages/events.
- Load targets from `09-TESTING.md` §9 met.
- SOC2-style controls: access reviews, change management, incident drills, vendor
  register.
- GDPR/NDPR DSAR automation, retention jobs, regional storage option.
- MCP connector GA; connector marketplace with review.
- Multi-tenant orgs, SSO (SAML/OIDC), roles.
- Mobile hardening: Play policy submission, accessibility video, data safety form.
- 24/7 on-call, runbooks, SLOs and error budgets.

Exit criteria:
- 10k devices, 99.9% monthly API availability.
- Restore drill < 1 h RTO, < 15 min RPO.
- Zero Sev1 in 30 days.
- Store review passed.

---

## 7. Workstreams and effort

| Workstream | P0 | P1 | P2 | P3 | P4 |
|---|---|---|---|---|---|
| Backend core | 1.0 | 1.0 | 1.0 | 1.0 | 1.0 |
| Voice/AI | 0.2 | 1.0 | 0.5 | 0.5 | 0.5 |
| Android | 0.5 | 1.5 | 1.5 | 1.0 | 1.0 |
| Connectors | — | 0.5 | 1.5 | 1.0 | 0.5 |
| Crypto/ramp | — | — | 0.3 | 1.5 | 0.5 |
| Dashboard | — | 0.3 | 0.5 | 1.5 | 1.0 |
| QA/security | 0.2 | 0.5 | 0.8 | 1.0 | 1.5 |
| Design | 0.3 | 0.5 | 0.5 | 0.5 | 0.5 |

Numbers are person-months per phase, not headcount. A 3–4 person team fits the
schedule; a solo builder should expect P1–P3 to take roughly twice as long, and should
cut the exchange rails from the first public release.

---

## 8. Dependency graph

```
P0 schema + auth
   └→ P1 ingest → rules → alerts
   └→ P1 voice router → capabilities
          └→ P1 confirmations
                 └→ P2 payment skills
                        └→ P3 exchange orders
                               └→ P3 ramp
   └→ P2 connector runtime → P2 first-party connectors
   └→ P3 vault (independent of voice)
   └→ P3 dashboard (needs API only)
```

Exchange rails must not start before confirmations are proven; they reuse the same
gate. Vault can run in parallel from P2.

---

## 9. Explicitly out of scope for V1

- Custody, wallets, private keys, seed phrases.
- Bank account aggregation and direct debits.
- iOS app (design later; the API is platform-neutral).
- Marketplace payouts and third-party developer revenue share.
- Full email client; Gmail is read/summarize/reply-draft only.
- WhatsApp personal automation; notification previews only.
- Call recording on devices where the OS blocks it.
- Autonomous payments without confirmation, ever.

---

## 10. Launch gates

| Gate | Requirement |
|---|---|
| Alpha | core loop, no money, crash-free ≥ 99% |
| Closed beta | payments with 100% confirmation, connector suite green |
| Public beta | legal review, exchange sandbox reconciled, store disclosures accurate |
| GA | load targets, restore drill, on-call, zero Sev1 in 30 days |

---

## 11. Post-GA metrics to watch

- Weekly active / monthly active.
- Voice task success rate by intent class.
- Wrong-action rate (target < 0.1%, money = 0).
- Alert precision and mute rate.
- Connector auth failure rate.
- Agent session completion and abandonment.
- Time to first value (first successful task).
- Support tickets per 1k users.
