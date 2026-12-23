# NOVA Messenger — Deployment Guide

## 1. Build-time API address (apps)

The app does not read a server address from the login screen. The API base URL is compiled into the app:

```
--dart-define=NOVA_SERVER_URL=https://api.example.com
```

`ApiClient.defaultServerUrl` (apps/nova_flutter/lib/data.dart):
- uses `NOVA_SERVER_URL` when it is defined at build time;
- falls back to `http://10.0.2.2:8787` on Android emulator and `http://127.0.0.1:8787` on desktop for local development.

GitHub Actions (`build.yml`) takes the URL from:
1. the manual run input `server_url`, then
2. the repository variable `NOVA_SERVER_URL` (Settings -> Secrets and variables -> Actions -> Variables), then
3. the local LAN fallback.

Set the repository variable once to the public HTTPS address and run **Build apps**.

## 2. Backend configuration

Copy `.env.example` to `backend/.env` (or set these as environment variables on the host):

| Variable | Purpose |
|---|---|
| `NOVA_JWT_SECRET` | long random secret for tokens (required in production) |
| `PORT`, `SERVER_PORT`, `HOST` | listen address. `PORT` wins; `SERVER_PORT` is used when the host assigns the port (Bot-Hosting); `0.0.0.0` on a server |
| `PUBLIC_URL` | public HTTPS origin of the API |
| `NOVA_DB_PATH`, `NOVA_UPLOAD_DIR` | SQLite file and upload directory (put both on a persistent disk) |
| `NOVA_EMAIL_MODE` | `console` or `resend` |
| `NOVA_RESEND_API_KEY`, `NOVA_EMAIL_FROM` | email delivery key when mode is `resend` |
| `NOVA_REQUIRE_EMAIL_VERIFICATION` | `1` to force OTP verification (needs working email) |
| `NOVA_STUN_URLS` | comma-separated STUN URLs |
| `NOVA_TURN_URL`, `NOVA_TURN_USERNAME`, `NOVA_TURN_CREDENTIAL` | optional TURN relay for restrictive networks |
| `SVIX_API_KEY` | optional outbound webhooks (disabled when empty) |

When `NOVA_EMAIL_MODE=console` (or Resend is not configured) and `NOVA_REQUIRE_EMAIL_VERIFICATION` is not `1`, registration verifies the account immediately.

## 3. Live cloud deployment (Bot-Hosting.net, free plan)

The backend is deployed and running on **Bot-Hosting.net** (free plan, no card):

| Item | Value |
|---|---|
| Public HTTPS / WSS base URL | `https://nova-messenger.apps.bot-hosting.cloud` |
| Canonical URL (same app) | `https://yx37gczgu3.apps.bot-hosting.cloud` |
| Deployment id | `14fc7d9e-e441-412d-a1a7-f50202f0fce8` (account `MobinKalantari`, project `nova-backend`) |
| Source | GitHub `MobinKalantari/nova-messenger`, branch `main` |
| Runtime | Node.js 24 |
| Start command | `npm --prefix backend install --omit=dev --no-fund --no-audit && node backend/src/server.js` |
| Entry file | `backend/src/server.js` |
| Data (persistent) | `/home/container/backend/data/nova.sqlite` and `/home/container/backend/data/uploads` |
| Resources | 256 MB RAM, 25% CPU, 512 MB disk (free pool) |
| Dashboard | https://bot-hosting.net/dash (GitHub login) |

Environment variables set in the panel: `NODE_ENV=production`, `NOVA_JWT_SECRET` (secret), `NOVA_EMAIL_MODE=console`, `NOVA_REQUIRE_EMAIL_VERIFICATION=0`, `NOVA_DEV_CODES=0`, `NOVA_DB_PATH=/home/container/backend/data/nova.sqlite`, `NOVA_UPLOAD_DIR=/home/container/backend/data/uploads`, `PUBLIC_URL=https://nova-messenger.apps.bot-hosting.cloud`.

