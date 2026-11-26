# 08 — Security, Privacy and Compliance

Status: build-ready
Scope: cloud, Android app, connectors, agent, crypto rails.

---

## 1. Assets

| Asset | Sensitivity | Store |
|---|---|---|
| Message content | high | Postgres, encrypted at rest |
| Connector credentials | critical | envelope-encrypted, KMS |
| Exchange delegated tokens | critical | envelope-encrypted |
| User password hash | critical | Argon2id |
| Voice transcripts | high | Postgres, retention setting |
| Screen observations | high | redacted JSON, 30 days |
| Screenshots | critical | opt-in, encrypted, 24 h |
| Payment confirmations | high | Postgres, append-only audit |
| PIN / OTP / seed / private key | forbidden | never collected |
| Vault signing key | critical | worker secret store only |

---

## 2. Trust boundaries

1. **Device OS** — permissions gate every capability. Rooted devices are out of scope
   for guarantees but must not crash or leak.
2. **Device ↔ cloud** — TLS 1.2+, device-scoped token, certificate validation.
3. **Tenant ↔ tenant** — RLS plus application checks.
4. **VIGIL ↔ provider** — signed webhooks, verified TLS, scoped credentials.
5. **Model** — output is untrusted data validated against a fixed schema.

---

## 3. Threat model and mitigations

| Threat | Vector | Mitigation |
|---|---|---|
| Account takeover | credential stuffing | Argon2id, rate limits, lockout, device pairing, refresh rotation |
| Token theft | device compromise | short-lived access tokens, encrypted refresh, remote revoke |
| Cross-tenant read | missed filter or IDOR | RLS forced, tenant context per transaction, contract tests |
| Secret exfiltration | logs, error traces, API echo | secret redaction, no payload logging, envelope encryption |
| SSRF | custom connector URL | egress allowlist, private-range block, redirect re-check |
| Webhook forgery | fake provider event | HMAC + timestamp + replay cache |
| Prompt injection | message or screen text | fixed tool schema, screen text labeled untrusted, confirmation gates |
| Agent misuse | malicious app UI | package scope, action schema, secure-screen stop, step budget |
| Payment fraud | stolen device / social engineering | confirmation, PIN at partner, limits, allowlist delay, anomaly alerts |
| Crypto address swap | clipboard malware | address shown in full, checksum validation, allowlist, new-address delay |
| Data loss | DB failure | PITR, daily dumps, restore drills |
| DoS | ingest flood / LLM abuse | per-connector and per-tenant rate limits, queues, token budgets |
| Insider access | operator query | least privilege, audit of admin actions, no production content in logs |

---

## 4. Authentication and sessions

- Passwords: Argon2id (memory 64 MB, iterations 3, parallelism 4), minimum 12 chars,
  breached-password check.
- Access token: JWT, 15 minutes, audience `vigil-api`, includes `user_id`, `tenant_id`,
  `role`, `device_id?`.
- Refresh token: opaque, 30 days, rotated on every use, family reuse detection revokes
  the family.
- Device pairing: 6-digit code, 5-minute TTL, single use, bound to device public key.
- Device token: opaque, 30 days, scopes `voice`, `feed`, `agent`; revoked on device
  revoke.
- Admin bootstrap: only when no owner exists; requires `AUTH_PASSWORD` from env.
- Login rate limit: 5 failures per account per 15 minutes, then 15-minute lock; IP
  limit separately.

---

## 5. Secrets

- Envelope encryption: per-record data key wrapped by `SECRETS_KEK` from the platform
  secret store (KMS/HSM where available).
- `key_version` stored with each ciphertext; rotation re-wraps without downtime.
- Decryption happens in the smallest scope possible: one request or one job.
- Secrets never appear in logs, error messages, analytics, crash reports or the
  client.
- CI runs a secret scanner on every commit; a hit blocks merge.
- `.env` is never committed. `.env.example` contains names only.

### 4.1 Current Clerk verification implementation (2026-11-22)

`backend/auth/clerk.py` and `backend/routers/production_auth.py` now provide the
`/api/v2` identity/tenant foundation:

- RS256 signature checks against Clerk's JWKS with bounded fetches and cached keys.
- Issuer, expiry, required subject/session claims and configured authorized-party
  checks. Expired tokens return `token_expired`; JWKS transport failures return a
  truthful `503 auth_provider_unavailable` rather than a false password failure.
