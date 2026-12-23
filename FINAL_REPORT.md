# NOVA Messenger — Status Report

Date: December 23, 2026. Branch: `main`. Latest build: run `51314992577` (success). Latest CI: run `51314357979` (success). Docs commit: `8dbe474`.

## 1. New features in this round

| Feature | Status | Backend | Client (Flutter) | Verified |
|---|---|---|---|---|
| Stories (text + image, 24 h, viewers) | Implemented | `002_features.sql` + `features.js` routes (`POST/GET/DELETE /stories`, `POST /stories/:id/view`, viewer count, visibility limited to contacts/chat partners) | Story strip above chats, composer (text with 6 backgrounds, or image + caption), full-screen viewer with progress, pause on hold, next/previous, delete, view reporting. Image story is E2EE (encrypted upload) | Backend: automated test. Client: compiles/analyzes; not run on a device |
| Polls (single / multiple choice, counts, live updates) | Implemented | Message type `poll`, `polls`/`poll_votes` tables, `GET /messages/:id/poll`, `POST /messages/:id/poll/votes`, `poll.updated` WS broadcast | Poll dialog in attach sheet (question, 2–10 options, multiple toggle), bubble with vote bars, tap to vote/toggle, live count updates over WebSocket | Backend: automated test. Client: not run on a device |
| Voice messages | Implemented | Existing `audio` attachment type | Mic button appears when the text box is empty; records AAC/m4a (`record`), timer, cancel/send; bubble has play/pause and 1x / 1.5x / 2x speed (`audioplayers`). Works inside E2EE private chats | Not run on a device (recording/playback untested) |
| Chat folders | Implemented | `chat_folders` + `chat_folder_items`, CRUD + add/remove chats (`GET/POST/PATCH/DELETE /folders`, `/folders/:id/chats`) | Folder chips on the chats tab (filter + delete), "Folder" chip to create, long-press a chat -> "Add to folder", folder manager screen in Settings | Backend: automated test. Client: not run on a device |
| Stickers | Implemented | `sticker_packs` + `stickers`, default "My Stickers" pack, emoji or image stickers (`/sticker-packs`, `/stickers`), message type `sticker` | Sticker picker in attach sheet: packs, emoji/image stickers, add/remove, new pack, tap to send (image stickers are re-uploaded encrypted per message so private chats stay E2EE) | Backend: automated test. Client: not run on a device |
| GIF library ("My GIFs") | Implemented (local library) | `user_gifs`, `GET/POST/DELETE /me/gifs`, message type `gif`; recipients of a sent GIF can download it (access check added in `files.js`) | GIF picker in attach sheet: grid of saved GIFs, "Add GIF" from device, long-press to delete, tap to send | Backend: automated test. Client: not run on a device. No online GIF search (needs a Tenor/Giphy API key) |
| Custom status | Implemented | `users.custom_status` / `custom_status_emoji`, `PATCH /me/status`; returned on all user objects | Emoji + text fields in Profile edit; shown in Settings card and user profile | Backend: automated test |
| NOVA ID + QR | Implemented | Unique 9-digit `nova_id` per user (assigned at registration), `GET /me/nova-id` (returns `nova://u/<id>`), `GET /nova-id/:novaId` | NOVA ID screen with QR code (`qr_flutter`), copy button, lookup by ID and open chat; entry in Settings and Profile edit | Backend: automated test. QR camera scan is not included (ID is typed manually) |
| App lock | Implemented (PIN) | none (device-local) | `AppLockController`: salt + SHA-256 PIN hash in secure storage; lock screen at app start; enable/disable/change PIN in Privacy & Security; wrong PIN is rejected | Not run on a device. Biometric unlock is not included |
| Official NOVA Bot + verified badge | Implemented | Bot account `@nova` seeded with `is_verified=1` at startup; `GET /bot`; auto-replies to `/start`, `/help`, `/id`, `/status`; `isVerified` on all user objects | Blue check next to verified names (chat header, profile, settings, bot entries), "NOVA Bot" shortcuts in Settings and New chat | Backend: automated test |
| Background push (FCM/Windows) | Partial (unchanged) | Push token registration exists (`PATCH /me/devices/:id`) | No background push service | Needs a Firebase project (`google-services.json`, server key) which was not provided |
| Cloud deployment independent of this PC | **Blocked** | `backend/Dockerfile` + `render.yaml` blueprint + instructions added | Build workflow already takes `NOVA_SERVER_URL` | No hosting account or API token is available in this environment; free hosts tested earlier without an account had unstable tunnels |