**Free plan maintenance:** the owner must open **Billing** in the panel and click **Renew free plan** every 4 days (browser only, about 10 seconds). The 4-day cycle starts when the deployment is created.

The API can drive this deployment with the account API key (Settings -> Developer -> API keys, scope `All`): `POST https://bot-hosting.net/api/v1/deployments/14fc7d9e-e441-412d-a1a7-f50202f0fce8/power {"action":"restart"}` etc. Helper scripts used for the first deploy are in `dist/tools/bh_create.mjs`, `bh_setup.mjs` (local only, not in git).

Health check: `GET https://nova-messenger.apps.bot-hosting.cloud/health`. Full probe: `node dist/tools/verify_cloud.mjs https://nova-messenger.apps.bot-hosting.cloud`.

Apps are built with `server_url = https://nova-messenger.apps.bot-hosting.cloud` (workflow input, or set the repository variable `NOVA_SERVER_URL` once so every later run uses it).

### Alternative free options (not used)

#### Northflank (free credits include volumes; now asks for a card)
Northflank's free tier gives up to $20 of resources (2 services, volumes billed at about $0.12/GiB/month, well inside the credit) and keeps a volume across restarts:

1. Create a free account at https://app.northflank.com/signup and a project.
2. **Create Service -> Build from Git** -> connect `MobinKalantari/nova-messenger`, branch `main`, build type **Dockerfile**, build context `backend`, Dockerfile path `backend/Dockerfile`.
3. Port: add HTTP port `8787` (public). Health check path `/health`.
4. **Volumes**: add a volume mounted at `/app/data` (for example 1 GiB).
5. Environment variables: `NODE_ENV=production`, `NOVA_JWT_SECRET=<long random>`, `NOVA_EMAIL_MODE=console`, `NOVA_REQUIRE_EMAIL_VERIFICATION=0`, `NOVA_DB_PATH=/app/data/nova.sqlite`, `NOVA_UPLOAD_DIR=/app/data/uploads`, `PUBLIC_URL=https://<your-domain>`. (`PORT` is set by the platform; the server reads `PORT`.)
6. Deploy. Test `https://<your-domain>/health`, then run `node dist/tools/verify_cloud.mjs https://<your-domain>` to check auth, WebSocket, calls signaling and messaging.
7. Set the GitHub repository variable `NOVA_SERVER_URL` to `https://<your-domain>` and run **Build apps** to produce APK/AAB/Windows builds that point to the cloud.

### Other free hosts (and their limits)
- **Render free web service** (`render.yaml` blueprint included): easy GitHub deploy, WebSocket supported, but the free plan has an **ephemeral filesystem** — the SQLite database and uploads reset on every deploy, restart or spin-down (15 min idle). Only useful for tests, or after moving the database to Render Postgres (needs a code port to async SQL) or a paid disk.
- **Koyeb free instance**: 512 MB, 2 GB SSD, scales to zero, **no volumes** on free — same ephemeral data problem.
- **Fly.io**: volumes work (up to 5 GB), but the free plan needs a credit card on file; without one machines stop after 5 minutes of continuous runtime.
- **Render/Koyeb/Railway/Fly need a token to automate the deploy.** If you provide a platform API token, the deploy can be done from this repository's tooling.

### Before the apps are rebuilt: what I need from you
To finish the cloud migration I need **one** of:
- a Northflank API token (Account -> API tokens) for a project, or
- a Render API key (`RENDER_API_KEY`) — I can create the service from this repo with the API, or
- a Koyeb API token (`KOYEB_TOKEN`) / Fly token with a card on file.

No paid plan is required. I will not add any paid service without your approval.

## 4. Local endpoint (development only)

The backend can still run on this PC from `backend/` with `npm start` (`http://127.0.0.1:8787`, LAN `http://192.168.1.102:8787`). This is for development only; the apps use the cloud address from section 3.
