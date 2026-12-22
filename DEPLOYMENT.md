# NOVA Messenger — Deployment Guide

## 1. Build-time API address (apps)

The app no longer reads a server address from the login screen. The API base URL is compiled into the app:

```
--dart-define=NOVA_SERVER_URL=https://api.example.com
```

`ApiClient.defaultServerUrl` (apps/nova_flutter/lib/data.dart):
- uses `NOVA_SERVER_URL` when it is defined at build time;
- falls back to `http://10.0.2.2:8787` on Android emulator and `http://127.0.0.1:8787` on desktop for local development only.

GitHub Actions (`build.yml`) takes the URL from:
1. the manual run input `server_url`, then
2. the repository variable `NOVA_SERVER_URL` (Settings -> Secrets and variables -> Actions -> Variables), then
3. the local LAN fallback.

Set the repository variable once to the public HTTPS address and run **Build apps**.

## 2. Backend configuration

Copy `.env.example` to `backend/.env` and set at least:

| Variable | Purpose |
|---|---|
| `NOVA_JWT_SECRET` | long random secret for tokens (required in production) |
| `PORT`, `HOST` | listen address (e.g. `8788`, `0.0.0.0` on a real server) |
| `PUBLIC_URL` | public HTTPS origin of the API |
| `NOVA_DB_PATH`, `NOVA_UPLOAD_DIR` | SQLite file and upload directory (use a persistent disk) |
| `NOVA_EMAIL_MODE` | `console` or `resend` |
| `NOVA_RESEND_API_KEY`, `NOVA_EMAIL_FROM` | email delivery key when mode is `resend` |
| `NOVA_REQUIRE_EMAIL_VERIFICATION` | `1` to force OTP verification (requires working email) |
| `NOVA_STUN_URLS` | comma-separated STUN URLs |
| `NOVA_TURN_URL`, `NOVA_TURN_USERNAME`, `NOVA_TURN_CREDENTIAL` | optional TURN relay for restrictive networks |
| `SVIX_API_KEY` | optional outbound webhooks (disabled when empty) |

When `NOVA_EMAIL_MODE=console` (or Resend is not configured) and `NOVA_REQUIRE_EMAIL_VERIFICATION` is not `1`, registration verifies the account immediately and login does not wait for an OTP. When real email delivery is configured, OTP verification is enabled automatically.

## 3. True cloud deployment (not done yet — needs an account)

The current backend is Node.js + `node:sqlite` + `ws` (persistent WebSocket). It needs a host that keeps a process and a persistent disk:

- **Render / Railway / Koyeb / Fly.io free web service**: deploy the `backend/` folder (`npm ci`, `npm start`), attach a persistent disk at `backend/data`, set the environment variables above, and point `NOVA_SERVER_URL` to the HTTPS URL of the service. A free plan may sleep after idle time and free disk size is limited.
- **Cloudflare Workers + D1 + R2 + Durable Objects**: this needs a separate port. The current code uses synchronous SQLite prepared statements and a Node HTTP/WS server, which do not run unchanged on Workers. A port must replace the database layer with D1 (async), move uploads to R2 and WebSocket hub state to Durable Objects. That port is not included in this repository yet.

To let me finish the real cloud deployment I need one of:
- a free account and API token for a Node host (Render/Railway/Koyeb/Fly), or
- a Cloudflare account API token (Workers Scripts + D1 + R2 + Durable Objects permissions) for the Cloudflare port.

No paid plan is required for either option, but free tiers have limits and may sleep.

## 4. Current temporary public endpoint (test only, unstable)

Public HTTPS/WSS was verified through a temporary reverse tunnel (Serveo) that forwarded to this computer. That tunnel is not usable as a default in the app:

- Serveo anonymous tunnels expire after 10 minutes and the address changes.
- localhost.run rotates the subdomain every few minutes.
- Cloudflare quick tunnel and bore.pub could not connect from this network (DNS SRV lookup / port timeout).

Therefore the latest APK/Windows build uses the LAN fallback `http://172.20.10.2:8787` (works when the phone and PC are on the same Wi-Fi and the PC server is running). For mobile-data use and for independence from this computer, a real host account is needed as described in section 3.
