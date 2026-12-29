import makeWASocket, { Browsers, useMultiFileAuthState } from "@whiskeysockets/baileys";
import path from "node:path";
const dir = "/data/home/wa-auth-test";
const { state, saveCreds } = await useMultiFileAuthState(dir);
const sock = makeWASocket({
  auth: { state, creds: state.creds, keys: state.keys },
  printQRInTerminal: false,
  browser: Browsers.ubuntu("Chrome"),
});
sock.ev.on("connection.update", async (u) => {
  console.log("UPDATE", JSON.stringify({ connection: u.connection, qr: u.qr ? u.qr.slice(0, 40) : null, lastDisconnect: u.lastDisconnect?.error?.message }));
});
sock.ev.on("creds.update", () => saveCreds());
setTimeout(() => { console.log("done"); process.exit(0); }, 25000);
