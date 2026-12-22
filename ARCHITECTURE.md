# NOVA Messenger — Architecture

> Connect Freely. Communicate Securely.

This document describes the implemented architecture of NOVA Messenger v0.1.0.
It covers only what exists in this repository. Items that are planned or
partial are marked clearly.

## 1. Overview

NOVA is a hybrid messenger:

| Layer | Technology | Responsibility |
|---|---|---|
| Client apps | Flutter (Dart), Material 3, Riverpod | Windows desktop + Android UI, local cache, E2EE, WebRTC media |
| Local database | SQLite (sqflite on Android, sqflite_common_ffi on Windows) | Conversations, messages, outbox, notifications, settings cache |
| Cloud backend | Node.js 22.5+ (ES modules), `node:http`, `ws` | Accounts, auth, conversations, message delivery queue, groups, channels, uploads, call signalling |
| Backend database | SQLite through built-in `node:sqlite` | Durable server state with migrations |
| File storage | Backend local disk (`NOVA_UPLOAD_DIR`) | Encrypted file blobs, 25 MB default limit (pluggable) |
| Realtime | WebSocket (`/ws`) | Instant message delivery, receipts, typing, presence, offline queue drain, WebRTC signalling |
| Calls | WebRTC (1:1 audio/video) | Media flows peer-to-peer; backend only relays signalling |
| Email | Console (dev) or Resend HTTP API | Verification and password reset codes |

The backend has **no hard dependency on a specific cloud vendor**. It runs on
any platform that can run Node.js 22.5+ with persistent disk (free tiers such
as Render, Railway, Fly.io, Koyeb, or a home machine). Supabase, Firebase and
Cloudflare services are documented as alternatives in `COST_AND_LIMITS.md`,
but are not required by the current code.

## 2. Repository layout

```
Nova/
├── apps/nova_flutter/       Flutter client (Android + Windows)
├── backend/
│   ├── migrations/          SQL schema migrations (SQLite)
│   ├── src/                 Server source
│   │   ├── app.js           HTTP server, routing, auth middleware
│   │   ├── realtime.js      WebSocket hub
│   │   ├── routes/          auth, users, messaging, groups, channels, files, calls
│   │   ├── shared.js        formatting + authorization helpers
│   │   ├── db.js            migration runner
│   │   ├── util.js          tokens, password hashing, validation, rate limiter
│   │   ├── email.js         console / Resend email sender
│   │   ├── http.js          router, body parsing, JSON responses
│   │   └── config.js        environment configuration
│   ├── tests/api.test.js    End-to-end backend tests (node:test)
│   └── package.json
├── docs/                    Additional guides
├── scripts/                 Helper scripts
├── releases/                Built artifacts (APK, AAB, Windows)
├── .env.example
├── ARCHITECTURE.md
├── SECURITY.md
├── COST_AND_LIMITS.md
├── TEST_REPORT.md
├── README.md
└── CHANGELOG.md
```

## 3. Data model (server)

All timestamps are Unix milliseconds. Schema version is tracked in
`schema_migrations` (migration: `backend/migrations/001_init.sql`).

- `users` — account identity: unique email + username, PBKDF2 password hash and salt, profile fields, `deleted_at` soft delete.
- `user_settings` — theme, language, font scale, chat color, last-seen privacy, read receipts, notification preview, auto-download flag.
- `sessions` — one row per login: device info, refresh token hash, expiry, revocation.
- `user_devices` — device identities with public E2EE keys (`identity_key`, `signed_prekey`, `prekey_signature`, `one_time_keys`) and optional push token. Private keys never leave the device.
- `email_codes` — hashed verification/reset codes with expiry, use flag, attempt counter.
- `conversations` — `private`, `group`, `channel`, `self`; unique `dm_key` for private chats and `username` for public channels.
- `conversation_members` — role (`owner`/`admin`/`member`/`subscriber`), join time, mute/pin/archive flags, read cursor, per-member post/media permissions.
- `messages` — id, conversation, sender, `client_msg_id` (idempotency), type, body, `encrypted` flag, reply reference, attachment id, location/contact JSON, timestamps, pin, view counter. Unique index `(conversation_id, sender_id, client_msg_id)` prevents duplicates.
- `message_receipts` — per-recipient `delivered` / `read` (only upgraded, never downgraded).
- `message_reactions` — emoji per user per message.
- `message_user_deletes` — hidden messages per user ("delete for me").
- `attachments` — owner, conversation, file name, MIME, size, SHA-256, storage key, encrypted flag.
- `delivery_queue` — pending delivery per message per recipient; unique `(message_id, recipient_id)`.
- `channel_post_views` — unique viewer per post for view counts.
- `group_invites` — invite codes with expiry and max uses (used by groups and private channels).
- `contacts`, `blocks`, `reports`, `calls`.

