# wa-bridge

The WhatsApp sidecar for Vigil. It keeps one WhatsApp session per user, the
way WhatsApp Web does, and lets the backend read and send messages for them.

It is a separate process on purpose: WhatsApp lives in Node (Baileys), Vigil
lives in Python. The backend never talks to WhatsApp directly, it talks to this
bridge over HTTP.

## Running it

```bash
cd wa-bridge
npm install
node src/server.js
```

It listens on `http://127.0.0.1:3200` by default. `WA_BRIDGE_PORT` and
`WA_BRIDGE_HOST` change that. The backend reaches it through
`settings.wa_bridge_url` (`WA_BRIDGE_URL` in the environment), which defaults to
the same address.

Sessions are stored in `auth/<sid>/`, one directory per user. `sid` is the
Vigil user id. Nothing is shared between two sids.

## Linking a phone

Two ways, both verified live:

- **QR code** — `POST /connect` returns `qr_data_url`, a PNG as a data URL. The
  app shows it in a sheet and polls until the phone is linked.
- **Pairing code** — `POST /connect` also returns `pairing_code`, eight
  characters. On the phone: WhatsApp → Linked devices → Link with phone number.

Either way the session is written to `auth/<sid>/` and the session survives a
restart of the bridge.

## Endpoints

| Method | Path | Body | Does |
|---|---|---|---|
| GET | `/health` | | `{"ok":true,"sessions":0}` |
| POST | `/connect` | `{sid, pairing_code?}` | start or resume a session, returns the QR and the pairing code |
| GET | `/qr` | `?sid=` | a fresh QR for an existing session |
| POST | `/webhook` | `{sid, url}` | where inbound messages are posted |
| GET | `/status` | `?sid=` | connection state, linked phone number |
| POST | `/send` | `{sid, to, text}` | send a message, paced like a human |
| POST | `/chats` | `{sid}` | recent chats with unread counts |
| POST | `/messages` | `{sid, chat?, limit?}` | messages of one chat, or the whole session |
| POST | `/read` | `{sid, chat}` | mark a chat read |
| POST | `/resolve` | `{sid, name}` | name to chat id |
| POST | `/disconnect` | `{sid}` | log out and clear the session |

Every endpoint except `/health` needs a `sid`. An unknown `sid` returns 404 and
an expired session returns 401, which tells the app to show the QR again.

## Inbound messages

The bridge posts every new message to the webhook the backend registered:

```json
{
  "sid": "42",
  "source": "whatsapp",
  "text": "are you coming?",
  "sender_name": "David Paul",
  "group_name": null,
  "chat": "4915112345678@s.whatsapp.net",
  "message_id": "BAE5...",
  "timestamp": "2026-12-06T09:12:44Z"
}
```

The backend receives it at `POST /api/whatsapp/baileys/inbound`.

## Sending

Sends are not instant. The bridge shows the typing presence, waits a little per
character, and only then sends, so the message does not look like a bot.

## Notes

- The Baileys handshake needs the latest protocol version and a cacheable
  signal key store. Without both, the socket fails at registration and no QR
  is produced.
- The protocol version is read live from `https://web.whatsapp.com/sw.js`.
  Baileys' own `fetchLatestBaileysVersion` is only the second choice, because
  the GitHub file it reads now answers 404 and falls back to a stale version.
  WhatsApp rejects a stale version with `405 Method Not Allowed` during
  registration, which looks like a dead QR.
- `@whiskeysockets/baileys` is the only heavy dependency. The bridge runs on
  Node 20 or newer.
