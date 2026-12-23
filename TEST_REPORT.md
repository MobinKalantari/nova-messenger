# NOVA Messenger — Test Report

Date: December 23, 2026. Commit: `0da1d03` (main), docs `8dbe474`.

## 1. Backend automated tests

Command: `cd backend && npm test` (`node --test --test-force-exit "tests/*.test.js"`).

- Local (Node 26): **17 tests, 17 pass, 0 fail** (~8 s).
- GitHub Actions CI (Node 22, run `51314357979`): **backend-tests success**.

| # | Test | Result |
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
| 12 | rate limiting on auth endpoints | Pass |
| 13 | **NOVA ID, custom status and official bot** (`features.test.js`) | Pass |
| 14 | **polls: create, vote, toggle, validation, multiple choice** | Pass |
| 15 | **chat folders: create, add, replace, remove, permission checks** | Pass |
| 16 | **stories: post, visibility, view, delete, image story** | Pass |
| 17 | **stickers and My GIFs: library, sending, recipient download access** | Pass |

## 2. Client build and static checks

- CI run `51314357979`: `flutter pub get` success (new deps resolved: `qr_flutter`, `record`, `audioplayers`, `crypto`), `flutter analyze --no-fatal-infos` **success** (0 errors, 0 warnings).
- Build apps run `51314992577`: **success**
  - `android-apk`: `dist/NOVA-Messenger-test.apk` (99.6 MB)
  - `windows-app`: `dist/NOVA-Messenger-windows.zip` (23.9 MB)
  - `android-aab`: built by the workflow but not downloaded in this round (slow artifact download); run `bash dist/tools/download_artifacts.sh 51314992577` to fetch it.
- Build input: `server_url=http://192.168.1.102:8787` (LAN fallback; see `DEPLOYMENT.md`).

## 3. Public HTTPS/WSS end-to-end probe (previous round, still valid)

`dist/tools/verify_cloud.mjs` over a temporary HTTPS tunnel: register auto-verify, login, two WSS clients, call signaling, `403` for third user, `409 CALL_IN_PROGRESS`, `call.ended`, realtime message delivery — all passed. The probe does not yet cover the new feature routes (they are covered by the automated backend tests above).

## 4. Not tested on real devices

The app was not executed on a physical Android device or Windows desktop in this session (no Flutter SDK/device here):

1. Real WebRTC audio/video media between Windows and Android (signaling was tested, media was not).
2. Voice message recording, playback and speed buttons.
3. Story composer/viewer, image story decryption and viewer count.
4. Poll voting UI and live count updates in the app.
5. Sticker/GIF picker, adding files from the device, sending/receiving.
6. Folder chips, add-to-folder, folder manager.
7. NOVA ID screen, QR rendering, lookup.
8. App lock enable/unlock flow.
9. NOVA bot chat from the app.
10. Online/offline sync, receipts, media upload/forward, E2EE across two devices.
11. Background push (needs a Firebase project).

## 5. Known limitations

- Calls on symmetric NAT / restrictive firewalls can fail (no TURN configured; set `NOVA_TURN_URL`).
- No background push (FCM/Windows) yet; notifications are in-app only.
- GIF library is local ("My GIFs"); no online GIF search (needs a Tenor/Giphy API key).
- QR scanning with the camera is not implemented; NOVA IDs are entered manually.
- App lock is PIN-based; biometric unlock is not included.
- No release keystore; APK/AAB are debug-signed.
- Cloud deployment is blocked on a hosting account/token; the current build uses the LAN address.