- Tenant selection comes only from signed Clerk organization claims. A path tenant
  that differs from the signed organization is rejected. Unknown organization roles
  fail closed; owner/admin authorization is enforced by a separate dependency.
- Local tests generate an ephemeral RSA key and serve a test JWKS. They verify the
  route and authorization behavior without using production credentials. A live Clerk
  session-token round trip is a separate verification gate and is not implied by this
  unit/contract suite.
- These routes do not set PostgreSQL `app.tenant_id` yet. Clerk `org_*` identifiers
  need a server-controlled mapping to Vigil UUID tenants, followed by real Postgres
  RLS tests, before this foundation is considered database-tenant-isolation complete.

### 5.1 Current integration credential implementation (2026-10-26)

Implemented in `Hackathon/backend/integrations/`, not a KMS envelope yet:

- Fernet encryption at rest. Key material comes from `SECRETS_KEK`; if empty, a
  key is derived from the JWT secret; if both are empty, dev uses `DEV_KEK` and
  production refuses to start.
- No key versioning or rotation. Rotating the KEK requires reconnecting connectors.
- Stored fields: connector, encrypted credential blob, 4-character hint, config,
  status, health. Plaintext secrets exist only in the request scope.
- API responses never return secrets. `IntegrationConnectionOut` exposes the hint
  only; audit stores a SHA-256 params hash, not params.
- Every query filters `user_id`. Postgres RLS is not applied to these tables yet
  because no Postgres instance is available here; this is a release blocker for
  multi-tenant deployment, not for the current single-tenant local build.
- SSRF guard is enforced in `integrations/http.py`: allowed schemes, optional host
  allowlist, DNS resolution to public IPs, private/loopback/link-local/metadata
  rejection, redirect target re-validation, timeout and response-size caps.
- Approval is required for writes and for every `generic_http` request. The token is
  single-use, expires in 10 minutes and is bound to the operation and params hash.
- Rate limit is in-process (60/minute/user/connector). It is per process, not a
  cluster-wide Redis limit.

---

## 6. Tenant isolation

- Every tenant-scoped table has RLS forced.
- The API sets `app.tenant_id` per transaction; workers set it per job.
- Cross-tenant tests iterate every scoped table with two tenants and assert zero rows.
- Admin endpoints are separate, require an operator role, and write to audit.
- Object storage keys are prefixed by tenant and never signed for another tenant.

---

## 7. Data classification and retention

| Class | Examples | Retention | Access |
|---|---|---|---|
| Public | plans, docs | indefinite | anyone |
| Internal | metrics, logs | 30–90 days | operators |
| Confidential | messages, transcripts, observations | plan-defined | user + support with consent |
| Restricted | credentials, tokens, screenshots | until revoked / 24 h | service only |

Rules:
- Collect the minimum needed. No contact list upload, no full SMS inbox, no call log
  upload.
- Support access requires a time-boxed grant and is audited.
- Deletion: user request removes content within 30 days; backups expire within 35
  days; audit metadata is pseudonymized.
- Exports are signed URLs valid for 15 minutes.

---

## 8. Screen, agent and payment privacy

- Default observation is a redacted accessibility tree; screenshots are opt-in.
- Screen OCR to the clipboard is explicit-command only, on-device, and
  clipboard-first. The image and recognized text stay on the phone: no backend
  upload, no disk write, no logging, and only a character count is spoken or shown
  in the feed.
- OCR requires Android 11+ and the accessibility service. Secure windows may be
  blocked by the OS and return `secure_window`; the app reports that honestly.
- An optional cloud vision analysis path must use a separate explicit user action
  and a provider with a documented retention policy. It is not part of clipboard OCR
  and is not enabled in the current build.
- Secure screens (PIN, OTP, biometric, `FLAG_SECURE`, password fields) are blocked by
  the OS screenshot API or must never be captured. The app returns `secure_window`
  when the OS refuses; nothing is stored or transmitted.
- The agent never types a PIN or performs biometric confirmation.
- Screen text is never sent to the router; only to the planner when needed, labeled
  as untrusted data.
- Payment confirmations show amount, fee, asset, destination and provider in full.
- Crypto addresses are displayed in full and validated with a checksum where the chain
  supports it.
- No private keys, seeds, card numbers, CVVs or bank passwords are collected.

