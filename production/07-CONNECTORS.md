# 07 — Connectors: any API endpoint, plus exchange rails

Status: build-ready spec; V1 subset implemented 2026-10-26 (see 1.1)
Related: `03-API-CONTRACTS.md` (§3, §7), `08-SECURITY-PRIVACY-COMPLIANCE.md`

---

## 1. Principle

A connector is a **declarative manifest** plus a fixed runtime. If a service exposes an
HTTP endpoint, a user can connect it without a code deploy. If it exposes an OpenAPI
document, VIGIL can draft the manifest automatically. If it speaks MCP, VIGIL can use
its tools. Crypto exchanges are connectors with an additional adapter because they
need delegated auth, KYC state and money-safe order semantics.

A connector can be:
- a **source** (ingest events, messages, notifications),
- an **action** (call an endpoint from voice or an agent),
- or both.

### 1.1 Implemented in the current build (2026-10-26)

The backend has a working first-party connector runtime at
`Hackathon/backend/integrations/` and `GET/POST /api/integrations/*`. This is a
subset of the manifest design below; do not describe the rest as working.

| Capability | Status | Detail |
|---|---|---|
| Connector registry + OpenAI tool specs | Implemented | IDs: `openai`, `n8n`, `openclaw`, `github`, `generic_http` |
| Per-user connections | Implemented | `integration_connections`; SQLite locally, model is Postgres-ready |
| Credential encryption at rest | Implemented | Fernet key derived from `secrets_kek` (JWT fallback; `DEV_KEK` in dev only) |
| Credential redaction | Implemented | Only a 4-character hint is returned; secrets never returned |
| SSRF guard | Implemented | Scheme/base-URL checks, DNS resolution, private/loopback/link-local/metadata blocking, host allowlist, redirect re-validation |
| Per-request approval | Implemented | DB-backed token, 10-minute TTL, single use, bound to user + connector + operation + params hash |
| Audit | Implemented | `integration_audit` stores action, status, latency, error code, params hash; no raw secrets |
| Rate limit | Implemented | 60 requests/minute per user per connector (in-process) |
| Read/write split | Implemented | Writes return `202 approval_required`; chat tools auto-run reads only |
| n8n | Implemented | workflows list/get/activate/deactivate/update; executions list/get; trigger |
| OpenClaw | Implemented subset | Same workflow contract as n8n, configurable `api_prefix` / `auth_style` |
| GitHub | Implemented | repos; issues + comments; pulls + reviews/checks; Actions runs/jobs/failed |
| Generic HTTP | Implemented subset | One base URL, endpoints declared in `config`, bearer/api_key/basic/none; every request needs approval |
| OpenAI | Implemented | Service connector (`models.list`, `chat.complete`) plus model provider + SSE streaming |
| Manifest YAML import | Not implemented | Connectors are Python manifests registered in code |
| OpenAPI import, MCP, webhook ingestion, polling scheduler | Not implemented | Spec only |
| Exchange adapters | Not implemented | Spec only |
| Credential rotation / KMS envelope | Not implemented | Single derived Fernet key, no key versioning |
| Tenant RLS on integration tables | Not enforced yet | No Postgres here; models carry `user_id` and every query filters it |
| Flutter UI | Partial | Catalog, connect wizard, icons for OpenAI/n8n/OpenClaw/GitHub; `generic_http` has no endpoint editor |

Known boundary: `generic_http` connections created without an endpoints map have no
usable operations. Do not surface it as ready until an endpoint editor exists.

### 1.2 Screen OCR and optional vision analysis (2026-10-27)

Screen OCR to the clipboard is a device capability, not a connector: the app captures
the visible display through AccessibilityService (Android 11+), runs bundled ML Kit
on-device, and writes the text to the clipboard. It requires an explicit voice command
and never uploads the image or text.

An optional **vision analysis** path is documented but not required for OCR-to-clipboard
and not enabled in this build. Provider inventory checked 2026-10-27:

