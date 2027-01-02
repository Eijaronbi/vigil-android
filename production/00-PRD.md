# 00 — Product Requirements Document

Status: implementation in progress; release acceptance pending
Version: 1.1
Date: 2027-01-02
Owner: HP / Airnomics
Supersedes: product claims in `handoff-kimi3/01-06`, `MVP_AUDIT_HANDOFF.txt`, `vigil.txt`

---

## 1. Problem statement

### 1.1 Thesis

People and small teams run their lives across a dozen closed apps. Every one of
those apps is pull-only, single-purpose and manual. Nothing watches them together,
decides what deserves attention, and then performs the next step. VIGIL closes that
gap: watch everything, rank what matters, speak it, and act on it under the user's
control.

### 1.2 The seven problems

**P1 — Attention is unranked and fragmented.**
Messages arrive from Telegram, WhatsApp, Gmail, Discord, X, Facebook, Instagram,
Slack and RSS. Each app applies its own notification policy. A family emergency and
a newsletter have the same visual weight. Android notification previews expose only
about 200–300 characters, so triage means opening the app. Do Not Disturb is
all-or-nothing.

**P2 — Voice assistants answer but cannot act.**
Siri, Google Assistant and chat assistants can answer questions and draft text.
They cannot reliably open an arbitrary app, toggle the torch, read the screen,
control media, place a call, reply in WhatsApp, or complete a flow in an app with no
public API. Android exposes these as dozens of unrelated permissions, intents,
services and broadcasts.

**P3 — Closed apps are the real barrier.**
The valuable actions live where APIs do not exist: personal WhatsApp, Instagram
DMs, banking and payment apps such as OPAY, and bill-payment flows. Official APIs
require verified business accounts or exclude personal use. Alternatives are manual
tapping, ToS-violating userbots, or brittle screen scrapers.

**P4 — Hands-busy and locked contexts are unserved.**
Driving, cooking, walking, meetings, gym, workshops, low vision and motor impairment
all remove the ability to unlock, scroll and tap. Voice stops at the app boundary,
so the user still has to pick up the phone.

**P5 — Small teams pay enterprise prices for basic coverage.**
Clinics, agencies, creators and on-call responders monitor several channels with no
shared inbox. Enterprise tools are per-seat, verification-gated and web-only. There
is no affordable bring-your-own-credentials model for monitoring, classification and
auto-reply.

**P6 — Trust and verifiability are missing from automation.**
Automation asks for deep access and returns an opaque result. Users cannot prove
what was read, sent or paid. VIGIL's Memory Vault attests decisions and alerts as
Merkle roots while content stays private and off-chain.

**P7 — Money is trapped inside exchange and payment apps.**
Users hold value across banks, mobile money, cards, stablecoins and exchanges.
Every exchange has its own app, its own login, its own KYC and its own menus. Moving
money means leaving the conversation, unlocking another app, and tapping through a
flow that assumes a sighted, free hand. Exchanges do have APIs, but no voice
interface that understands "sell 50 dollars of bitcoin and send it to my bank".
Closed payment apps such as OPAY have no API at all. The assistant that already saw
the payment notification cannot act on it.

### 1.3 Cost of the problem

- Attention: every unnecessary app switch costs seconds and context; at 50–200
  notifications a day the tax is measured in hours per week.
- Missed high-stakes messages: unpaid invoices, client escalations, security
  alerts, family emergencies.
- Excluded users: people who cannot tap through multi-screen flows are locked out
  of essential services.
- Business: lost leads and slow response times, especially where WhatsApp is the
  primary channel.
- Money: duplicated KYC, manual address handling and failed transfers between fiat
  and crypto rails.

---

## 2. Users and jobs

