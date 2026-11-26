# 12 — Design Requirements

Status: build-ready
Reference: `VIGIL/ui-templates/vigil-terminal-app.html` is the visual source of truth
for the dashboard. The mobile app uses the same tokens and voice, adapted to touch.

Design intent: a calm, dense terminal for your life. Monospace labels, restrained
green, no decoration that does not carry information.

---

## 1. Design tokens

```css
--c-bg:            #0A0A0A;
--c-surface:       #111111;
--c-surface-2:     #161616;
--c-text:          #E0E0E0;
--c-text-secondary:#707070;
--c-accent:        #00FF41;
--c-accent-dim:    rgba(0,255,65,0.15);
--c-amber:         #FFB000;
--c-red:           #FF4444;
--c-border:        #222222;

--ff-mono: 'IBM Plex Mono', ui-monospace, monospace;
--ff-sans: 'IBM Plex Sans', system-ui, sans-serif;

--radius-sm: 4px;
--radius-md: 6px;
--space-1: 4px;  --space-2: 8px;  --space-3: 12px;
--space-4: 16px; --space-5: 24px; --space-6: 32px;
```

Usage rules:
- Green is for primary actions, live state and success. Never for body text.
- Amber is caution, permission missing, degraded. Red is failure or destructive.
- Borders are 1px `--c-border`; no shadows except a single hairline glow on focus.
- Radii never exceed 6px. No pills except status chips.
- No gradients, glassmorphism, illustrations or emoji in chrome.

---

## 2. Typography

| Role | Font | Size / weight | Case |
|---|---|---|---|
| Logo | mono | 15px / 600 | upper, 0.05em |
| View title | mono | 22px / 600 | sentence |
| Kicker | mono | 12px / 400 | upper, 0.1em |
| Body | sans | 14–15px / 400 | sentence |
| Label | mono | 11px / 400 | upper, 0.1em |
| Data value | mono | 22px / 600 | as-is |
| Code / address | mono | 13px / 400 | as-is, break-all |
| Chat message | sans | 15px / 400 | sentence |

Line height 1.5 for body, 1.2 for data. Max measure 68 characters.

---

## 3. Layout

### Dashboard (desktop/tablet)
- Fixed left nav 200px, content max 1200px, 24px gutters.
- Header: kicker + title, actions right-aligned.
- Overview: 4 stat cards in a row, then a two-column grid (2fr / 1fr).
- Lists use rows with a 40px leading icon square, name, subtitle, status chip.

### Mobile app
- 8pt grid, 16px side padding, 12px between cards.
- Bottom nav: Home, Messages, Voice (center, raised), Alerts, Settings.
- One primary action per screen, thumb-reachable, min 48×48dp.
- Voice button is the largest target on the screen (72dp) and never competes with a
  destructive control.

---

## 4. Screen specs

### 4.1 Login / pairing
- Centered 380px card, 32px padding, radius 6px.
- Logo, one-line subtitle, fields, primary button, a single hint line in amber.
- Errors appear under the field, 12px, red; never a toast alone.
- Pairing: 6 boxes, auto-advance, paste support, 5-minute countdown.

### 4.2 Overview
- Kicker "OVERVIEW", title, last-sync timestamp in mono secondary.
- Stat cards: Messages today, Alerts sent, Connectors active, Voice tasks.
- Each stat has a 24h delta; deltas are text (`+12`), not color alone.
- "Needs attention" block lists permission gaps and degraded connectors first.
- Empty state: one line + the primary action ("Connect your first source").

### 4.3 Connectors
- Row: icon, name, description, status chip, overflow menu.
- Chips: `ACTIVE` green, `PAUSED` secondary, `AUTH FAILED` amber, `REVOKED` red.
- Detail: auth panel, last sync, error reason, "Test" and "Pause" actions.
- Add flow: catalog → manifest/credentials → test → activate. Never skip the test.

### 4.4 Alerts
- Rule list with toggle, name, condition summary, delivery channels.
- Editor: condition builder (sender, keyword, group, quiet hours), then preview.
- Preview shows the exact text that will be spoken and pushed.
- Destructive: delete requires typing the rule name.

### 4.5 Messages
- Dense list: sender, snippet, time, source chip, unread dot.
- Group by conversation; no avatars required.
- Search is always visible on desktop, icon on mobile.
- Detail shows the message verbatim, with "Ask VIGIL" and "Reply" (hard confirm).

### 4.6 Voice console
- Center: animated waveform (only while listening), 2px bars, green.
- Live transcript in mono 15px, interim text at 60% opacity.
- State line: `LISTENING`, `THINKING`, `SPEAKING`, `WAITING FOR YOU`.
- Last action card shows the tool, args summary and result, with an "Undo" where the
  action is reversible.
