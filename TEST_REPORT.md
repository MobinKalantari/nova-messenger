# NOVA Messenger — Test Report

Date of this report: December 22, 2026.

## 1. Backend automated tests

Command:
```
cd backend
npm test
```
which runs `node --test --test-force-exit tests/`.

Result: **12 tests, 12 pass, 0 fail, 0 cancelled, 0 skipped** (duration ~4.6 s).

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

Covered by these tests: registration and email verification; login and refresh-token rotation; tampered access token rejection; profile and settings updates; contacts, blocks, reports; username search including SQL-injection-style input (no rows leaked); private message delivery, delivered/read receipts, idempotent resend, edit, reactions, pin, delete for me/everyone, clear history; third-party access denial (403); encrypted upload and authorized download; MIME allowlist and size rejection; group roles, invites, deletion; channel public/private reads, posts, views, admins, per-user rate limit; call create/accept/decline/cancel/end/signaling and RTC config; device key upload and ownership checks; session revocation; account export and soft delete; queue retention; auth rate limit (429).

## 2. Flutter client

Status: **built successfully on GitHub Actions** (run 51129009043).

Artifacts produced:
- Android APK: 47 MB (`android-apk`)
- Android AAB: 79 MB (`android-aab`)
- Windows app: 23 MB zip (`windows-app`)

Compile errors found and fixed during CI:
- `DateTime.fromMillisSinceEpoch` -> `fromMillisecondsSinceEpoch`
- `Message.isDeleted` missing `get`
- `Conversation` const constructor with mutable fields
- `FilePicker.platform` removed in v13 -> static `FilePicker.pickFile()`
- `PlatformFile.bytes` removed in v13 -> `readAsBytes()`
- `Stack` child widget syntax
- `screens_misc.dart` trailing paren
- Removed `image_picker` (replaced with `file_picker` to avoid Android lint bug)

What is implemented in source but not yet verified by a compiler:
- All screens and flows listed in README section 9.
- Private chat E2EE (X25519 + HKDF-SHA256 + AES-256-GCM).
- Encrypted attachments, offline outbox, WebRTC 1:1 calls.
- RTL Persian UI, dark/light themes, font scaling.

Risks to check on the first CI run:
- Riverpod 3 API calls (e.g. `Notifier.update` is defined locally; `ref.read(...).notifier` usage is consistent).
- flutter_webrtc 1.8 method names (`createPeerConnection`, `addTrack`, `onTrack`, `RTCPeerConnectionState`).
- sqflite_common_ffi `OpenDatabaseOptions` usage on Windows.
- `flutter create` platform scaffolding in CI may generate a sample test file; the workflow removes `test/widget_test.dart`.

## 3. Manual end-to-end scenarios

The following 10 scenarios from the project brief are **not yet run** because they need two running clients. They are expected to be exercised after the first successful CI build:

1. Online delivery with delivered/read receipts.
2. Offline queue delivery after reconnect.
3. Network interruption with no duplicate messages (idempotency).
4. Two-device sync (same account).
5. File send/receive with encryption.
6. Three-user group chat.
7. Audio call with reconnect.
8. Privacy isolation between unrelated users.
9. Reinstall/recovery policy (local data cleared, server data intact).
10. Quota/limit graceful errors.

Backend-side equivalents of scenarios 1, 2, 3, 8, 10 are covered by the automated tests. Scenarios 4, 5, 6, 7, 9 need real clients and are pending.

## 4. Known build blockers in this environment

- Visual Studio C++ Build Tools are not installed, so Windows desktop builds cannot run locally. They run on the `windows-latest` GitHub Actions runner.
- The Android SDK/JDK/Gradle cache exists locally, but the Flutter SDK and Google Maven artifacts are not fully available offline. CI runners have full internet access.
- No Firebase/FCM project or Windows push integration exists yet; notifications are in-app only.
- No release keystore exists yet; CI uses debug signing unless secrets are added.