# Changelog

All notable changes to NOVA Messenger are documented in this file.

## [0.1.0] — 2026-12-22

First working MVP.

### Added
- **Backend (Node.js 22.5+, `node:sqlite`, `ws`)**
  - Account system: register, email verification, resend code, login, token
    refresh with rotation, logout, forgot/reset password, PBKDF2 password hashing.
  - Profile, username uniqueness, bio, avatar URL, settings, contacts, blocks,
    reports, personal data export, account soft-deletion.
  - Devices and sessions management; E2EE public key bundles per device.
  - Private and self chats, messages with idempotent `clientMsgId`, edit,
    delete for me / everyone, reactions, pins, replies, search, clear history,
    read/delivered receipts, typing, presence.
  - Offline delivery queue with acknowledgement and maintenance retention.
  - Groups: roles (owner/admin/member), permissions, invites, transfer
    ownership, delete.
  - Channels: public/private, usernames, subscribe/unsubscribe, posts,
    views, admins, subscribers list, rate limit.
  - Encrypted file upload/download with MIME allowlist and size limit.
  - 1:1 WebRTC call signalling (audio/video), call history, RTC ICE config.
  - WebSocket realtime hub with heartbeats, presence and queue drain.
  - Automated end-to-end tests (12 test groups, all passing).

- **Flutter client (Android + Windows)**
  - NOVA design system (dark/light, violet/electric/cyan palette, Persian RTL
    default, English option, Vazirmatn fallback font list).
  - Screens: splash, welcome, login, register, email verification, profile setup,
    home (chats/contacts/calls/settings), private/group/channel chat, new chat,
    create group/channel, group details, channel details, profile, user profile,
    privacy & security, devices, notification settings, notifications, search,
    media gallery, media viewer, call overlay.
  - Local SQLite cache and outbox; offline read and retry.
  - Private chat E2EE: X25519 + HKDF-SHA256 + AES-256-GCM per device, keys in
    platform secure storage.
  - Encrypted attachments with inline image preview and save-to-disk.
  - WebRTC 1:1 audio/video call UI with mute, camera toggle, ICE restart,
    incoming/outgoing flow.
  - In-app notification center and per-conversation mute/pin/archive.

### Known limitations
- No double ratchet / forward secrecy or key verification yet.
- Groups/channels are not end-to-end encrypted.
- FCM push and Windows system notifications are not integrated.
- No inline video playback or voice recording.
- Coordinates for location messages are entered manually (no GPS integration).
- Windows desktop build requires Visual Studio C++ build tools (blocked in the
  current environment); Android build requires a working Flutter/Android
  toolchain and network access to Flutter/Gradle artifact hosts.
