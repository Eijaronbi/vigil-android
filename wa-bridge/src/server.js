import { serializeBySession } from './session-queue.js';
import express from 'express';
import pino from 'pino';
import QRCode from 'qrcode';
import makeWASocket, {
  Browsers,
  fetchLatestBaileysVersion,
  fetchLatestWaWebVersion,
  makeCacheableSignalKeyStore,
  useMultiFileAuthState,
} from '@whiskeysockets/baileys';
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const AUTH_ROOT = path.join(here, '..', 'auth');
const PORT = Number(process.env.WA_BRIDGE_PORT || 3200);
const HOST = process.env.WA_BRIDGE_HOST || '127.0.0.1';
const MAX_MESSAGES = Number(process.env.WA_BRIDGE_MAX_MESSAGES || 500);
const log = pino({ level: process.env.WA_BRIDGE_LOG_LEVEL || 'info' });

const app = express();
app.use(express.json({ limit: '2mb' }));

const sessions = new Map();
const schedule = serializeBySession();

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function sidOf(value) {
  const raw = String(value ?? '').trim();
  if (!raw) return null;
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(raw)) return null;
  return raw;
}

function extractText(message) {
  if (!message) return '';
  if (message.conversation) return String(message.conversation);
  if (message.extendedTextMessage?.text) return String(message.extendedTextMessage.text);
  if (message.imageMessage?.caption) return String(message.imageMessage.caption);
  if (message.videoMessage?.caption) return String(message.videoMessage.caption);
  if (message.documentMessage?.caption) return String(message.documentMessage.caption);
  if (message.buttonsResponseMessage?.selectedButtonId) {
    return String(message.buttonsResponseMessage.selectedButtonId);
  }
  if (message.listResponseMessage?.singleSelectReply?.selectedRowId) {
    return String(message.listResponseMessage.singleSelectReply.selectedRowId);
  }
  if (message.templateButtonReplyMessage?.selectedId) {
    return String(message.templateButtonReplyMessage.selectedId);
  }
  if (message.reactionMessage?.text) return `[reacted ${message.reactionMessage.text}]`;
  return '';
}

function chatEntry(session, jid) {
  let entry = session.chats.get(jid);
  if (!entry) {
    entry = {
      id: jid,
      name: jid.replace(/@.*$/, ''),
      is_group: jid.endsWith('@g.us'),
      unread: 0,
      last_message: '',
      last_timestamp: null,
    };
    session.chats.set(jid, entry);
  }
  return entry;
}

function contactName(session, jid) {
  const number = jid.replace(/@.*$/, '');
  return session.contacts.get(number) || session.contacts.get(jid) || null;
}

function resolveTarget(session, target) {
  const raw = String(target ?? '').trim();
  if (!raw) return null;
  if (raw.includes('@')) return raw;
  if (/^\+?\d[\d\s().-]{5,}$/.test(raw)) {
    return `${raw.replace(/\D/g, '')}@s.whatsapp.net`;
  }
  const needle = raw.toLowerCase();
  const candidates = [];
  for (const [jid, entry] of session.chats) {
    if (jid.endsWith('@g.us')) continue;
    const label = entry.name || contactName(session, jid) || jid;
    candidates.push({ jid, label });
  }
  for (const [number, name] of session.contacts) {
    candidates.push({ jid: `${number}@s.whatsapp.net`, label: name });
  }
  const exact = candidates.find((item) => item.label.toLowerCase() === needle);
  if (exact) return exact.jid;
  const starts = candidates.find((item) => item.label.toLowerCase().startsWith(needle));
  if (starts) return starts.jid;
  const partial = candidates.find((item) => item.label.toLowerCase().includes(needle));
  if (partial) return partial.jid;
  return null;
}

async function displayName(session, sock, message, jid, isGroup) {
  if (message.key?.fromMe) {
    return contactName(session, jid) || 'Me';
  }
  if (isGroup) {
    const known = session.chats.get(jid);
    if (known?.name && known.name !== jid.replace(/@.*$/, '')) return known.name;
    try {
      const meta = await sock.groupMetadata(jid);
      if (meta?.subject) {
        const entry = chatEntry(session, jid);
        entry.name = meta.subject;
        entry.participants = Array.isArray(meta.participants)
          ? meta.participants.length
          : undefined;
        return meta.subject;
      }
    } catch (err) {
      log.debug({ jid, err: String(err) }, 'group metadata unavailable');
    }
    return known?.name || jid.replace(/@.*$/, '');
  }
  if (message.pushName) return String(message.pushName);
  return contactName(session, jid) || jid.replace(/@.*$/, '');
}

