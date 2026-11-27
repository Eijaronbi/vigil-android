# Vigil Android App — Real-Device QA Checklist

APK: `vigil-app-release.apk` (18 MB, sha256 `1e3ff44ece810abd2b669496b59a5d642641c31ad63a91ca2db25a6d36ade910`)
Package: `com.vigil.vigil_app` · v1.0.0 (1) · minSdk 24 · target 36

Install (phone, Termux):

```bash
pkg install android-tools   # only if adb is not present
termux-open /root/downloads/vigil-app-release.apk   # or copy to /sdcard and tap it
```

The release APK is signed with the **debug key** — install it directly (Android may warn
"unknown source"); it cannot be uploaded to the Play Store until a release keystore exists.

## Backend

The app needs a reachable backend URL. Two options:

1. **Same phone, local backend** — run the API on the phone's Termux and build with
   `--dart-define=VIGIL_API_BASE_URL=http://127.0.0.1:8000`.
2. **Hosted backend** — expose the VM backend over HTTPS (Tunnel/Cloudflare/ngrok) and build
   with `--dart-define=VIGIL_API_BASE_URL=https://<host>`.

Login: `demo@vigilapp.io` / `VigilDemo!2026` (seeded). The in-app dev sign-in form is only
compiled when the APK is built with `--dart-define=VIGIL_DEV_LOGIN=true`.

## Test steps

| # | Step | Expected |
| --- | --- | --- |
| 1 | Launch app, no network | Offline banner, mock dataset renders (not a blank app) |
| 2 | Launch app, backend reachable | Dashboard shows message count + connector tiles |
| 3 | Sign in with demo account | Dashboard/messages populate from the API |
| 4 | Messages tab | Seeded messages incl. "release checklist", sender "Boss" |
| 5 | Alerts tab | Alert list from `/api/alerts`; connect/disconnect a connector |
| 6 | Integrations tab | Connector cards from `/api/integrations` with connected state |
| 7 | Post a message | New message appears and survives an app restart (persisted in Postgres) |
| 8 | Kill the backend, reopen app | Falls back to mock data, no crash, no empty state |
| 9 | Pull-to-refresh / settings | Base URL editable, polling interval changeable |
| 10 | Airplane mode mid-session | UI keeps last data, reconnect restores live data |

## What to capture

Screenshots for each step, plus `adb logcat | grep -i vigil` when something misbehaves.

## Known limitations

- Polling interval defaults to 30 s for alerts; the WebSocket live feed needs a reverse proxy
  that supports upgrade headers.
- The backend enforces per-IP rate limits (120 req/min default, 600/min ingest). A NAT'd
  mobile carrier IP can therefore hit the limit; production should use per-user buckets.
- Debug-signed APK (no release keystore yet).