| Persona | Job to be done | Today |
|---|---|---|
| Personal power user | "Run my phone by voice without unlocking it" | Memorizes menus, 4–6 taps per task |
| Busy professional | "Tell me only what matters and let me act immediately" | Checks six apps, misses the important one |
| Small business owner | "Never lose a lead or a complaint across channels" | Shared phone, no shared inbox |
| Creator / community manager | "Triage hundreds of DMs and mentions" | Manual scrolling, copy-paste replies |
| On-call responder | "Wake me only for 9–10/10 events" | DND misses emergencies or everything wakes them |
| Low-vision / motor-impaired user | "Complete app flows without precise tapping" | Depends on others, abandons services |
| Developer / bot builder | "Rent STT, TTS, connectors and intent routing" | Rebuilds the same plumbing per project |
| Crypto user | "Move between fiat and crypto without leaving my assistant" | Separate apps, repeated KYC, address errors |

### Jobs, ranked

1. When an important message arrives, tell me in my own voice within seconds, even
   if the phone is locked.
2. When I say one sentence, do the thing on this phone, or tell me exactly why you
   cannot.
3. When the action is risky, show me what you will do and wait for my confirmation.
4. When I connect a channel, show the truth about whether it is live.
5. When I need fiat or crypto, give me a quote and a provider flow without taking
   custody of my funds.
6. When I ask what happened, give me a summary and an audit trail I can verify.

---

## 3. Why existing solutions fail

| Approach | Failure |
|---|---|
| Per-app notification settings / DND | No cross-app ranking; all-or-nothing; truncated previews |
| Siri / Google Assistant | Question answering, not reliable third-party app action |
| Notification managers | Group and mute; no classification, speech, reply or action |
| Zapier / IFTTT | Needs APIs that consumer apps do not expose; nothing on-device |
| RPA / macro / accessibility bots | Brittle, context-blind, no safety gates, often policy-violating |
| Enterprise shared inboxes | Expensive, verification-gated, web-only, not voice-first |
| Separate crypto on-ramp apps | Repeated KYC, manual wallet/address handling, no link to the alert that triggered the need |
| Building it yourself | Months of connector, speech and permission work before first value |

## 4. Why now

- Tool-calling LLMs are reliable and cheap enough for every ambiguous utterance;
  Groq-class latency makes cloud routing feel local.
- On-device STT/TTS works offline; Android exposes notification listening and
  accessibility as sanctioned capabilities.
- Users expect intent-level interaction after ChatGPT.
- Closed apps are consolidating, not opening APIs; the capability gap widens.
- Licensed crypto providers expose on/off-ramp APIs with hosted KYC, so an
  assistant can orchestrate without becoming a money transmitter.

---

## 5. Vision and positioning

> **VIGIL is the attention and action layer for the phone.** It watches every
> channel, decides what matters to you, tells you in your own voice, and takes the
> next step inside real apps — with your confirmation, on your device, with a record
> you can verify.
>
> **VIGIL is also the voice surface for the coding agents you already run.** It does
> not host agents. You point Vigil at the agent server on your own machine or host —
> opencode, an ACP server for Claude Code or Codex, or any OpenAI-compatible
> gateway — and Vigil syncs its sessions, posts the prompt you spoke, waits for the
> agent, and reads the answer back in plain speech.

**VIGIL is not:** another chatbot; a WhatsApp/Gmail/OPAY replacement; a bank,
custodian or money transmitter; a general Android OS; a userbot; a fully autonomous
money mover.

---

## 6. Product principles

1. **Local first, cloud when needed.** Private content stays on device unless the
   user connects a cloud source.
2. **The LLM proposes; code disposes.** Every model output is a validated tool call.
3. **Confirmation is a feature.** The pause before money moves is part of the
   product, not friction to remove.
4. **Truth over polish.** A visible "not connected" beats a fake green dot.
5. **One registry.** Capability names, schemas and docs share a single source.
6. **Bounded everything.** Timeouts, retries, step budgets, token budgets, rate
   limits.
7. **Reversible by default.** Prefer actions that can be undone; require explicit
   confirmation for those that cannot.
8. **Auditable.** Every tool invocation, confirmation and payment intent is logged.

---

## 7. Scope

### 7.1 V1 — Personal MVP (sideloaded, single user, scale-ready architecture)

- Android app on the owner's Redmi (Android 14) and a small tester group.
- Channels: Telegram bot, Gmail (OAuth), RSS, X/Facebook public profiles via Jina,
  Discord bot, Android notification listening for WhatsApp/Instagram/Slack/etc.