Foreign keys are enforced (`PRAGMA foreign_keys = ON`) and migrations run in a
transaction at startup.

## 4. Message delivery and offline queue

```
Client A                Backend                       Client B
   |  POST /messages       |                              |
   |---------------------->|  validate membership/perms   |
   |                       |  idempotency check (clientMsgId)
   |                       |  INSERT message              |
   |                       |  INSERT delivery_queue rows  |
   |                       |  broadcast WS message.new --->| (if online)
   |<-- 201 message -------|                              |
   |                       |  row stays pending if offline|
   |                       |                              |
   |                       |   B connects WS / sync       |
   |                       |  send queued message.new --->|
   |                       |<-- WS delivered ack ---------|
   |<-- receipt.updated ---|  queue row marked delivered  |
   |                       |                              |
   |                       |<-- POST /messages/:id/read --|
   |<-- receipt.updated ---|  receipt = read              |
```

- Message states in the client: `pending` (in outbox, no network), `sending`, `sent`, `delivered`, `read`, `failed`.
- Idempotency: a unique index on `(conversation_id, sender_id, client_msg_id)` plus a pre-insert lookup. Retrying a send never creates duplicates.
- Offline client flow: message is stored locally first (SQLite) and added to the `outbox` table. `flushOutbox()` retries with the same `clientMsgId` when the WebSocket reconnects or the app restarts. Pending queue entries on the server expire after `NOVA_QUEUE_RETENTION_DAYS` (default 30) via a periodic maintenance job.
- Client acknowledging a queued message marks it delivered; marking the chat read marks all earlier incoming messages read.
- Reconnect uses exponential backoff (1, 2, 4, 8, 15 s). Failed local messages stay visible with a Retry action; they are never silently dropped.

## 5. Private chat end-to-end encryption

Implemented in `apps/nova_flutter/lib/security.dart` using the audited
`cryptography` package (pure Dart):

1. On first sign-in the device creates an X25519 identity key pair, an Ed25519
   signing key pair and an X25519 signed prekey. Private key seeds are stored in
   `flutter_secure_storage` (Android Keystore-backed storage; Windows Credential
   Manager). Only public keys are uploaded to `PUT /me/devices/:id/keys`.
2. To send a private message the client fetches the recipient's device key
   bundles (`GET /users/:id/keys`, allowed only for shared conversations) and
   includes its own devices for multi-device sync.
3. For each target device: generate an ephemeral X25519 key pair, compute
   ECDH with the device's identity public key, derive a 256-bit key with
   HKDF-SHA256 (`salt = ephemeral_pub || recipient_pub`, `info = "nova-e2ee-v1"`),
   encrypt the payload with AES-256-GCM and a random 96-bit nonce.
4. The server stores only the envelope (JSON with one entry per device) in
   `messages.body` with `encrypted = 1`. It never sees private keys or plaintext.
5. If the peer has not published any keys yet, the client falls back to an
   unencrypted message (`encrypted = 0`) so chat still works; the UI displays the
   lock indicator only for encrypted messages. This limit is documented in
   `SECURITY.md`.

Not implemented: double ratchet, forward secrecy, key verification / safety
numbers, group E2EE. Group and channel messages are **not** end-to-end encrypted.

## 6. Files and media

- Client encrypts file bytes with AES-256-GCM (random per-file key) before upload.
- `POST /files/upload?conversationId=...` stores the ciphertext on disk and the
  metadata in `attachments`. Files are limited to `NOVA_MAX_UPLOAD_BYTES`
  (25 MB default). Unencrypted uploads are restricted to an allowlist of safe
  MIME types; HTML/scripts are rejected.
- File keys travel inside the message payload (itself inside the E2EE envelope
  for private chats). The recipient downloads ciphertext via `GET /files/:id`
  (owner or conversation member or public channel reader) and decrypts locally.
- Images preview inline after decryption. Video/audio/file bubbles show metadata
  and a Save button that writes decrypted bytes to disk (downloads folder on
  Windows, app external storage on Android). Inline video playback and voice
  message recording are not implemented in this build.