async function forwardInbound(session, record) {
  if (!session.webhookUrl) return;
  const payload = {
    sid: session.sid,
    source: 'whatsapp',
    text: record.text,
    sender_name: record.sender_name,
    group_name: record.chat_name,
    chat: record.chat,
    message_id: record.id,
    timestamp: record.timestamp,
  };
  try {
    await fetch(session.webhookUrl, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(8000),
    });
  } catch (err) {
    log.warn({ sid: session.sid, err: String(err) }, 'inbound webhook failed');
  }
}

function storeMessage(session, record) {
  session.messages.push(record);
  while (session.messages.length > MAX_MESSAGES) session.messages.shift();
  const entry = chatEntry(session, record.chat);
  entry.last_message = record.text;
  entry.last_timestamp = record.timestamp;
  if (!record.from_me) entry.unread = (entry.unread || 0) + 1;
}

const FALLBACK_VERSION = [2, 3000, 1057607588];

async function latestVersion() {
  try {
    const live = await fetchLatestWaWebVersion();
    if (live?.isLatest && live.version) return live.version;
  } catch (err) {
    log.debug({ err: String(err) }, 'wa web version unavailable');
  }
  try {
    const known = await fetchLatestBaileysVersion();
    if (known?.version) return known.version;
  } catch (err) {
    log.debug({ err: String(err) }, 'baileys version unavailable');
  }
  return FALLBACK_VERSION;
}

async function connectSocket(session) {
  const socketLogger = pino({ level: process.env.WA_BRIDGE_SOCKET_LOG || 'silent' });
  const version = await latestVersion();
  const sock = makeWASocket({
    version,
    auth: {
      creds: session.state.creds,
      keys: makeCacheableSignalKeyStore(session.state.keys, socketLogger),
    },
    logger: socketLogger,
    printQRInTerminal: false,
    browser: Browsers.ubuntu('Chrome'),
    syncFullHistory: false,
    markOnlineOnConnect: false,
    connectTimeoutMs: 30000,
    keepAliveIntervalMs: 25000,
  });
  session.sock = sock;

  sock.ev.on('creds.update', async () => {
    try {
      await session.saveCreds();
    } catch (err) {
      log.warn({ sid: session.sid, err: String(err) }, 'creds save failed');
    }
  });

  sock.ev.on('connection.update', async (update) => {
    if (session.sock !== sock || session.loggedOut) return;
    const { connection, qr, lastDisconnect } = update || {};
    if (qr) {
      try {
        session.qrDataUrl = await QRCode.toDataURL(qr, { width: 512, margin: 2 });
      } catch (err) {
        session.qrDataUrl = null;
      }
      session.status = 'pending';
    }
    if (connection === 'open') {
      session.linked = true;
      session.status = 'linked';
      session.qrDataUrl = null;
      session.phone_number = sock.user?.id?.split(':')[0] || null;
      log.info({ sid: session.sid }, 'whatsapp linked');
    }
    if (connection === 'close') {
      session.linked = false;
      session.status = 'closed';
      const code = lastDisconnect?.error?.output?.statusCode;
      if (code === 401) {
        session.loggedOut = true;
        log.warn({ sid: session.sid }, 'whatsapp logged out, relink required');
      } else {
        setTimeout(() => {
          schedule(session.sid, async () => {
            if (sessions.get(session.sid) === session && session.sock === sock && !session.linked && !session.loggedOut) {
              await connectSocket(session);
            }
          }).catch((err) => {
            log.warn({ sid: session.sid, err: String(err) }, 'reconnect failed');
          });
        }, 3000);
      }
    }
  });

  sock.ev.on('contacts.upsert', ({ contacts }) => {
    for (const contact of contacts || []) {
      if (!contact?.id) continue;
      session.contacts.set(contact.id, contact.name || contact.notify || contact.id);
      const entry = chatEntry(session, contact.id.includes('@') ? contact.id : `${contact.id}@s.whatsapp.net`);
      if (!entry.name || entry.name === entry.id.replace(/@.*$/, '')) {
        entry.name = contact.name || contact.notify || entry.name;
      }
    }
  });

  sock.ev.on('chats.set', ({ chats }) => {
    for (const chat of chats || []) {
      if (!chat?.id) continue;
      const entry = chatEntry(session, chat.id);
      if (chat.name) entry.name = chat.name;
      if (chat.unreadCount) entry.unread = chat.unreadCount;
    }
  });

  sock.ev.on('messages.upsert', async ({ messages }) => {
    for (const message of messages || []) {
      const text = extractText(message?.message);
      if (!text) continue;
      const jid = message.key?.remoteJid || '';
      if (!jid) continue;
      const isGroup = jid.endsWith('@g.us');
      const name = await displayName(session, sock, message, jid, isGroup);
      const seconds = Number(message.messageTimestamp?.seconds || 0);
      const record = {
        id: message.key?.id || `${Date.now()}`,
        chat: jid,
        chat_name: isGroup ? name : name,
        sender_name: message.key?.fromMe ? 'Me' : name,
        sender_jid: message.participant || (message.key?.fromMe ? 'me' : jid),
        text,
        timestamp: seconds
          ? new Date(seconds * 1000).toISOString()
          : new Date().toISOString(),
        from_me: Boolean(message.key?.fromMe),
        is_group: isGroup,
        source: 'whatsapp',
      };
      storeMessage(session, record);
      await forwardInbound(session, record);
    }
  });
}

