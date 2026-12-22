# NOVA Messenger — Status Report

Date: December 22, 2026. Branch: `main`, commit `54293e7` (fix commit follows).

## 1. What was wrong and what was fixed in this round

| Problem | Root cause | Fix |
|---|---|---|
| Registration always demanded an email code, but no email provider was configured | Login rejected `email_verified = 0`; the server only sent codes to the console | Verification is required only when real email delivery (Resend + key) is configured or `NOVA_REQUIRE_EMAIL_VERIFICATION=1`. Otherwise the account is verified at registration and the app signs in directly |
| Login/Welcome showed a manual "Server address" field | Leftover from local-network testing | Removed from Welcome and Settings. The API URL is set at build time with `NOVA_SERVER_URL` |
| Incoming call lost on a short WebSocket drop; caller stayed in "ringing" forever | Events were only pushed once; no timeout and no replay after reconnect | Server replays ringing calls to the callee and accepted calls to the caller on connect; heartbeat expires unanswered calls after 45 s and notifies both sides; client has a 45 s no-answer timer |
| Call ended/declined/canceled left the screen silently | Client ignored the `reason` and reset state with no message | Overlay shows "Call declined", "Call canceled", "Missed call"; ended calls auto-close |
| Black screen / no feedback when camera or microphone permission was denied | `getUserMedia` errors were swallowed (`catch (_) {}`) | Errors now map to clear permission/device messages and end the call cleanly |
| Call state mismatch after disconnect | Client never re-checked the call on reconnect | On WS reconnect the client reads `GET /calls/:id`, clears finished calls, moves to connecting when accepted, and restarts ICE when connected/reconnecting |
| Local camera hidden until the call was fully connected | Video view only shown when `status == connected` | Local preview is shown during connecting; remote area shows a waiting state |
| No camera switch | Not present | Video calls show a Switch Camera button (calls `Helper.switchCamera`) |
| Two users could be in overlapping calls / double taps created duplicate calls | No server-side check | Server returns `409 CALL_IN_PROGRESS` when either user already has a ringing or accepted call |
| Forward was text-only and broke private chats | It copied ciphertext text into another chat that had a different key, and hid the menu for media | New `ChatController.forwardMessage` decrypts/loads the original content and sends it again through the normal path (re-encrypts for private chats, copies media into a new attachment). Menu now offers multi-select Forward and "Save to Saved Messages" for all message types |
| Deleting a forwarded attachment could break the original | Forwarded rows share one stored object; delete always unlinked the file | File is removed only when no attachment row uses it |
| Backend CI failed on Node 22 | `node --test tests/` needs a directory argument that Node 22 does not resolve | Test script uses an explicit glob `"tests/*.test.js"` |
| No public HTTPS endpoint | App pointed to a LAN IP | Temporary Serveo HTTPS/WSS tunnel; build workflow accepts `server_url` input / `NOVA_SERVER_URL` variable |

## 2. Verified in this round

- `cd backend && npm test`: **12 tests, 12 pass, 0 fail** (local Node 26).
- Public HTTPS/WSS probe (`dist/tools/verify_cloud.mjs`) against `https://5431dbe36828302e-5-121-210-32.serveousercontent.com`:
  - register auto-verified (`verificationRequired=false`), login returned a token;
  - two users connected over `wss://.../ws` and both received `ready`;
  - call create -> callee got `call.incoming` with caller info -> accept -> caller got `call.accepted`;
  - offer signal relayed to callee;
  - third user ending the call got 403;
  - duplicate call while active got `409 CALL_IN_PROGRESS`;
  - call end notified callee with `reason=ended`;
  - message sent and delivered in real time over WebSocket.
- Local `/health` responds on `127.0.0.1:8788`; public `/health` and `/api/v1/info` respond 200 over HTTPS.

## 3. Feature status

| Feature | Status | Notes |
|---|---|---|
| Account register / login / logout / refresh | Completed and Tested | Backend tests + public HTTPS probe |
| Password reset, email verification | Implemented but Not Fully Tested | Real email needs `NOVA_EMAIL_MODE=resend` + Resend key + verified sender; in console mode the reset code is only printed on the server |
| Profile edit, bio, privacy, search users, contacts, blocks, devices/sessions | Completed and Tested (backend) | Automated backend tests; UI not exercised on a real device |
| Private chat text, receipts, typing, edit, delete, reactions, pin, search, offline outbox, idempotency | Completed and Tested (backend) | Backend tests; client sync not run on two real devices |
| Media / file upload, download, E2EE attachments | Implemented but Not Fully Tested | Backend tests cover encrypted upload/download; client media UI not run on device |
| Forward text/media to one or many chats | Implemented but Not Fully Tested | Re-sends decrypted content through normal path; needs device test |
| Saved Messages | Partial | Implemented as self-chat with pin/search and "Save to Saved Messages" via the new forward path; no dedicated categories/history-of-save timestamp; device test pending |
| Groups and channels | Completed and Tested (backend) | Backend tests; client screens not run on device |
| Voice / video calls (signaling, state, UI, permissions, timeout, reconnect) | Implemented but Not Fully Tested | Signaling and call lifecycle verified over public WSS; **real audio/video media between two physical devices was NOT tested here** (no second device/accounts available). TURN is not configured; calls on symmetric NAT or restrictive firewalls may fail |
| Voice messages (record, waveform, 1x/1.5x/2x) | Not Implemented | Only audio files can be sent as attachments |
| Stories | Not Implemented | No backend tables/routes or client screens |
| Polls | Not Implemented | No backend or client code |
| Chat folders / custom folders | Not Implemented | |
| GIF library / My GIFs | Not Implemented | |
| Stickers / sticker packs | Not Implemented | |
| Custom statuses | Not Implemented | |
| NOVA ID + QR code / QR scan | Not Implemented | |
| App lock (PIN / biometric) | Not Implemented | |
| Official NOVA bot + verified badge | Not Implemented | No verified flag in DB/API |
| Push notifications (background) | Partial | In-app notification list only; no FCM/APNs/Windows push |
| Appearance (theme, accent, font scale) | Implemented but Not Fully Tested | Settings screens exist; visual check not done |
| E2EE for private chats | Partial | X25519 + HKDF + AES-256-GCM per device. No double ratchet / forward secrecy (documented in app) |
| TLS, hashing, rate limits, session revocation | Completed and Tested | PBKDF2, scrypt not used; auth rate limit test passes |
| Cloud deployment independent of this computer | Blocked | Needs a hosting account/token (see `DEPLOYMENT.md`). Temporary tunnel depends on this computer |
| Windows installer / Android APK + AAB | Pending build | Built by GitHub Actions; see `TEST_REPORT.md` for the latest run result |

## 4. Remaining risks

- **Calls**: signaling and state machine are verified, but actual WebRTC media transfer, microphone/camera permissions and TURN on real Windows + Android devices are unverified. Windows/Android call quality depends on NAT; configure `NOVA_TURN_URL` for strict networks.
- **Existing accounts**: the backend was restarted with a new `NOVA_JWT_SECRET`, so old access tokens are invalid; users must sign in again. Password hashes and messages in `backend/data/nova.sqlite` were not modified or deleted.
- **Temporary endpoint**: the Serveo URL stops with this computer and changes next session. The APK built now points to that temporary URL.
- **No release signing key**: the APK is debug-signed; install it after removing the old app.
- **Cloud**: until a host account is provided, the backend is not independent of this laptop.