- Classification 0–10 with rules + Groq, per-user thresholds.
- Alerts: on-device TTS, push notification, quiet hours, digest.
- Voice: manual mic + optional wake phrase, four-tier routing, barge-in, re-arm.
- Capabilities: the registry in `06-CAPABILITY-REGISTRY.md` (TTS, STT, wake, volume,
  music, media, torch, apps, settings, clipboard, battery, calls, notifications,
  reply, foreground service).
- Agent: OPAY skills — check balance, buy airtime, buy data, pay a bill, prepare a
  transfer. User confirms every money movement.
- Connectors: first-party set plus generic HTTP/OpenAPI connector runtime.
- Crypto: one partner exchange plus one on/off-ramp provider. One-time account link
  with delegated access, KYC completed at the partner, then voice commands for
  balance, quote, buy, sell, swap, deposit address and gated withdrawal. No custody,
  no keys, no stored passwords.
- Audit: local + server logs; Memory Vault testnet attestation for alerts.
- Auth: device pairing + email/password; admin bootstrap for the owner.

### 7.2 V1.5 — Business dashboard

- Multi-tenant orgs, roles, invites, per-user connector credentials.
- Web dashboard parity with the terminal UI: overview, connectors, alerts, messages,
  voice, settings.
- Auto-reply with per-group toggles and attribution.
- Digests, search, summaries, usage metering.
- Billing-ready plans (Free / Personal / Business / Pro) with Stripe or Paystack.

### 7.3 V2 — Scale and ecosystem

- Connector marketplace and community manifests.
- Voice API for third parties (STT/TTS/intent), metered.
- Additional agent skill packs (banking, travel, logistics).
- Multiple partner exchanges and route optimization.
- Team inbox and assignment.

### 7.4 Out of scope

- iOS background voice (OS restriction). iOS may get a read-only companion later.
- Custody of funds, cards, PINs, private keys, or KYC documents.
- ToS-violating userbots, scraping private DMs, or bypassing platform controls.
- Fully autonomous money movement.
- General-purpose OS replacement or root-level automation.

---

## 8. Functional requirements

Every requirement has an ID, a priority (P0 = V1 must ship, P1 = V1.5, P2 = V2) and
testable acceptance criteria. Requirement IDs are quoted in commits and tests.

### 8.1 Accounts, tenancy and devices

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-AUTH-01 | P0 | Email/password signup and login with Argon2id hashing | Wrong password returns 401; hash never logged |
| FR-AUTH-02 | P0 | Device pairing via short-lived code | Code expires in 5 minutes; one use; device receives scoped token |
| FR-AUTH-03 | P0 | Access token 15 min, refresh token 30 days, rotation on use | Reused refresh token revokes the family |
| FR-AUTH-04 | P0 | Every tenant-scoped row enforces RLS | Cross-tenant query returns zero rows in tests |
| FR-AUTH-05 | P1 | Org invites with roles owner/admin/member | Role checked server-side on every mutating route |
| FR-AUTH-06 | P1 | API keys with scopes for the Voice/Connector API | Revoked key fails within one request |
| FR-AUTH-07 | P1 | Admin bootstrap only when no owner exists | Second bootstrap attempt returns 409 |

### 8.2 Connectors and ingestion

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-CON-01 | P0 | First-party connectors: Telegram, Gmail, Discord, RSS, Jina (X/Facebook), Android notification listener | Each reports truthful state from a live health probe |
| FR-CON-02 | P0 | Per-user credentials, encrypted at rest | Credential never returned by any API; decrypt only in worker |
| FR-CON-03 | P0 | Idempotent ingest | Same external message twice produces one row |
| FR-CON-04 | P0 | Generic HTTP connector: URL, auth, method, mapping, polling interval | A user can connect a test endpoint without a code deploy |
| FR-CON-05 | P0 | OpenAPI 3.x import: select operations, auto-generate manifest | Import of a 20-operation spec succeeds; invalid spec returns 422 |
| FR-CON-06 | P0 | Inbound webhooks with signature verification and replay protection | Replayed delivery is rejected; bad signature returns 401 |
| FR-CON-07 | P0 | Connector health: ok / degraded / auth_failed / rate_limited / revoked | UI shows the real state within 60 s |
| FR-CON-08 | P1 | MCP server connector for tool-calling sources | Tool list discovered and callable with per-user auth |
| FR-CON-09 | P1 | Community manifest import with a review status | Unreviewed manifests cannot run in production |
| FR-CON-10 | P0 | SSRF protection for all outbound connector calls | Private IPs, metadata endpoints and redirects to them are blocked |
| FR-CON-11 | P0 | WhatsApp through a linked device session (Baileys sidecar) | The user links by QR or pairing code; the sidecar keeps one session per user |
| FR-CON-12 | P0 | One connector API for every messaging app | Chats, messages, send, read and resolve are the same calls for WhatsApp and Telegram |
| FR-CON-13 | P0 | Every connector is drivable by voice | "What did David say" reads the chat; "tell David I am on my way" sends it after one confirmation |