| Provider | State | Vision candidates |
|---|---|---|
| GMI | Key configured; synthetic OCR test returned 429 (Nemotron 3.5 Super VL) and 402 (MiniMax-M3) | `nvidia/NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-BF16`, `MiniMaxAI/MiniMax-M3`, Qwen3.8 27B/35B |
| Groq | Key returned 401 | Qwen3.8 27B vision |
| OpenRouter | Chat returned 401 | `nvidia/nemotron-3.5-super-vl:free` |
| NVIDIA NIM | Not configured | Llama 3.2 11B/90B Vision, Llama 4 Scout/Maverick, Nemotron Nano VL 8B/12B, Qwen3.5 35B-A3B |
| OpenAI | Not configured | `gpt-4o-mini` default |

NVIDIA NIM is OpenAI-compatible at `https://integrate.api.nvidia.com/v1`. Enabling it
would require `NVIDIA_API_KEY`, a pinned model ID, a documented retention policy, and a
separate explicit user action such as "ask AI about this screen". Never send a screen
capture to a cloud provider as part of the clipboard command, and never describe this
fallback as implemented until a live call and consent flow exist.

---

## 2. Lifecycle

```
draft → testing → active → paused → revoked
              └→ degraded (health, not lifecycle)
```

- `draft`: manifest saved, no traffic.
- `testing`: one live probe allowed, no scheduled polling.
- `active`: polling/webhooks and actions enabled.
- `paused`: no traffic, credentials retained.
- `revoked`: credentials destroyed, manifest retained for audit.

`health` is separate: `unknown`, `ok`, `degraded`, `auth_failed`, `rate_limited`,
`revoked`. The UI shows both.

---

## 3. Manifest schema

```yaml
key: acme.crm
name: Acme CRM
kind: http                  # first_party | http | openapi | mcp | crypto
version: 1.0.0
description: "Pull new leads and create tasks."
base_url: https://api.acme.com/v1

auth:
  type: bearer              # none | api_key | bearer | basic | oauth2 | hmac | partner
  credential_key: api_token
  # oauth2 only:
  authorization_url: https://acme.com/oauth/authorize
  token_url: https://acme.com/oauth/token
  scopes: [leads.read, tasks.write]
  pkce: true

source:
  mode: poll                # poll | webhook | both
  interval_seconds: 60
  request:
    method: GET
    path: /events
    query:
      since: "${cursor}"
      limit: "100"
    headers:
      Accept: application/json
  pagination:
    type: cursor            # none | page | cursor | link
    cursor_param: cursor
    next_path: "$.next_cursor"
  mapping:
    external_id: "$.id"
    sender: "$.actor.name"
    text: "$.body"
    timestamp: "$.created_at"
    group: "$.channel"
    source: "acme"
  dedupe: "$.id"
  max_items_per_run: 500

webhooks:
  enabled: true
  signature:
    type: hmac_sha256
    header: X-Acme-Signature
    timestamp_header: X-Acme-Timestamp
    tolerance_seconds: 300
  mapping:
    external_id: "$.event.id"
    sender: "$.event.actor"
    text: "$.event.text"
    timestamp: "$.event.created_at"

actions:
  - name: acme.create_task
    summary: "Create a task in Acme CRM."
    args_schema:
      type: object
      required: [title]
      properties:
        title: {type: string}
        due: {type: string, format: date}
    request:
      method: POST
      path: /tasks
      body:
        title: "${args.title}"
        due: "${args.due}"
    response:
      id: "$.id"
      url: "$.html_url"
    confirmation: hard
    timeout_ms: 10000

limits:
  requests_per_minute: 60
  timeout_ms: 10000
  max_response_bytes: 1048576

egress:
  allow_hosts: [api.acme.com]
```

Rules:
- `key` is unique and versioned; changing behavior requires a new version.
- Mapping uses JMESPath only. No JavaScript, Python or template execution.
- Every `${...}` interpolation is escaped; values cannot inject headers or paths.
- `args_schema` is JSON Schema; the router validates against it.
- `confirmation` uses the classes in `06-CAPABILITY-REGISTRY.md`.
- Unknown manifest keys are rejected (`additionalProperties: false`).

---

## 4. Auth types

