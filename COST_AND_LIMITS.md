# NOVA Messenger — Cost and Limits

Last reviewed: December 2026. Free-tier limits change frequently; verify them on
the provider's pricing page before you rely on a number. **No paid service is
enabled by this project. No paid service was purchased.** The only cost of the
current setup is your existing computer and internet connection.

## 1. What runs today

| Component | Current implementation | Cost |
|---|---|---|
| Backend API + WebSocket | Node.js 22.5+ process, SQLite database, local disk uploads | 0 on a computer or on a free app host |
| Email | `console` mode (dev) or Resend HTTP API (needs owner API key) | 0 in console mode |
| STUN | `stun.l.google.com:19302`, `stun1.l.google.com:19302` (configurable) | 0 |
| TURN | Not configured by default; optional via `NOVA_TURN_URL` | 0 until you add one |
| Files | Stored on the backend disk | Bounded by host disk |
| Push (FCM / Windows) | Not integrated | 0 |

## 2. Resource limits built into the code

- API rate: 300 requests/minute/user (`NOVA_RATE_API_MAX`), auth 20/minute/IP (`NOVA_RATE_AUTH_MAX`).
- Channel posts: 30/minute/user (channel post limiter).
- Upload size: 25 MB per file (`NOVA_MAX_UPLOAD_BYTES`).
- Upload MIME allowlist for unencrypted files (images, video, audio, PDF, ZIP, Office documents, text, octet-stream).
- Offline delivery queue retention: 30 days (`NOVA_QUEUE_RETENTION_DAYS`).
- Email codes: 15-minute lifetime, 5 attempts.
- Access token lifetime 15 minutes; refresh token 30 days.
- Group creation: up to 100 initial members per request; adding up to 100 members per request.
- Channel subscriber listing: first 500 rows.
- WebSocket payload limit: 256 KB; message body limit: 256 KB characters.
- Client local message cache: last 300 messages per conversation loaded from SQLite; last 100 fetched from the server on open.

## 3. Free-tier hosting options for the backend

The backend is a single Node.js service with persistent disk. Any of these can
host it at zero cost within their free allowances (limits are approximate and
must be checked):

| Provider | Free allowance (verify) | Notes / limits |
|---|---|---|
| Render (Web Service) | Free instance, 512 MB RAM, spins down after inactivity | Persistent disk is a paid add-on; SQLite and uploads need a disk. Without a disk, data is lost on redeploy/restart. Check current free disk options. |
| Railway / Fly.io / Koyeb | Limited trial or free allowance | Free allowances change often; a card may be required. |
| Oracle Cloud Always Free | ARM VM with generous free allowance | Needs a card for verification and is heavier to set up; full control over disk. |
| A home PC / old laptop | Free | Requires port forwarding or a tunnel (Cloudflare Tunnel free) and keeping the PC online. |
| Supabase free tier (alternative) | Postgres 500 MB, Auth, Realtime, Storage 1 GB, 2 projects | **Not implemented in current code.** Planned adapter path; database pauses after ~1 week of inactivity. Free tier limits on monthly active users and egress apply. |
| Cloudflare Workers + D1 + R2 (alternative) | Workers 100k requests/day; D1 free storage; R2 10 GB storage, no egress fee | **Not implemented.** Requires rewriting the server as Workers/Durable Objects; WebSocket fan-out needs Durable Objects (paid plan for higher usage). |
| Firebase Spark (alternative) | Firestore 1 GB storage, 50k reads/day, 20k writes/day; FCM free | **Not implemented.** FCM is the planned push provider when an owner Firebase project exists. |

The cheapest working public setup recommended now: a small free VM (Oracle
Always Free) or a home machine with Cloudflare Tunnel, running the Node backend
with the SQLite file and uploads on local disk. This avoids serverless write and
storage limits for message queues.

### Storage budget example

For 50 users exchanging 2,000 text messages/month (avg 300 bytes) and 200 files
(avg 2 MB):
- Text messages: ~0.6 MB/month.
- Files: ~400 MB/month (grows without cleanup; implement media cleanup or R2).
- SQLite + WAL: tens of MB for this scale.
- Backups: copy `backend/data/nova.sqlite` and `backend/data/uploads/`.

## 4. Email

- Development: `NOVA_EMAIL_MODE=console` prints codes to the server log; no
  account needed. `NOVA_DEV_CODES=1` returns codes in API responses (dev only).
- Production: set `NOVA_EMAIL_MODE=resend`, `NOVA_RESEND_API_KEY`,
  `NOVA_EMAIL_FROM` (verified sender/domain). Resend's free tier is limited to a
  small monthly email count (historically ~3,000/month, ~100/day) and requires
  domain verification for the best deliverability. Verify current numbers.
- Alternatives: Brevo, Mailgun trial, or your own SMTP relay (code change needed
  to add SMTP; only Resend HTTP is implemented now).

## 5. Calls (STUN/TURN)

- STUN is free (Google public servers). It works for many home networks.
- Symmetric NAT / strict firewalls require TURN relay. Free TURN is limited
  (for example Metered offers a small monthly TURN relay allowance with a free
  account; check current terms). When the TURN quota ends, calls through strict
  NAT fail; text messaging is unaffected.
- Configure TURN only when needed:
  `NOVA_TURN_URL=turn:host:port`, `NOVA_TURN_USERNAME=...`, `NOVA_TURN_CREDENTIAL=...`.
  Free TURN credentials typically come from a service account owned by you.
- Group calls/SFU: not implemented. Real SFU hosting is not free at scale; do
  not attempt group video without a cost plan.

## 6. Push notifications

- Android FCM and Windows notifications are not integrated. FCM is free, but it
  requires a Firebase project owned by you (`google-services.json` for Android).
  Windows toast notifications require an app identity/installer configuration.
- Until then, notifications are in-app only (notification center + unread
  badges). Do not enable notification previews on shared screens.

## 7. Signing keys and distribution

- Android release signing requires your own keystore (`key.properties`, not
  committed). Lost keystore = cannot update the app. Keep a backup.
- Windows installer signing requires a code-signing certificate (not free);
  unsigned installers show SmartScreen warnings. Self-build with a local
  toolchain is free.

## 8. Cost-control checklist

1. Keep `NOVA_DEV_CODES` off in production and set a strong `NOVA_JWT_SECRET`.
2. Set `NOVA_MAX_UPLOAD_BYTES` to what your disk/quota supports.
3. Watch disk usage of `backend/data/uploads`; delete old attachments (no
   automatic deletion is enabled; the maintenance job only touches the queue,
   expired codes, stale ringing calls and old revoked sessions).
4. Use a free host with a persistent disk or back up SQLite regularly
   (`sqlite3 nova.sqlite ".backup backup.sqlite"` or file copy while stopped).
5. Never add a paid service or TURN account without owner approval.
6. Rate limits in `.env` protect against accidental runaway usage; keep them.
