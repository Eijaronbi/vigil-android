#!/usr/bin/env python3
import json
import os
import queue
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.abspath(__file__))
APK_CANDIDATES = [
    "/storage/emulated/0/Download/Vigil-v4-96b877c4.apk",
    "/storage/emulated/0/Download/Vigil.apk",
    os.path.join(ROOT, "downloads", "vigil-android-arm64.apk"),
]
HOST = os.environ.get("SITE_HOST", "127.0.0.1")
PORT = int(os.environ.get("SITE_PORT", "8082"))

SYSTEM_PROMPT = (
    "You are Vigil, the hands-free attention layer. You are speaking on the Vigil website, "
    "in a live demo of the voice assistant. Keep every reply short, natural and speakable: "
    "one to three sentences, no markdown, no lists, no emoji. "
    "What Vigil is: it watches the channels people already use (Telegram, WhatsApp, Gmail, X), "
    "decides what actually matters, speaks it out loud, and lets the user reply or act by voice: "
    "reply to a message, play a song from the phone's own library, open an app, place a call, "
    "or send a prompt to a connected coding agent server (opencode, Claude Code, Codex). "
    "Current status, be exact: the Android app is live today and can be downloaded on this page. "
    "The Chrome extension, Vigil for PC and Vigil for Car are coming soon, not available yet. "
    "The dashboard and connectors run on the user's own backend. "
    "If someone gives a phone command here, for example open WhatsApp or play a song, answer as a "
    "short demo of what Vigil would do on the phone, and be clear it is a demo on this page. "
    "Never invent features, prices, company names, or numbers. When unsure, say so plainly."
)


def load_env():
    env = {}
    path = os.path.join(ROOT, ".env")
    try:
        for raw in open(path, encoding="utf-8", errors="replace"):
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            v = v.strip().strip('"').strip("'")
            env[k.strip()] = v
    except OSError:
        pass
    for k in (
        "NVIDIA_API_KEY",
        "NVIDIA_API_KEY_2",
        "NVIDIA_FAST_MODEL",
        "NVIDIA_MODEL",
        "NVIDIA_BASE_URL",
        "GMI_API_KEY",
        "GMI_MODEL",
        "GMI_BASE_URL",
    ):
        if os.environ.get(k):
            env[k] = os.environ[k]
    return env


COOLDOWN_SECONDS = 90
_PROVIDER_COOLDOWN = {}


def provider_chain(env):
    chain = []
    base = env.get("NVIDIA_BASE_URL") or "https://integrate.api.nvidia.com/v1"
    deep = env.get("NVIDIA_MODEL") or "minimaxai/minimax-m3.1-flash"
    k1 = env.get("NVIDIA_API_KEY", "")
    k2 = env.get("NVIDIA_API_KEY_2", "")
    lightning = "nvidia/nemotron-3.5-lightning-30b-a3b"
    nano = "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning"
    if k1:
        chain.append({"name": "nvidia-minimax", "model": deep, "key": k1, "base": base, "timeout": 18, "thinking": None})
    if k1:
        chain.append({"name": "nvidia-lightning", "model": lightning, "key": k1, "base": base, "timeout": 25, "thinking": False})
    if k2:
        chain.append({"name": "nvidia-minimax-2", "model": deep, "key": k2, "base": base, "timeout": 18, "thinking": None})
    if k2:
        chain.append({"name": "nvidia-lightning-2", "model": lightning, "key": k2, "base": base, "timeout": 25, "thinking": False})
    if k1:
        chain.append({"name": "nvidia-nano", "model": nano, "key": k1, "base": base, "timeout": 25, "thinking": False})
    gmi = env.get("GMI_API_KEY", "")
    if gmi:
        chain.append(
            {
                "name": "gmi-minimax",
                "model": env.get("GMI_MODEL") or "MiniMaxAI/MiniMax-M3",
                "key": gmi,
                "base": env.get("GMI_BASE_URL") or "https://api.gmi-serving.com/v1",
                "timeout": 25,
                "thinking": None,
            }
        )
    return chain


def _call_one(p, messages):
    body = {
        "model": p["model"],
        "messages": messages,
        "temperature": 0.6,
        "max_tokens": 400,
        "stream": False,
    }
    if p.get("thinking") is False:
        body["chat_template_kwargs"] = {"enable_thinking": False}
    req = urllib.request.Request(
        p["base"].rstrip("/") + "/chat/completions",
        data=json.dumps(body).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": "Bearer " + p["key"],
            "Accept": "application/json",
        },
        method="POST",
    )
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=p["timeout"]) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="replace"))
        choices = data.get("choices") or []
        text = ""
        if choices:
            msg = choices[0].get("message") or {}
            text = (msg.get("content") or "").strip()
        if text:
            return {
                "reply": text,
                "provider": p["name"],
                "model": p["model"],
                "latency_ms": int((time.time() - t0) * 1000),
            }, None
        return None, "empty reply"
    except urllib.error.HTTPError as e:
        detail = ""
        try:
            detail = e.read().decode("utf-8", errors="replace")[:200]
        except Exception:
            pass
        return None, "http %s %s" % (e.code, detail)
    except Exception as e:
        return None, (type(e).__name__ + ": " + str(e))[:200]