async function requestPairing(session, phone) {
  const deadline = Date.now() + 15000;
  while (Date.now() < deadline) {
    if (session.sock && !session.loggedOut) {
      try {
        const code = await session.sock.requestPairingCode(phone);
        if (code) {
          session.pairingCode = code;
          session.qrDataUrl = null;
          session.status = 'pending';
          return code;
        }
      } catch (err) {
        log.debug({ sid: session.sid, err: String(err) }, 'pairing code retry');
      }
    }
    await sleep(1000);
  }
  return null;
}

function startSession(sid, options = {}) {
  return schedule(sid, () => startExclusive(sid, options));
}

async function startExclusive(sid, options) {
  const existing = sessions.get(sid);
  if (existing && !existing.loggedOut) {
    if (options.pairing_code && existing.sock && !existing.linked) {
      await requestPairing(existing, options.pairing_code);
    }
    return existing;
  }

  const dir = path.join(AUTH_ROOT, sid);
  fs.mkdirSync(dir, { recursive: true });
  const { state, saveCreds } = await useMultiFileAuthState(dir);
  const session = {
    sid,
    state,
    saveCreds,
    sock: null,
    linked: false,
    loggedOut: false,
    status: 'pending',
    pairingCode: null,
    qrDataUrl: null,
    webhookUrl: existing?.webhookUrl || null,
    phone_number: null,
    messages: [],
    chats: new Map(),
    contacts: new Map(),
  };
  sessions.set(sid, session);
  try {
    await connectSocket(session);
  } catch (err) {
    sessions.delete(sid);
    throw err;
  }
  if (options.pairing_code && session.sock) {
    await requestPairing(session, options.pairing_code);
  }
  return session;
}

async function waitForLogin(session, timeoutMs = 12000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (session.qrDataUrl || session.pairingCode || session.linked) return true;
    await sleep(250);
  }
  return false;
}

function publicState(session) {
  return {
    state: session.status,
    linked: session.linked,
    pairing_code: session.pairingCode,
    qr_data_url: session.qrDataUrl,
    phone_number: session.phone_number,
    webhook: session.webhookUrl,
    chats: session.chats.size,
    messages: session.messages.length,
  };
}

app.get('/health', (_req, res) => {
  res.json({ ok: true, sessions: sessions.size });
});

app.post('/connect', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  try {
    const session = await startSession(sid, {
      pairing_code: req.body?.pairing_code || req.body?.phone,
    });
    await waitForLogin(session);
    res.json(publicState(session));
  } catch (err) {
    log.error({ sid, err: String(err) }, 'connect failed');
    res.status(500).json({ error: String(err) });
  }
});