---

## 9. Crypto and payments

VIGIL is an orchestration layer, not a money transmitter or custodian.

- Accounts are linked through the partner's OAuth/consent; the partner performs KYC and
  AML screening.
- Tokens are scoped read + trade by default; withdrawal scope is opt-in and can be
  disabled per link.
- Per-trade and daily notional limits apply before any provider call.
- Withdrawals only to allowlisted destinations; a new destination is unusable for 24
  hours and requires enhanced confirmation.
- Every order has a confirmation row and an idempotent client order id.
- Anomaly detection: sudden notional spike, new device, new destination, rapid
  cancellation, repeated failures → block and notify.
- Sanctions/geo: providers enforce their own controls; VIGIL additionally blocks
  corridors the operator disables.
- Reconciliation runs daily; mismatches are investigated, never auto-adjusted.
- Legal review per corridor before enabling fiat ramp.

---

## 10. Prompt-injection defense

1. Tool schema is closed; no free-form action.
2. Message and screen content are passed as data fields, never concatenated into
   instructions.
3. The model cannot create a confirmation.
4. Money tools require a server-created confirmation independent of the model.
5. A suspicious-text heuristic (imperative + money + new destination) forces handoff.
6. Two blocked actions end the session.
7. Replay tests include injection fixtures.

---

## 11. Mobile hardening

- Android Keystore for the device key; no secrets in SharedPreferences.
- TLS validation on; certificate pinning optional and remotely configurable to avoid
  bricking on rotation.
- No message content in crash logs or analytics.
- Screenshots of the app are blocked only where they would expose secrets
  (`FLAG_SECURE` on confirmation and agent screens).
- Root detection is advisory, not a blocker; the app degrades safely.
- Release builds are minified and signed with a dedicated keystore.
- `android:exported` is false for every component except the launcher and required
  services.
- Deep links validate scheme, host and parameters; no arbitrary URL launch.

---

## 12. Android permissions and store policy

| Declaration | Policy requirement |
|---|---|
| AccessibilityService | prominent disclosure, video demo, user-initiated actions, no ads |
| NotificationListenerService | disclose what is read and why |
| `QUERY_ALL_PACKAGES` | declare app-launcher use; avoid broad queries in store build if possible |
| `SYSTEM_ALERT_WINDOW` | overlay is for confirmations/agent, not ads |
| Foreground service (`microphone`, `dataSync`) | declare types and show a notification |
| `CALL_PHONE`, `READ_CONTACTS` | request contextually, degrade gracefully |

The Data Safety form must match actual behavior: what is collected, whether it is
shared, whether it is encrypted in transit, and how deletion works.

---

## 13. Compliance

- **GDPR / NDPR:** lawful basis (contract + consent for optional capabilities), DPA
  with subprocessors, DSAR export/delete, records of processing, EU/NG data residency
  options at S2.
- **CCPA:** do not sell data; disclosure and deletion paths.
- **Financial:** partners hold the licenses; VIGIL does not custody or transmit fiat.
  Marketing copy must not claim VIGIL is an exchange or bank.
- **Children:** not directed at under-18; age gate in signup.
- **Accessibility:** WCAG 2.2 AA dashboard; TalkBack-complete app flows.

---

## 14. Incident response

1. Detect: alert on auth anomalies, money-without-confirmation, secret-scan hits,
   provider mismatch, unusual egress.
2. Contain: revoke tokens/links, disable the connector or provider, rotate keys.
3. Assess: scope, tenants, data classes, regulatory reporting thresholds.
4. Notify: affected users within 72 hours where required; regulator per jurisdiction.
5. Recover: restore from backup, verify integrity, monitor.
6. Review: blameless postmortem, add a regression test, update this document.

Contacts and escalation are kept in the private ops runbook, not this repo.

---

## 15. Security release checklist

- [ ] No critical/high SAST or dependency findings.
- [ ] Secret scan clean.
- [ ] RLS cross-tenant tests pass.
- [ ] Webhook signature and replay tests pass.
- [ ] SSRF suite passes.
- [ ] Money-without-confirmation test returns 403.
- [ ] Secure-screen capture test returns zero artifacts.
- [ ] Logs sampled and confirmed free of message text, tokens and PINs.
- [ ] Backup restore drilled in the last 30 days.
- [ ] Store disclosures match behavior.