- Errors are spoken and shown; the mic re-arms automatically after an error.
- Screen OCR command: explicit phrases such as "copy screen text" or "screenshot".
  Success shows only the character count and a clipboard icon; extracted text is
  never rendered in the console. Errors name the real cause (accessibility off,
  Android 11 required, secure screen, empty, busy, timeout).

### 4.7 Settings
- Sections: Account, Devices, Permissions, Voice, Privacy, Agent, Billing.
- Every permission row shows a live state, not a cached one.
- Voice: speed, voice picker, wake word, barge-in toggle.
- Privacy: retention, screenshot opt-in, export, delete.
- Agent: payment cap, allowlist, kill switch, session history.

---

## 5. Confirmation and trust UI

Confirmation card anatomy (money):
```
┌────────────────────────────────────┐
│ CONFIRM PAYMENT                    │
│ Buy 1GB data — OPAY                │
│                                    │
│ Amount      N500.00                │
│ Fee         N0.00                  │
│ To          MTN 0803•••1234        │
│ From        OPAY wallet            │
│                                    │
│ [ Cancel ]            [ Continue ] │
└────────────────────────────────────┘
```
Rules:
- Amount, fee, destination and provider are rendered verbatim from the server, never
  re-formatted by the client.
- `Continue` is a tap; voice "yes" is allowed only after the card has been visible for
  1 second.
- No auto-advance, no countdown that approves, no "don't ask again" for money.
- Crypto addresses are shown in full, mono 13px, break-all, with a copy button and a
  checksum indicator where supported.
- After the partner step, the result card shows the provider's reference id.

---

## 6. State design

Every screen defines five states: loading, empty, ready, degraded, error.

| State | Treatment |
|---|---|
| Loading | skeleton rows, no spinner-only screens |
| Empty | one sentence + one action |
| Degraded | amber banner with reason and a fix link |
| Error | red inline block, retry, and a stable error code |
| Offline | persistent bar "Offline — actions will queue" when queuing is safe |

Permission gaps are a first-class state, not an error. They read like:
"Microphone access is off. VIGIL can't hear you. Enable it." → one button.

---

## 7. Motion

- Duration 120–200 ms, ease-out. Nothing longer than 250 ms except the listening
  waveform.
- Waveform responds to input level; it stops immediately when listening stops.
- No parallax, no bouncing, no confetti.
- Respect `prefers-reduced-motion` / Android "Remove animations": replace movement with
  opacity changes.

---

## 8. Accessibility

- WCAG 2.2 AA: text contrast ≥ 4.5:1 (secondary text `#707070` on `#0A0A0A` is
  ≈ 4.6:1 — do not lighten it further).
- Every icon has a label; every status has text, not color alone.
- Focus ring: 2px green outline, 2px offset, visible on dark.
- TalkBack: logical order, announced state changes, confirmation card read as a group.
- Touch targets ≥ 48dp; voice button ≥ 72dp.
- Support 200% font scaling without clipping; mono data fields wrap.
- No time-limited interaction except the pairing code, which has a spoken countdown and
  a resend.

---

## 9. Copy and tone

- Short, literal, no hype. "Connected" only when a probe succeeded.
- Errors say what happened and what to do: "Telegram token rejected. Paste a new token
  from BotFather."
- Never blame the user. Never say "Oops".
- Money copy is exact: "Send N500 to ...", not "Send some money".
- Voice replies are one sentence by default, two at most, unless the user asks for
  detail.
- Nigerian English is the default locale; Pidgin is a tone option, not a separate
  translation. Keep numbers and currency explicit.

---

## 10. Component inventory

Buttons (primary/secondary/ghost/danger), input, textarea, select, toggle, checkbox,
radio, chip, status dot, card, stat card, list row, table, tabs, modal, drawer, toast,
inline banner, skeleton, empty state, error block, waveform, transcript line, tool
result card, confirmation card, permission row, code input, address display, countdown.

Each component has: default, hover/pressed, focus, disabled, loading and error states,
plus a documented accessibility label.

---

## 11. Screen-by-screen parity checklist

For each of the six dashboard views:
- [ ] Kicker and title match the reference copy.
- [ ] Colors and fonts come from tokens, no hardcoded hex outside the token file.
- [ ] Spacing follows the 4/8/12/16/24/32 scale.
- [ ] Every row has a visible status and an accessible label.
- [ ] Empty, loading and error states exist.
- [ ] Keyboard navigation reaches every control in visual order.
- [ ] At 1280px and at 390px the layout does not overflow or truncate data values.

---

## 12. Things that are explicitly not allowed

- Fake metrics, fake "live" dots, fake sync timestamps.
- A green check without a passing probe.
- Chat bubbles with AI personality quirks; VIGIL is a tool.
- Hidden destructive actions in overflow menus without confirmation.
- Auto-playing audio, including TTS, without a user-initiated session.
- Dark patterns around permissions or payments.
