import makeWASocket, { Browsers, useMultiFileAuthState, makeCacheableSignalKeyStore, fetchLatestBaileysVersion } from "@whiskeysockets/baileys";
import pino from "pino";
const logger = pino({ level: "silent" });
const dir = "/data/home/wa-auth-test2";
const { state, saveCreds } = await useMultiFileAuthState(dir);
const { version } = await fetchLatestBaileysVersion();
console.log("latest version", version);
const sock = makeWASocket({
  version,
  auth: {
    creds: state.creds,
    keys: makeCacheableSignalKeyStore(state.keys, logger),
  },
  printQRInTerminal: false,
  browser: Browsers.ubuntu("Chrome"),
  connectTimeoutMs: 30000,
  keepAliveIntervalMs: 25000,
});
sock.ev.on("connection.update", async (u) => {
  console.log("UPDATE", JSON.stringify({ connection: u.connection, qr: u.qr ? u.qr.slice(0, 50) : null, lastDisconnect: u.lastDisconnect?.error?.message }));
});
sock.ev.on("creds.update", () => saveCreds());
setTimeout(() => { console.log("done"); process.exit(0); }, 30000);