### 8.3 Messages, classification and alerts

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-MSG-01 | P0 | Store message with source, group, sender, text, timestamp, external id | Dedupe key unique per tenant |
| FR-MSG-02 | P0 | Classify 0–10 with rules first, LLM for ambiguous | Score stored with reason and model version |
| FR-MSG-03 | P0 | Per-user rules override model score | Rule match is recorded on the message |
| FR-MSG-04 | P0 | Alert when score ≥ user threshold and not in quiet hours | Alert row + delivery attempt recorded |
| FR-MSG-05 | P0 | Speak alerts on device via TTS when connected | Audio starts within 2 s of delivery |
| FR-MSG-06 | P0 | Quiet hours and snooze | No audible alert during window; queued digest instead |
| FR-MSG-07 | P1 | Digest (hourly/daily) with summary | Digest contains counts and top items |
| FR-MSG-08 | P1 | Search and filter across sources | Query returns in <500 ms at 1M rows |
| FR-MSG-09 | P1 | Ask-a-question summary ("what happened in sales today") | Answer cites message ids and time range |
| FR-MSG-10 | P0 | No silent mock fallback | Backend unreachable shows "offline", never sample data |

### 8.4 Voice

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-VOICE-01 | P0 | Manual mic and optional wake phrase | Both start a session; wake phrase is not required |
| FR-VOICE-02 | P0 | First-utterance execution for known commands | ≥95% on device matrix; no repeat-to-route |
| FR-VOICE-03 | P0 | Four-tier routing (grammar, alias, LLM, agent) | Every tier has a bounded timeout and a logged decision |
| FR-VOICE-04 | P0 | Ambiguous contact resolution ("call bro dayo") | Returns ranked candidates; asks once if still ambiguous |
| FR-VOICE-05 | P0 | Confirmation classes enforced in code | Money movement cannot execute without a confirmation row |
| FR-VOICE-06 | P0 | Barge-in without self-echo | Speaking over TTS interrupts; TTS does not interrupt itself |
| FR-VOICE-07 | P0 | Re-arm after every command, including plugin hang | Regression test `mic re-arms when stop() hangs` stays green |
| FR-VOICE-08 | P0 | Spoken result replaces "executing" state | UI never remains stuck on executing |
| FR-VOICE-09 | P1 | Multi-turn slot filling ("buy data" → "which plan?") | Session retains slots for 60 s |
| FR-VOICE-10 | P0 | Offline T0 commands work with no network | Torch, media, volume, app launch, battery |
| FR-VOICE-11 | P0 | Command centre routes device, music, agent and vigil requests | "torch on", "play music", "swipe down slowly", "pause alerts" each hit one route |
| FR-VOICE-12 | P0 | Music mode is separate from the device route | "forward to three minutes" reaches the media session, never the generic volume path |
| FR-VOICE-13 | P0 | Agent ask routes to the connected agent server | "ask claude to fix the failing test" posts that prompt and returns a spoken summary |
| FR-VOICE-14 | P0 | Interactive mode is an explicit toggle | With it off, screen actions are refused; with it on, the accessibility service acts on the tree |
| FR-VOICE-15 | P0 | Unknown commands always reach the model | No utterance ends in "I do not know that command" without a model attempt and one clarifying question |
| FR-VOICE-16 | P0 | Cloud tools are always available to the agent | Search (Bing, DuckDuckGo, Jina, Serper), page fetch, agent servers (Claude, Codex, ChatGPT, opencode) and n8n workflows run server-side |
| FR-VOICE-17 | P0 | Listening continues with the screen off | The foreground service owns the recogniser and the wake lock; transcripts arrive with the phone locked |
| FR-VOICE-18 | P1 | A dedicated hands-free music surface exists, separate from the command centre | Its own mic captures "next", "play this song", "pause", "forward 20 seconds" and drives the media session directly, without routing through the main command centre |
| FR-VOICE-19 | P1 | Cloud ASR is an optional fallback to on-device STT | When on-device recognition is unavailable or returns nothing, audio may be transcribed by a server-side provider (AssemblyAI); the key stays on the server and never ships to the device |
| FR-VOICE-20 | P1 | Third-party apps (e.g. Facebook) are acted on only through interactive mode | With interactive mode off, no Facebook action executes; with it on, actions go through the accessibility tree, never a private API |

