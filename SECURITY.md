# NOVA Messenger — Security

This document states what is implemented, what was tested, and what is missing.
Nothing here is a marketing claim; entries marked "Not implemented" are known
gaps.

## 1. Implemented controls

### Account and session security
- Passwords are hashed with **PBKDF2-HMAC-SHA256, 210,000 iterations, 64-byte
  output, random 16-byte salt** using Node.js `crypto.pbkdf2Sync`. Plaintext
  passwords are never stored or logged. (`scrypt` was evaluated first but failed
  with `ERR_OSSL_CRYPTO_MALLOC_FAILURE` on the installed Node 26/OpenSSL build.)
- Access tokens are HMAC-SHA256 signed (15-minute TTL by default). Refresh tokens
  are 256-bit random values; only their SHA-256 hash is stored, and they rotate
  on every refresh. A revoked session is rejected immediately by the HTTP and
  WebSocket auth checks.
- "Sign out other sessions", per-device revocation, "log out everywhere on
  password change/reset", and account soft-deletion all revoke sessions.
- Email verification and password-reset codes are 6 digits, stored as HMAC
  hashes, expire after 15 minutes, are single-use, and lock after 5 wrong tries.
  Responses for resend/forgot-password are generic to avoid account enumeration.
- Login failure is generic (`INVALID_CREDENTIALS`) and performs a dummy hash
  check for unknown accounts to reduce timing differences.
- `NOVA_JWT_SECRET` is required in production; the server refuses to start
  without it. No secret is stored in the repository; see `.env.example`.

### Authorization (server-side, not UI-only)
- Every conversation/message/group/channel/file/call endpoint checks membership
  and role on the server. Examples verified by tests: a third user cannot read a
  private conversation, post in it, or modify it; group members cannot add
  members or delete the group; only the owner can change admin roles; non-members
  cannot react to channel posts; channel posting requires `owner`/`admin` or
  `can_post`.
- Blocking is enforced on send and call creation in both directions.
- Public channel reads are allowed only for channels explicitly marked public.
- Device key bundles are readable only by the owner or users sharing a
  conversation.
- Uploaded files can be downloaded only by the owner, a conversation member, or
  readers of a public channel.

### Input and transport handling
- All SQL uses prepared statements with bound parameters (no string
  interpolation of user input); a test with `' OR 1=1 --` returns no rows.
- JSON bodies are size-limited (1 MB default) and validated for type/length;
  field whitelists are used for profile/settings updates and message types.
- Rate limits: 20 auth requests/min/IP, 300 API requests/min/user, 30 channel
  posts/min/user (all configurable).
- Files: 25 MB max (configurable), allowlisted MIME types for unencrypted
  uploads, empty files rejected, random server-side storage keys, SHA-256
  recorded, downloads served as `application/octet-stream` with
  `Content-Disposition: attachment`, `X-Content-Type-Options: nosniff`, and
  `Cache-Control: no-store`. Stored files are never executed or served inline.
- Email reset/verification responses never include the code unless
  `NOVA_DEV_CODES=1` in development mode. Production disables this.
- JSON responses set `Cache-Control: no-store`, `X-Content-Type-Options:
  nosniff`, `Referrer-Policy: no-referrer`. CORS is open (`*`) for development;
  restrict it before public deployment if needed.
- TLS: the server speaks HTTP for local development. For any public deployment,
  put it behind an HTTPS reverse proxy (Render/Railway/Fly provide TLS
  automatically). The Flutter client switches to `wss://` when the server URL is
  `https://`.

### Local data
- E2EE private key material is generated on the device and stored through
  `flutter_secure_storage` (Android Keystore-backed encrypted storage; Windows
  Credential Manager). Session tokens are also kept there.
- Chat cache (SQLite) contains decrypted message text for local display. It is
  protected by the operating system's application sandbox and disk encryption;
  the app does not add SQLCipher at rest in this version. This is a known gap.
- Logout and account deletion clear local conversations, messages, outbox and
  notifications.

### End-to-end encryption (private chats)
- Scheme: X25519 ECDH (ephemeral sender key against recipient identity key) +
  HKDF-SHA256 + AES-256-GCM, one ciphertext entry per recipient device.
- Implemented with the maintained `cryptography` Dart package; no custom
  cryptography was invented.
- The server stores only the envelope. Message edits re-encrypt; attachments are
  encrypted with a random per-file AES-256-GCM key before upload.
- Private chats are E2EE only when the peer's device keys are available. If the
  peer has not uploaded keys, the client sends an unencrypted message with
  `encrypted=0` (the UI does not show the lock icon for it).

## 2. Known limitations and not-implemented items

| Area | Status | Notes |
|---|---|---|
| Forward secrecy / double ratchet | Not implemented | Identity-key ECDH only; a future version needs a ratchet (e.g. Signal protocol implementation). |
| Key authenticity verification | Not implemented | Signed prekey exists but clients do not yet verify signatures or show safety numbers; the server could substitute public keys (trust-on-first-use model). |
| Group/channel E2EE | Not implemented | Server-side storage; transport TLS only. UI displays "not end-to-end encrypted". |
| Multi-device key management | Partial | Own devices are included in the envelope for sync; no device-removal key rotation yet. |
| Push notification privacy | Not implemented | No FCM/Windows push yet, so no push payload leakage. In-app previews obey the local preview setting. |
| Local SQLite encryption at rest | Not implemented | Depends on OS disk encryption. |
| Undelivered message retention | Implemented | Pending queue rows older than 30 days are removed by maintenance; messages themselves remain in the conversation. |
| Account recovery | Implemented | Email code reset; requires a reachable email channel. |
| TLS termination | Out of scope | Use an HTTPS host/proxy; local dev is HTTP. |
| CORS restriction | Not implemented | Wide open for development convenience. |
| Audit / security logging | Partial | Errors are logged server-side; there is no tamper-evident audit log. |
| Account enumeration via register | Accepted | Registration returns 409 for taken email/username (standard UX trade-off). |

## 3. Security test coverage

Automated tests in `backend/tests/api.test.js` cover: tampered access tokens,
refresh rotation, revoked sessions, password-change/reset session invalidation,
cross-user conversation access (read/send/modify → 403), file access by
non-members (403), upload of dangerous MIME (415), unauthenticated upload (401),
device key hijack attempts (404/403), SQL injection-style input, group/channel
role enforcement, call participant checks, and rate limiting (429). See
`TEST_REPORT.md` for the recorded run.

Not covered by automated tests in this environment: TLS interception, mobile
device compromise, traffic analysis, and fuzzing of the WebSocket protocol.

## 4. Reporting

This is a pre-1.0 project. Before public use, review the limitations table and
plan: a ratchet-based protocol, key verification, local database encryption,
FCM/Windows push with generic payloads, TLS-only deployment, and restricting
CORS. Do not publish an app build that claims "Signal-grade" security; it is not.