app.get('/qr', async (req, res) => {
  const sid = sidOf(req.query?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  try {
    const session = await startSession(sid);
    await waitForLogin(session, 4000);
    res.json({ qr_data_url: session.qrDataUrl, pairing_code: session.pairingCode, state: session.status });
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

app.post('/webhook', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  try {
    const session = await startSession(sid);
    session.webhookUrl = req.body?.url ? String(req.body.url) : null;
    res.json({ ok: true, webhook: session.webhookUrl });
  } catch (err) {
    res.status(500).json({ error: String(err) });
  }
});

app.get('/status', async (req, res) => {
  const sid = sidOf(req.query?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  const session = sessions.get(sid);
  if (!session) {
    res.json({ state: 'not_started', linked: false });
    return;
  }
  res.json(publicState(session));
});

app.post('/send', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  const text = String(req.body?.text ?? '');
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  if (!text.trim()) {
    res.status(400).json({ error: 'empty text' });
    return;
  }
  try {
    const session = await startSession(sid);
    if (!session.linked || !session.sock) {
      res.status(409).json({ error: 'whatsapp is not linked' });
      return;
    }
    const jid = resolveTarget(session, req.body?.to);
    if (!jid) {
      res.status(404).json({ error: `unknown chat: ${req.body?.to}` });
      return;
    }
    const sock = session.sock;
    try {
      await sock.sendPresenceUpdate('composing', jid);
    } catch (err) {
      log.debug({ sid, err: String(err) }, 'presence failed');
    }
    await sleep(Math.min(4500, Math.max(700, text.length * 45)));
    try {
      await sock.sendPresenceUpdate('paused', jid);
    } catch (err) {
      log.debug({ sid, err: String(err) }, 'presence failed');
    }
    const sent = await sock.sendMessage(jid, { text });
    const record = {
      id: sent?.key?.id || `${Date.now()}`,
      chat: jid,
      chat_name: session.chats.get(jid)?.name || jid.replace(/@.*$/, ''),
      sender_name: 'Me',
      sender_jid: 'me',
      text,
      timestamp: new Date().toISOString(),
      from_me: true,
      is_group: jid.endsWith('@g.us'),
      source: 'whatsapp',
    };
    storeMessage(session, record);
    res.json({ ok: true, id: record.id, to: jid, timestamp: record.timestamp });
  } catch (err) {
    log.error({ sid, err: String(err) }, 'send failed');
    res.status(500).json({ error: String(err) });
  }
});

app.post('/messages', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  const session = sessions.get(sid);
  if (!session) {
    res.json({ messages: [] });
    return;
  }
  const chat = req.body?.chat ? String(req.body.chat) : null;
  const limit = Math.min(Math.max(Number(req.body?.limit || 25), 1), 200);
  let messages = session.messages;
  if (chat) {
    const jid = resolveTarget(session, chat);
    messages = session.messages.filter((item) => item.chat === jid || item.chat === chat);
  }
  res.json({ messages: messages.slice(-limit).reverse() });
});

app.post('/chats', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  const session = sessions.get(sid);
  if (!session) {
    res.json({ chats: [] });
    return;
  }
  const chats = [...session.chats.values()]
    .map((entry) => ({
      id: entry.id,
      name: entry.name,
      is_group: Boolean(entry.is_group),
      unread: entry.unread || 0,
      last_message: entry.last_message || '',
      last_timestamp: entry.last_timestamp || null,
    }))
    .sort((a, b) => String(b.last_timestamp || '').localeCompare(String(a.last_timestamp || '')));
  res.json({ chats });
});

app.post('/read', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  const session = sessions.get(sid);
  if (!session) {
    res.json({ ok: true });
    return;
  }
  const chat = req.body?.chat ? String(req.body.chat) : null;
  const jid = chat ? resolveTarget(session, chat) : null;
  for (const entry of session.chats.values()) {
    if (!jid || entry.id === jid) entry.unread = 0;
  }
  res.json({ ok: true });
});

app.post('/resolve', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  const session = sessions.get(sid);
  if (!session) {
    res.json({ resolved: null });
    return;
  }
  const jid = resolveTarget(session, req.body?.to);
  res.json({
    resolved: jid,
    name: jid ? session.chats.get(jid)?.name || contactName(session, jid) || null : null,
  });
});

app.post('/disconnect', async (req, res) => {
  const sid = sidOf(req.body?.sid);
  if (!sid) {
    res.status(400).json({ error: 'invalid sid' });
    return;
  }
  await schedule(sid, () => disconnectSession(sid));
  res.json({ ok: true });
});

async function disconnectSession(sid) {
  const session = sessions.get(sid);
  if (!session) return;
  try {
    if (session.sock) await session.sock.logout();
  } catch (err) {
    log.warn({ sid, err: String(err) }, 'logout failed');
  }
  session.linked = false;
  session.loggedOut = true;
  session.status = 'disconnected';
  sessions.delete(sid);
}

app.listen(PORT, HOST, () => {
  log.info({ port: PORT, auth_root: AUTH_ROOT }, 'wa-bridge listening');
});