### 8.5 Android capabilities

The canonical list, arguments, permissions and confirmation classes live in
`06-CAPABILITY-REGISTRY.md`. The PRD requires:

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-CAP-01 | P0 | Every capability in the registry has a real native handler | Calling it on device returns success or a typed error |
| FR-CAP-02 | P0 | UI permission rows reflect real OS state | Toggling permission in Settings updates the row on resume |
| FR-CAP-03 | P0 | Notification listener reads and optionally speaks notifications | Message appears in feed within 2 s |
| FR-CAP-04 | P0 | Locked-screen reply via RemoteInput where the app supports it | Reply is delivered or a documented fallback is shown |
| FR-CAP-05 | P0 | Foreground service keeps voice alive with the app backgrounded | Service survives 30 min screen-off test |
| FR-CAP-06 | P0 | Accessibility service is read-only unless the agent session is active | No action calls outside an agent session |
| FR-CAP-07 | P0 | No capability claims "ready" unless the permission check passes | Settings shows a truthful reason when it does not |
| FR-CAP-08 | P0 | The app streams captured notifications into an in-app inbox and replies in place | A new notification appears in the inbox within 2 s; the reply button appears only when the notification advertises a direct-reply action |

### 8.6 Closed-app agent (OPAY first)

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-AGENT-01 | P0 | Agent observes via accessibility tree; OCR is the fallback | Observation schema matches `05-APP-AGENT.md` |
| FR-AGENT-02 | P0 | Deterministic skills for balance, airtime, data, bills, transfer draft | Each skill passes replay tests with recorded trees |
| FR-AGENT-03 | P0 | LLM planner used only when the tree does not match a known state | Planner receives redacted observation, returns a tool call |
| FR-AGENT-04 | P0 | Payment steps require user confirmation on screen | No payment executes without a confirmation row |
| FR-AGENT-05 | P0 | PIN, password and biometric screens are never read or stored | Detector blocks OCR and logging; test asserts zero capture |
| FR-AGENT-06 | P0 | Step budget, wall-clock budget and kill switch | Session aborts at 20 steps or 90 s |
| FR-AGENT-07 | P0 | Every step is audited with a redacted observation and action | Audit export available to the user |
| FR-AGENT-08 | P1 | Generic skill authoring format for other apps | A new 3-step skill is added without app code changes |

### 8.7 Crypto exchange linking and on/off-ramp