## 7. Calls (WebRTC)

- 1:1 audio and video calls.
- `POST /calls` creates a `ringing` call; `accept`, `decline`, `cancel`, `end`
  update state and notify the peer over WebSocket.
- Signalling relay: WebSocket `call.signal` messages (`offer`, `answer`,
  `candidate`) are validated so only the two call participants can exchange.
- Client creates an `RTCPeerConnection` with ICE servers from `GET /rtc/config`
  (STUN from `NOVA_STUN_URLS`, optional TURN from `NOVA_TURN_URL`/credentials).
- Media flows directly between peers when NAT traversal succeeds. Group calls
  and SFU are not implemented.

## 8. Realtime protocol (WebSocket `/ws?token=<accessToken>`)

Server → client events: `ready`, `message.new` (with `queued` flag for offline
queue), `message.updated`, `message.deleted`, `message.reaction`,
`receipt.updated`, `typing`, `presence.updated`, `conversation.new`,
`conversation.updated`, `conversation.removed`, `conversation.member_left`,
`call.incoming`, `call.accepted`, `call.ended`, `call.signal`, `queue.sync`.

Client → server events: `ping`, `delivered` (message ids ack), `read`
(conversation + optional message), `typing`, `call.signal`.

## 9. REST API summary (`/api/v1`)

Auth: `POST /auth/register`, `/auth/verify-email`, `/auth/resend-code`,
`/auth/login`, `/auth/refresh`, `/auth/logout`, `/auth/forgot-password`,
`/auth/reset-password`.

Account: `GET/PATCH /me`, `POST /me/password`, `GET/PATCH /me/settings`,
`GET /me/devices`, `PATCH /me/devices/:id`, `PUT /me/devices/:id/keys`,
`DELETE /me/devices/:id`, `POST /me/logout-others`, `GET /me/export`,
`DELETE /me`; contacts, blocks, reports; `GET /users/search`, `GET /users/:id`,
`GET /users/:id/keys`.

Messaging: private/self conversations, conversation list and prefs,
`POST /conversations/:id/read|clear|typing`, messages list/send, edit, delete
(`scope=me|all`), reactions, pin, receipts, search, pinned list, conversation
search, global search.

Groups: create, details, update, members add/remove/permissions, invites,
invite join, transfer ownership, delete.

Channels: create, search, lookup by username, details, update, subscribe,
unsubscribe, admins, posts list/create/edit/delete, view counter, subscribers,
delete.

Files: `POST /files/upload`, `GET /files/:id`, `GET /files/:id/meta`,
`DELETE /files/:id`.

Calls: `POST /calls`, `/calls/:id/accept|decline|cancel|end`,
`GET /calls/history`, `GET /rtc/config`.

Health: `GET /health`, `GET /api/v1/info`.

## 10. Client architecture

- `lib/core.dart` — NOVA design system: palette, gradients, Material 3 themes
  (dark/light), fa/en strings, Persian RTL defaults, formatters.
- `lib/models.dart` — User, Conversation, Message, CallRecord, notifications.
- `lib/data.dart` — ApiClient (token refresh, uploads/downloads), WsClient
  (auto-reconnect), LocalDb (SQLite cache + outbox).
- `lib/security.dart` — CryptoService.
- `lib/state.dart` — Riverpod controllers: SettingsController, AuthController,
  ChatController, CallController.
- `lib/screens_*.dart` — auth flow, home tabs (chats/contacts/calls/settings),
  chat screen, call overlay, profile, privacy & security, devices, search,
  gallery, group/channel management.

Local-first behaviour: conversations and messages load from SQLite before the
network. If the server is unreachable, cached chats remain readable and new
messages stay in the outbox. Local data is cleared on logout or account delete.

## 11. Scaling notes and limits

- SQLite is appropriate for small/medium deployments (single instance). For
  larger scale migrate to PostgreSQL (schema is portable; a Supabase/Postgres
  adapter is the planned path) and move file blobs to S3-compatible storage.
- Public channels are broadcast to subscribers using the same queue and
  WebSocket fan-out. Per-user channel posting is rate limited (30/min), API
  requests 300/min/user, auth 20/min/IP. There is no sharding or million-user
  fan-out in this version.
- `storage.googleapis.com` and `pub.dev` are blocked from the current network;
  Flutter artifacts were resolved through regional mirrors. This does not affect
  the product architecture.