## 2. Previous round (still valid)

- Registration verifies accounts immediately when no email provider is configured (`NOVA_EMAIL_MODE=console` or no Resend key); OTP stays optional via `NOVA_REQUIRE_EMAIL_VERIFICATION=1`.
- Server address field is removed from Welcome, Login and Settings; the URL is set at build time with `NOVA_SERVER_URL`.
- Calls signaling fixes: replay of ringing/accepted calls on reconnect, 45 s no-answer timeout, `GET /calls/:id`, `409 CALL_IN_PROGRESS`, clear declined/canceled/missed messages, permission errors, camera switch.
- Forward: decrypts and re-sends through the normal path (re-encrypts for private chats); "Save to Saved Messages"; multi-target forward. Deleting a forwarded attachment no longer breaks the original.
- Android manifest declares camera/microphone/network permissions and cleartext mode; CI runs `flutter analyze --no-fatal-infos`.

## 3. Verified in this round

- `cd backend && npm test`: **17 tests, 17 pass, 0 fail** locally (Node 26) and in GitHub Actions CI (Node 22, run `51314357979`).
  - New tests in `backend/tests/features.test.js`: NOVA ID + custom status + official bot reply; poll create/vote/toggle/validation/multiple; folders create/add/replace/remove/permissions; stories post/visibility/view/delete/image story; stickers + My GIFs + recipient download access.
- `flutter analyze --no-fatal-infos`: **success** (0 errors, 0 warnings; run `51314357979`).
- Build apps run `51314992577`: **build-android and build-windows success** (with `record`, `audioplayers`, `qr_flutter`, `crypto` added). Input: `server_url=http://192.168.1.102:8787`.
- Artifacts: APK (`dist/NOVA-Messenger-test.apk`, 99.6 MB) and Windows zip (`dist/NOVA-Messenger-windows.zip`, 23.9 MB) downloaded. The AAB artifact (about 80 MB) was not downloaded in this round because the GitHub artifact download was very slow; rerun the download with `dist/tools/download_artifacts.sh 51314992577` if needed.

## 4. Remaining risks and limits

- **No device testing**: the app was not run on a phone or a PC in this session because no Flutter SDK or device is available here. The new UI flows (stories, poll voting, voice recording/playback, stickers, GIF library, folders, NOVA ID screen, app lock, bot chat) compile and analyze cleanly but were not exercised interactively.
- **Calls media**: real WebRTC audio/video between two physical devices is still unverified; TURN is not configured.
- **Cloud**: until a host account/token is supplied, the APK/Windows build points to the LAN address `http://192.168.1.102:8787` and only works while the PC runs the backend on the same Wi-Fi. Northflank (free credits with volumes) is the recommended target; see `DEPLOYMENT.md`.
- **Background push** needs a Firebase project.
- **APK signing**: debug-signed; uninstall the previous app before installing.
- **Exposed GitHub token** from the earlier round: still not revoked by the user (outside this repo's control).

## 5. Next steps to finish the cloud migration

1. Create a free Northflank account (or Render/Koyeb if you accept ephemeral data) and give me the API token, **or** follow `DEPLOYMENT.md` section 3 in the dashboard.
2. I deploy the backend, run `dist/tools/verify_cloud.mjs https://<domain>`, set `NOVA_SERVER_URL` and rebuild APK/AAB/Windows.
3. Then test calls and the new features on two real devices.