The model is partnership-first. VIGIL links to a partner exchange once, the exchange
performs KYC, and VIGIL receives a delegated, scoped credential. After that the user
can speak to the exchange through VIGIL the same way they speak to WhatsApp through a
linked session: balance, price, buy, sell, swap, deposit address and withdrawal.
VIGIL never holds funds, keys or passwords.

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-RAMP-01 | P0 | Provider-agnostic exchange adapter: link, balances, quote, order, transfer, status, webhooks | Two adapters (sandbox and partner) implement the same interface |
| FR-RAMP-02 | P0 | One-time account link via OAuth 2.0 + PKCE or a partner-issued delegated token | Password never stored; token encrypted; revoke works within one request |
| FR-RAMP-03 | P0 | KYC performed by the exchange; VIGIL stores only status and customer reference | No ID document, selfie or proof of address is stored |
| FR-RAMP-04 | P0 | Voice actions: balance, price, buy, sell, swap, deposit address, withdrawal | Each maps to a validated tool; sandbox order succeeds |
| FR-RAMP-05 | P0 | Withdrawals only to allowlisted addresses/accounts; a new destination needs enhanced confirmation and a 24-hour delay | A newly added address cannot be paid out in the same session |
| FR-RAMP-06 | P0 | No custody: no seed, private key, password or 2FA secret is stored | Schema has no such column; secret scan passes |
| FR-RAMP-07 | P0 | Every trade and withdrawal requires a confirmation row with amount, fee, asset and destination | An unconfirmed order cannot reach the executor |
| FR-RAMP-08 | P0 | Limits: per-trade notional, daily notional, asset allowlist, per-tenant caps | Exceeding a limit returns 403 before the provider call |
| FR-RAMP-09 | P0 | Idempotent order submission and webhook/poll reconciliation | Replay cannot double-fill or regress status |
| FR-RAMP-10 | P0 | UI-navigation fallback for partner actions with no API, via the agent with identical gates | Recorded-tree test passes; no gate is bypassed |
| FR-RAMP-11 | P1 | Token refresh, scope downgrade and link revocation | Revoked link fails within one request |
| FR-RAMP-12 | P1 | Multi-exchange routing by fee, spread and corridor | Quote comparison is recorded on the order |
| FR-RAMP-13 | P1 | Fiat on/off-ramp through a licensed provider using the same order model | Sandbox on-ramp reaches `completed`; no custody |


### 8.8 Audit and Memory Vault

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-AUD-01 | P0 | Append-only audit for auth, tool calls, confirmations, sends, payments | Mutation of an audit row is rejected by the DB role |
| FR-AUD-02 | P0 | Vault batch = Merkle root of message hashes | Root verifies against included leaves |
| FR-AUD-03 | P1 | On-chain attestation on Monad testnet, mainnet behind a flag | Tx hash stored; explorer link shown |
| FR-AUD-04 | P0 | Vault never stores message plaintext on-chain | Only hashes and roots leave the server |

### 8.9 Business dashboard and billing

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-BIZ-01 | P1 | Dashboard screens: overview, connectors, alerts, messages, voice, settings | Parity with `12-DESIGN-REQUIREMENTS.md` |
| FR-BIZ-02 | P1 | Auto-reply per group with attribution | Toggle persists; reply logged |
| FR-BIZ-03 | P1 | Usage metering per tenant | Usage events reconcile with invoices |
| FR-BIZ-04 | P1 | Plans and entitlements | Feature gates enforced server-side |
| FR-BIZ-05 | P2 | Voice API keys, quotas and docs | Metered request returns 402 when quota exhausted |

---

### 8.10 Bring-your-own agent servers

Vigil connects to agent servers the user runs. It never hosts, proxies or stores
an agent's credentials beyond the encrypted tenant vault, and it never runs an
agent on the user's behalf.

| ID | Pri | Requirement | Acceptance |
|---|---|---|---|
| FR-AS-01 | P0 | User connects an agent server with a base URL and optional token | Connection succeeds only after a live health probe of that server |
| FR-AS-02 | P0 | Three adapters ship: opencode, ACP, OpenAI-compatible | Each adapter passes the same contract test suite |
| FR-AS-03 | P0 | Sessions on the server are listed and can be selected | The app shows the server's own session ids and titles |
| FR-AS-04 | P0 | A voice prompt is posted to the selected session | The exact transcript arrives at the agent server unmodified |
| FR-AS-05 | P0 | The agent's answer is summarised for speech | Reply is returned raw plus a spoken summary; both are stored |
| FR-AS-06 | P0 | No agent server connected is stated plainly | "ask my agent ..." answers with the setup instruction, never a fake reply |
| FR-AS-07 | P1 | Multiple servers can be connected side by side | The user picks which one receives a given prompt |
| FR-AS-08 | P1 | Agent output can request phone actions | A device action returned by an agent is executed through the same confirmation path as a voice action |

