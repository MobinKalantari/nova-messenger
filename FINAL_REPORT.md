# NOVA Messenger — Status Report

Date: December 22, 2026. Branch: `main`. Latest build: run `51192260855` (success). Latest CI: run `51192414230` (success).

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
| Two users could be in overlapping calls / double taps created duplicate calls | No server-side check | Server returns `409 CALL_IN_PROGRESS` when either user already has a ringing or accepted call; new `GET /calls/:id` lets the client resync |
| Forward was text-only and broke private chats | It copied ciphertext text into another chat with a different key, and hid the menu for media | New `ChatController.forwardMessage` decrypts/loads the original content and sends it again through the normal path (re-encrypts for private chats, copies media into a new attachment). Menu offers multi-select Forward and "Save to Saved Messages" for all message types |
| Deleting a forwarded attachment could break the original | Forwarded rows share one stored object; delete always unlinked the file | File is removed only when no attachment row uses it |
| Android manifest did not declare camera/mic permissions explicitly | They depended on plugin merge only | Workflow adds INTERNET, CAMERA, RECORD_AUDIO, MODIFY_AUDIO_SETTINGS, ACCESS_NETWORK_STATE, BLUETOOTH_CONNECT, cleartext mode |
| Backend CI failed on Node 22 | `node --test tests/` needs a directory argument Node 22 does not resolve | Test script uses an explicit glob `"tests/*.test.js"` |
| Flutter analyze failed CI | One warning (`unawaited_return_in_try_block`) plus info-level deprecation lints from the new Flutter SDK | Added `await`; CI runs `flutter analyze --no-fatal-infos` |
| App used a LAN IP with no public endpoint | No cloud host | Build accepts `server_url` input / `NOVA_SERVER_URL` variable; a public HTTPS/WSS endpoint was verified during this session (see section 2) |

## 2. Verified in this round

- `cd backend && npm test`: **12 tests, 12 pass, 0 fail** (local Node 26), and **backend-tests job success on Node 22 in GitHub Actions** (CI run `51192414230`).
- Public HTTPS/WSS probe (`dist/tools/verify_cloud.mjs`) through a temporary HTTPS tunnel to this backend while it was up:
  - register auto-verified (`verificationRequired=false`), login returned a token;
  - two users connected over `wss://.../ws` and both received `ready`;
  - call create -> callee got `call.incoming` with caller info -> accept -> caller got `call.accepted`;
  - offer signal relayed to callee;
  - third user ending the call got 403;
  - duplicate call while active got `409 CALL_IN_PROGRESS`;
  - call end notified callee with `reason=ended`;
  - message sent and delivered in real time over WebSocket.
- Build apps run `51192260855`: **build-android and build-windows both success** (APK 47.5 MB, AAB 79.2 MB, Windows zip 23.5 MB).
- CI run `51192414230`: **backend-tests and flutter-analyze both success**.

## 3. Feature status

| Feature | Status | Notes |
|---|---|---|
| Account register / login / logout / refresh | Completed and Tested | Backend tests + public HTTPS/WSS probe |
| Password reset, email verification | Implemented but Not Fully Tested | Real email needs `NOVA_EMAIL_MODE=resend` + Resend key + verified sender; in console mode the reset code is only printed on the server |
| Profile edit, bio, privacy, search users, contacts, blocks, devices/sessions | Completed and Tested (backend) | Automated backend tests; UI not exercised on a real device |
| Private chat text, receipts, typing, edit, delete, reactions, pin, search, offline outbox, idempotency | Completed and Tested (backend) | Backend tests; client sync not run on two real devices |
| Media / file upload, download, E2EE attachments | Implemented but Not Fully Tested | Backend tests cover encrypted upload/download; client media UI not run on device |
| Forward text/media to one or many chats | Implemented but Not Fully Tested | Compiles in CI; re-sends decrypted content through normal path; device test pending |
| Saved Messages | Partial | Implemented as self-chat with pin/search and "Save to Saved Messages" via the new forward path; no dedicated categories/saved-at timestamp; device test pending |
| Groups and channels | Completed and Tested (backend) | Backend tests; client screens not run on device |
| Voice / video calls (signaling, state, UI, permissions, timeout, reconnect, camera switch) | Implemented but Not Fully Tested | Signaling and call lifecycle verified over public WSS; **real audio/video media between two physical devices was NOT tested here** (no second device/accounts available). TURN is not configured; calls on symmetric NAT or restrictive firewalls may fail |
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
| TLS, hashing, rate limits, session revocation | Completed and Tested | PBKDF2; auth rate-limit test passes |
| Cloud deployment independent of this computer | Blocked | No hosting account/token was provided. Temporary tunnels from this network were unstable (Serveo 10-minute expiry, localhost.run rotating domain, Cloudflare quick tunnel DNS failure, bore.pub timeout). See `DEPLOYMENT.md` |
| Windows app / Android APK + AAB | Built | Run `51192260855`; files in `dist/` |

## 4. Remaining risks

- **Calls**: signaling and state machine are verified, but actual WebRTC media transfer, microphone/camera permissions and TURN on real Windows + Android devices are unverified. Windows/Android call quality depends on NAT; configure `NOVA_TURN_URL` for strict networks.
- **Existing accounts**: the backend was restarted with a new `NOVA_JWT_SECRET`, so old access tokens are invalid; users must sign in again. Password hashes and messages in `backend/data/nova.sqlite` were not modified or deleted.
- **APK address**: the latest APK points to `http://172.20.10.2:8787` because no stable public host exists yet. It works only on the same Wi-Fi while the backend and proxy are running on this PC. Provide a free host account to finish the real cloud migration, then set `NOVA_SERVER_URL` and rebuild.
- **No release signing key**: the APK is debug-signed; uninstall the old app before installing this build.