def call_llm(env, messages):
    now = time.time()
    chain = [p for p in provider_chain(env) if _PROVIDER_COOLDOWN.get(p["name"], 0) <= now]
    if not chain:
        return None, {"error": "no provider available"}
    results = queue.Queue()
    pending = 0

    def worker(p):
        res, err = _call_one(p, messages)
        if res is None:
            _PROVIDER_COOLDOWN[p["name"]] = time.time() + COOLDOWN_SECONDS
        else:
            _PROVIDER_COOLDOWN.pop(p["name"], None)
        results.put((p["name"], res, err))

    last = None
    first = True
    for p in chain:
        threading.Thread(target=worker, args=(p,), daemon=True).start()
        pending += 1
        head_start = 1.2 if first else 0.6
        first = False
        wait_until = time.time() + head_start
        while pending and time.time() < wait_until:
            try:
                item = results.get(timeout=max(0.05, wait_until - time.time()))
            except queue.Empty:
                break
            pending -= 1
            if item[1]:
                return item[1], None
            last = {"provider": item[0], "error": item[2]}
            break
    while pending:
        try:
            item = results.get(timeout=30)
        except queue.Empty:
            break
        pending -= 1
        if item[1]:
            return item[1], None
        last = {"provider": item[0], "error": item[2]}
    return None, last or {"error": "all providers failed"}


class SiteHandler(SimpleHTTPRequestHandler):
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".html": "text/html; charset=utf-8",
        ".js": "application/javascript; charset=utf-8",
        ".css": "text/css; charset=utf-8",
        ".json": "application/json; charset=utf-8",
        ".svg": "image/svg+xml",
        ".apk": "application/vnd.android.package-archive",
    }

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def _json(self, code, payload):
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(raw)

    def _apk(self):
        path = next((p for p in APK_CANDIDATES if os.path.exists(p)), None)
        if not path:
            self.send_error(404, "APK not found")
            return
        size = os.path.getsize(path)
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.android.package-archive")
        self.send_header("Content-Length", str(size))
        self.send_header("Content-Disposition", 'attachment; filename="Vigil.apk"')
        self.end_headers()
        with open(path, "rb") as f:
            while True:
                chunk = f.read(256 * 1024)
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except BrokenPipeError:
                    break

    def do_GET(self):
        if self.path.split("?")[0] in ("/download/android.apk", "/Vigil.apk"):
            self._apk()
            return
        if self.path.split("?")[0] == "/api/site/health":
            env = load_env()
            self._json(
                200,
                {
                    "ok": True,
                    "providers": [p["name"] for p in provider_chain(env)],
                    "apk": next((p for p in APK_CANDIDATES if os.path.exists(p)), None),
                },
            )
            return
        super().do_GET()

    def do_POST(self):
        if self.path.split("?")[0] != "/api/site/agent":
            self._json(404, {"error": "not found"})
            return
        length = int(self.headers.get("Content-Length") or 0)
        if length > 200000:
            self._json(413, {"error": "payload too large"})
            return
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw.decode("utf-8", errors="replace"))
        except Exception:
            self._json(400, {"error": "invalid json"})
            return
        msgs = body.get("messages")
        if not isinstance(msgs, list) or not msgs:
            text = str(body.get("text") or "").strip()
            if not text:
                self._json(400, {"error": "messages or text required"})
                return
            msgs = [{"role": "user", "content": text}]
        clean = []
        for m in msgs[-12:]:
            if not isinstance(m, dict):
                continue
            role = str(m.get("role") or "user")
            if role not in ("user", "assistant"):
                role = "user"
            content = str(m.get("content") or "").strip()[:4000]
            if content:
                clean.append({"role": role, "content": content})
        if not clean:
            self._json(400, {"error": "empty conversation"})
            return
        messages = [{"role": "system", "content": SYSTEM_PROMPT}] + clean
        env = load_env()
        result, err = call_llm(env, messages)
        if result is None:
            self._json(502, {"error": "agent unavailable", "detail": err})
            return
        self._json(200, result)


def main():
    os.chdir(ROOT)
    srv = ThreadingHTTPServer((HOST, PORT), SiteHandler)
    sys.stderr.write("vigil site on http://%s:%d\n" % (HOST, PORT))
    sys.stderr.flush()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