**Adapters**

| Adapter | Endpoint shape | Session source |
|---|---|---|
| `agent_opencode` | `opencode serve` HTTP API (`/api/session`, `/api/session/{id}/prompt`) | The server's own session list |
| `agent_acp` | Agent Client Protocol, JSON-RPC 2.0 (`session/new`, `session/prompt`) | Sessions started through Vigil |
| `agent_openai` | `/chat/completions` on any compatible gateway | History mirrored by Vigil |


### 8.11 Voice-first acceptance addendum (2027-01-02)

These P0 requirements extend §§8.2–8.10. They are not claims of live service availability.

| ID | Requirement and acceptance |
|---|---|
| FR-LLM-01 | Server-side NVIDIA OpenAI-compatible profile via `NVIDIA_API_KEY`, `VIGIL_LLM_PROVIDER=nvidia`, `VIGIL_LLM_MODEL=qwen/qwen4-35b-a3b`, `VIGIL_LLM_BASE_URL=https://integrate.api.nvidia.com/v1`. Verify `/chat/completions`, provider order, rejection of a substituted origin and failover without exposing credentials to Android. |
| FR-LLM-02 | Version the common chat, intent and planning policy. Treat external content as data. Never invent tools, permission, identity, connection or execution results. Test prompt injection and enforce decisions outside the model. |
| FR-CON-VOICE | Links must show connect, authorization, health and revoke for WhatsApp/Baileys, BotFather Telegram bot, Slack, n8n, Claude Code, Codex and OpenClaw. Verify a real voice operation, disconnected denial, tenant isolation and audit per target. No silent provider substitution. |
| FR-UI-VOICE | With opt-in accessibility, open Facebook and navigate by voice from observed labels. Refresh after navigation, stop on ambiguity or sensitive views, never bypass OPAY confirmation. Verify bubble show, drag, dismiss, permission revocation and service stop across apps. |
| FR-PERM | Preserve existing styles, navigation and onboarding flow. Request only the selected permission. Route directly to accessibility, notification listener, overlay and battery controls. Recheck grants on resume and after denial/revocation. Verify library discovery and background playback with audio focus on both sides of API 33. |
| FR-LOCK | Test foreground mic → wake → STT → intent → permitted tool → TTS with display off for 30 minutes. Verify locked privacy, unlock challenge, interruptions, cancel and mic revocation on hardware. |
| FR-P2P | Voice buy/sell through a licensed partner: linked account, asset, fiat, side, quote, fees, counterparty, expiry, secure confirmation, idempotent submission, cancellation, dispute and final reconciliation. No generic UI fallback for unsupported orders. §§8.6–8.7 still apply. |
| FR-PC | Android → remote PC: authenticated encrypted pairing across networks, visible attended session, voice and visual feedback, Excel cell edits, CSV import, application launch, scoped retrieval and revocation. Require authorization and audit for each operation. Reverse PC → Android implementation belongs in vigil-pc. |
| FR-CI | Push and PR: analyzer, Flutter including widgets, backend tests, installed debug APK UI and resume. PR/manual: five API levels × four displays, up to 20 simultaneous runners. Gate release on results, device acceptance, verified signing and HTTPS backend; an unsigned build or skipped live test is not acceptance. |
| FR-HOST | Build from the repo, deploy from main only, report each missing secret by name and skip the dependent job. Require verified SSH identity, production config validation, readiness, rollback and independent database backups. |

### Backend hosting

**Recommended: the owner's existing always-on WhoGoHost VPS**, assuming adequate resources and Linux Docker access. Ship the image over SSH from GitHub Actions, proxy HTTPS to loopback, and provision PostgreSQL and Redis separately. See `13-BACKEND-RUNBOOK.md`. The app uses `VIGIL_API_BASE_URL`, not the NVIDIA endpoint. GitHub Pages is static-only and cannot run this backend. Actions runs CI and deployment jobs; it is not a persistent application server.

Alternatives: Cloudflare Workers / Pages Functions free tier for a redesigned stateless subset, not a drop-in for this Docker process and persistent watchers. Render free web services sleep when idle and lose local filesystem changes; unsuitable for always-on listening or durable SQLite. No host provisioning is implied.