| Type | Storage | Refresh | Notes |
|---|---|---|---|
| `none` | — | — | public feeds |
| `api_key` | encrypted credential | no | header or query, never logged |
| `bearer` | encrypted credential | manual | static token |
| `basic` | encrypted credential | no | user/password pair |
| `oauth2` | encrypted access + refresh | yes | PKCE for desktop/mobile |
| `hmac` | encrypted secret | no | request signing |
| `partner` | encrypted delegated token | partner-specific | exchanges; scoped and revocable |

Credentials are envelope-encrypted with `SECRETS_KEK`, decrypted only in the worker or
API process handling the request, and never returned by any endpoint. Rotation is
supported per credential key.

---

## 5. Runtime

### Polling

1. Scheduler enqueues due instances (`last_sync_at + interval`).
2. Worker loads the manifest and credential.
3. Builds the request with the stored cursor.
4. Applies the SSRF guard (see §7).
5. Executes with the manifest timeout and a hard response-size cap.
6. Maps items; rejects an item if a required field is missing.
7. Inserts `connector_events` with `idempotency_key = dedupe(item)`.
8. Upserts messages through the ingest pipeline.
9. Stores the next cursor; updates health.

Backoff: 1, 2, 4, 8, 16 minutes, then every 30 minutes up to 24 h. `401/403` sets
`auth_failed` and stops polling until the user fixes credentials. `429` honors
`Retry-After`.

### Webhooks

1. `POST /webhooks/{path_token}` with the raw body.
2. Verify signature and timestamp (tolerance 5 minutes).
3. Reject if the body hash was already processed for this endpoint.
4. Store delivery, map, insert event.
5. Respond `200` fast; process asynchronously.

A webhook endpoint is unguessable, single-purpose, and revocable. It has no bearer
token.

### Actions

1. Router or agent produces a validated tool call.
2. Runtime maps args to the request.
3. Confirmation policy is checked.
4. Request executes; the response is mapped to a small JSON result.
5. Errors map to the taxonomy in `04-VOICE-ROUTER.md`.

---

## 6. OpenAPI import

- Accept a URL or an uploaded document (max 2 MB).
- Support OpenAPI 3.0 and 3.1; Swagger 2.0 is converted with a warning.
- Show operations grouped by tag; the user selects sources and actions.
- Generate mapping drafts from response examples when present; otherwise require the
  user to map required fields.
- Reject specs with no servers, no paths, or remote `$ref` to private hosts.
- The generated manifest is always a `draft`, never auto-activated.

---

## 7. Security controls

### SSRF

- Allow only `https` (and `http` for localhost in dev mode).
- Resolve DNS, reject private, loopback, link-local, multicast and metadata ranges
  (`169.254.169.254`, `::1`, `fc00::/7`, `10/8`, `172.16/12`, `192.168/16`).
- Re-check after redirects; reject a redirect to a new host unless allowlisted.
- Cap redirects at 3.
- Allowlist per manifest (`egress.allow_hosts`); a manifest cannot call an arbitrary
  host at runtime.

### Secrets

- Never echo a credential back, even masked, except the last 4 characters of a key id.
- Redact `Authorization`, `Cookie`, `X-Api-Key` and query params named `token`,
  `key`, `secret`, `signature`.
- Log status, latency, byte counts and error codes only.

### Response limits

- 1 MB per response by default, configurable up to 10 MB with an admin flag.
- Reject non-JSON when JSON is declared.
- Strip HTML tags before storing text.

### Rate limits

- Per instance: `requests_per_minute` from the manifest.
- Per tenant: plan cap.
- Global egress cap with circuit breaker per host.

---

## 8. Exchange adapter

Exchanges are connectors with money semantics. They implement this interface in
`backend/connectors/crypto/`:

```python
class ExchangeAdapter(Protocol):
    key: str

    def authorization_url(self, state: str, redirect_uri: str) -> str: ...
    async def exchange_code(self, code: str, redirect_uri: str) -> TokenSet: ...
    async def refresh(self, token: TokenSet) -> TokenSet: ...
    async def revoke(self, token: TokenSet) -> None: ...
    async def account(self, token: TokenSet) -> AccountInfo: ...   # kyc_status, scopes
    async def balances(self, token: TokenSet) -> list[Balance]: ...
    async def quote(self, token, req: QuoteRequest) -> Quote: ...
    async def place_order(self, token, req: OrderRequest) -> Order: ...
    async def order(self, token, order_id: str) -> Order: ...
    async def withdraw(self, token, req: WithdrawRequest) -> Order: ...
    def verify_webhook(self, headers, raw_body) -> ExchangeEvent: ...
```

`TokenSet` contains access token, refresh token, expiry and granted scopes. It is
encrypted at rest. No adapter stores a password, 2FA secret, seed or private key.

### Linking

1. `POST /exchange/links/{provider}/start` returns an authorization URL with `state`
   and PKCE verifier (stored server-side, 10-minute TTL).
2. The user logs in and completes KYC at the exchange.
3. The callback exchanges the code for tokens and reads `account()` for KYC status and
   scopes.
4. `exchange_links` stores provider, customer ref, `kyc_status`, `scopes`, encrypted
   tokens and expiry.
5. A link with `kyc_status != approved` can read public prices but cannot trade.

### Order safety

- Quote first, then confirm, then submit.
- `client_order_id` is generated before submission and reused on retry.
- Withdrawals require an allowlisted `destination_ref`; a new address needs enhanced
  confirmation and a 24-hour delay.
- Default scope is read + trade. Withdrawal scope is requested only if the partner
  supports it and the user explicitly enables it.
- Per-trade and daily notional limits are checked server-side before the partner call.
- Partner 2FA is completed by the user in the partner app; VIGIL never handles it.

### Reconciliation

- Webhooks are primary; polling every 60 s is the fallback.
- Every event is stored with the provider event id and applied once.
- A daily job compares local orders with the partner's settlement export and reports
  mismatches. Mismatches page an operator; they never silently adjust balances.

### Fiat ramp adapter

On/off-ramp providers implement a narrower interface (`quote`, `create_order`,
`order`, `verify_webhook`). They handle fiat settlement and their own KYC. The same
confirmation and limit rules apply.

---

## 9. First-party connector catalog (V1)

| Key | Mode | Auth | Notes |
|---|---|---|---|
| `telegram` | poll | bot token | official Bot API only, no userbots |
| `gmail` | poll | OAuth2 | Gmail API, per-user refresh token |
| `discord` | gateway/poll | bot token | per-user bot, message content intent |
| `rss` | poll | none | feed URL |
| `jina.x` | poll | Jina key | public profiles via Reader |
| `jina.facebook` | poll | Jina key | public pages |
| `android.notifications` | push from device | device token | WhatsApp, Instagram, Slack, Telegram previews |
| `mcp.<server>` | tool call | per-server | discovered tools, reviewed manifests |

Instagram personal DMs are read-only via notifications. Business replies require the
Instagram Messaging API and a business account; the connector must say so.

---

## 10. Acceptance tests for "any API endpoint"

A connector is accepted when all pass:

1. Create from a manifest against a mock HTTP server; a poll yields one event.
2. The same item delivered twice yields one message.
3. A 401 sets `auth_failed` and stops polling; fixing credentials resumes.
4. A 429 with `Retry-After` is honored.
5. A redirect to a private IP is blocked.
6. A response larger than the cap is rejected without storing the body.
7. A missing mapped field is rejected with a clear reason.
8. An action call maps args correctly and returns a typed result.
9. Webhook signature verification rejects a tampered body and a stale timestamp.
10. OpenAPI import of a 20-operation spec produces a draft with selectable operations.
11. A manifest with an unknown key fails validation.
12. Revoking the connector destroys credentials and stops all traffic.

---

## 11. Versioning

- Manifests are versioned and immutable once active.
- A new version can be tested side by side; activation is per instance.
- Deprecation requires a warning in the UI and a migration note.
- The runtime supports the last two manifest schema versions.

FR-CON-11 implementation note: the bridge binds to loopback by default. Keep a
single private process per session directory; lifecycle operations serialize per
sid in memory, not across replicas. Never commit the bridge auth directory.
