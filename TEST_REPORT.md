# NOVA Messenger — Test Report

Date: December 22, 2026. Commit: `927fbc7` (main).

## 1. Backend automated tests

Command: `cd backend && npm test` (`node --test --test-force-exit "tests/*.test.js"`).

- Local (Node 26): **12 tests, 12 pass, 0 fail, 0 skipped** (~5 s).
- GitHub Actions CI (Node 22, run `51192414230`): **backend-tests success**.

| # | Test name | Result |
|---|---|---|
| 1 | health and info endpoints | Pass |
| 2 | account lifecycle: validation, verification, login, tampered token | Pass |
| 3 | profile, settings, contacts, blocks, search | Pass |
| 4 | private chat: online delivery, receipts, idempotency, edit, reactions, pin, delete, clear | Pass |
| 5 | privacy: third user cannot read a private conversation | Pass |
| 6 | files: encrypted upload, authorized download, type and size checks | Pass |
| 7 | groups: membership, roles, permissions, invites, deletion | Pass |
| 8 | channels: public and private channels, posts, views, admins, rate limit | Pass |
| 9 | calls: signaling flow and RTC config | Pass |
| 10 | devices, E2EE keys, session management, export and account deletion | Pass |
| 11 | queue retention maintenance removes old pending deliveries only | Pass |
| 12 | rate limiting on auth endpoints (isolated app) | Pass |

Note: test 2 now runs with `requireEmailVerification: true` to cover the OTP path. The default production behavior without an email provider is auto-verify at registration and is covered by the public probe below.

## 2. Public HTTPS/WSS end-to-end probe

Script: `dist/tools/verify_cloud.mjs`. It ran against a temporary public HTTPS tunnel pointing to the backend on this computer. Result: **CLOUD PROBE OK**.

| Step | Result |
|---|---|
| Register (auto-verify, no OTP) | 201, `verificationRequired=false` |
| Login | 200, token issued |
| Two users connect over `wss://.../ws` | both receive `ready` |
| Call create (video) | 201, callee receives `call.incoming` with caller info |
| Callee accepts | 200, caller receives `call.accepted` |
| Offer signal relay | delivered to callee |
| Third user tries to end the call | 403 |
| Duplicate call while first is active | 409 `CALL_IN_PROGRESS` |
| Caller ends call | 200, callee receives `call.ended` with reason |
| Send text message and realtime delivery | 201, callee receives `message.new` over WebSocket |

## 3. Client build and static checks

- CI run `51192414230`: `flutter analyze --no-fatal-infos` **success** (11 info-level deprecation/unnecessary-import notices, 0 errors, 0 warnings).
- Build apps run `51192260855`: **success**
  - `android-apk` (47.5 MB): `dist/NOVA-Messenger-test.apk`
  - `android-aab` (79.2 MB): `dist/NOVA-Messenger-test.aab`
  - `windows-app` (23.5 MB): `dist/NOVA-Messenger-windows.zip`
- Build input: `server_url=http://172.20.10.2:8787` (LAN fallback; see `DEPLOYMENT.md`).
- Android manifest patched in CI: label `NOVA Messenger`, `INTERNET`, `CAMERA`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS`, `ACCESS_NETWORK_STATE`, `BLUETOOTH_CONNECT`, `usesCleartextTraffic=true`.

## 4. Not tested (needs two physical devices/accounts)

These were **not** exercised on real devices in this session:

1. Real WebRTC audio/video media between Windows and Android (signaling was tested, media was not).
2. Microphone/camera permission prompts and denial UI on Android and Windows.
3. Camera switch on Android.
4. Call reconnect after network loss on a real device.
5. Online/offline message sync, receipts and read state across two clients.
6. Media upload/download/forward in the client UI.
7. Forward to multiple chats and Save to Saved Messages in the UI.
8. E2EE between two devices.
9. Stories, polls, folders, GIF/stickers, custom status, QR/NOVA ID, app lock, background push (not implemented — see `FINAL_REPORT.md`).

## 5. Known limitations

- Calls on symmetric NAT / restrictive firewalls can fail because no TURN server is configured (`NOVA_TURN_URL` is empty).
- No background push (FCM/Windows) yet; notifications are in-app only.
- No release keystore; APK/AAB are debug-signed.
- Temporary public tunnels tested from this network were not stable (Serveo expires after 10 minutes, localhost.run rotates, Cloudflare quick tunnel failed DNS here, bore.pub timed out). A real host account is needed for a permanent public API.