## 9. Non-functional requirements

| Area | Target |
|---|---|
| Voice latency | T0 <50 ms, T1 <150 ms, T2 p95 <1.5 s, T3 first observable step <2.5 s |
| Alert latency | Ingest → device alert p95 <3 s |
| Availability | API 99.9% monthly; ingest 99.5% |
| Durability | Zero acknowledged-message loss; at-least-once delivery with idempotency |
| Scale (V1) | 10k devices, 1M messages/day, 50 rps API |
| Scale (design) | 1M devices, 100M messages/day, 2k rps API, horizontal sharding |
| Mobile | Cold start <2.5 s; crash-free sessions ≥99.5%; battery <5%/hour in voice mode |
| Security | OWASP ASVS L2; no critical/high findings at release |
| Privacy | Data minimization; per-tenant retention; deletion within 30 days of request |
| Accessibility | WCAG 2.2 AA for dashboard; TalkBack-complete app flows |
| Cost | LLM cost per active user <$0.50/month at V1 volumes; alert path mostly local |

---

## 10. Success metrics

**North star:** weekly confirmed actions completed by voice (capability executions,
replies, agent skills, ramp orders).

| Metric | Target |
|---|---|
| First-utterance success (known commands) | ≥95% |
| Voice task completion (multi-step) | ≥80% |
| Alert precision (user marks useful) | ≥90% |
| Time from message to alert | p95 <3 s |
| Connector truthful-state accuracy | 100% in audit sample |
| Agent skill success (OPAY scripted) | ≥90% |
| Money movements without confirmation | 0 |
| PIN/credential captures | 0 |
| 7-day retention (personal) | ≥40% |
| Support tickets per 100 users | <5 |

**Counter-metrics (must not regress):** false alerts, accidental actions,
battery drain, LLM spend per user, permission denial rate.

---

## 11. Risks and mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Android kills background voice | Core promise fails | Foreground service with `microphone` type, battery optimization guidance, watchdog, honest state |
| Speech recognition drops short words | Repeat commands | Partial stabilization, native fallback, T0 grammar, tune per device |
| Accessibility policy rejection | Store distribution blocked | Personal-first sideload; accessibility declaration; agent features gated and user-initiated |
| OPAY UI changes break skills | Agent fails | Tree-first observation, skill versioning, replay tests, vision fallback, fail-closed |
| Prompt injection from screen text | Unauthorized action | Treat screen text as data; fixed tool schema; confirmation for risky tools |
| Crypto / delegated trading | Regulatory and fraud exposure | Partner-of-record, exchange KYC, scoped trade-only tokens, withdrawal allowlist, limits, no custody, counsel review per corridor |
| Secret leakage | Breach | Envelope encryption, no secrets in logs, CI secret scan |
| LLM cost blowup | Margin | Cache, small model for routing, token caps, local T0/T1 |
| Single-founder bus factor | Delivery risk | Docs, tests, CI, reproducible builds |

---

## 12. Assumptions

- Android 10+ is the minimum; the owner's test device is Android 14.
- Groq provides tool calling; a deterministic fallback exists when the key is absent.
- Crypto providers supply hosted KYC and handle licensing in supported corridors.
- The owner supplies provider accounts and API keys; the repo contains none.
- English is the V1 language; Nigerian English and Pidgin are in the router test set.
- Sideload distribution for V1; Play Store review is a V1.5 gate.

---

## 13. Decisions already made (do not reopen without an ADR)

1. Personal-first, multi-tenant-ready.
2. OPAY agent: propose, user confirms. No autonomous money movement.
3. LLM provider: Groq, behind a provider-agnostic gateway.
4. Backend: FastAPI modular monolith, Postgres + Redis.
5. Crypto: partner exchanges with a one-time delegated link, partner-performed KYC,
   scoped trade tokens and no custody.
6. Connectors: first-party + generic HTTP/OpenAPI/MCP manifests.
7. Android: on-device execution; backend never drives accessibility directly.
8. Memory Vault: hashes only, testnet first.
