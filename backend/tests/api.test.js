import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createApp, runMaintenance } from '../src/app.js';

let app;
let base;
let rootUrl;
let wsBase;
let tmpDir;
const sockets = new Set();

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'nova-test-'));
  app = createApp({
    port: 0,
    host: '127.0.0.1',
    dbPath: path.join(tmpDir, 'test.sqlite'),
    uploadDir: path.join(tmpDir, 'uploads'),
    jwtSecret: 'unit-test-secret',
    devCodes: true,
    requireEmailVerification: true,
    rateAuthMax: 5000,
    rateApiMax: 500000,
  });
  const { port } = await app.start();
  rootUrl = `http://127.0.0.1:${port}`;
  base = `${rootUrl}/api/v1`;
  wsBase = `ws://127.0.0.1:${port}/ws`;
});

after(async () => {
  for (const ws of sockets) {
    try {
      ws.close();
    } catch {
      /* ignore */
    }
  }
  if (app) await app.close();
  try {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  } catch {
    /* ignore */
  }
});

async function api(pathname, { method = 'GET', token, body, headers = {}, raw } = {}) {
  const init = { method, headers: { ...headers } };
  if (token) init.headers.authorization = `Bearer ${token}`;
  if (raw !== undefined) {
    init.body = raw;
  } else if (body !== undefined) {
    init.headers['content-type'] = 'application/json';
    init.body = JSON.stringify(body);
  }
  const res = await fetch(base + pathname, init);
  const text = await res.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : null;
  } catch {
    data = text;
  }
  return { status: res.status, data, headers: res.headers };
}

let deviceCounter = 0;
async function createAccount(username, email) {
  const reg = await api('/auth/register', {
    method: 'POST',
    body: { email, username, password: 'Password123', displayName: username },
  });
  assert.equal(reg.status, 201, `register ${username}: ${JSON.stringify(reg.data)}`);
  assert.ok(reg.data.devCode, 'dev code is returned in dev mode');
  const ver = await api('/auth/verify-email', { method: 'POST', body: { email, code: reg.data.devCode } });
  assert.equal(ver.status, 200, `verify ${username}`);
  const login = await api('/auth/login', {
    method: 'POST',
    body: {
      login: email,
      password: 'Password123',
      device: { id: `device-${++deviceCounter}`, name: `Device ${username}`, platform: 'test' },
    },
  });
  assert.equal(login.status, 200, `login ${username}: ${JSON.stringify(login.data)}`);
  return {
    user: login.data.user,
    token: login.data.accessToken,
    refreshToken: login.data.refreshToken,
    sessionId: login.data.sessionId,
    deviceId: login.data.deviceId,
    id: login.data.user.id,
    email,
    password: 'Password123',
  };
}

function connectWs(token) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(`${wsBase}?token=${encodeURIComponent(token)}`);
    sockets.add(ws);
    const events = [];
    const waiters = [];
    ws.addEventListener('message', (ev) => {
      let data;
      try {
        data = JSON.parse(ev.data);
      } catch {
        return;
      }
      for (let i = 0; i < waiters.length; i++) {
        const w = waiters[i];
        if (w.pred(data)) {
          waiters.splice(i, 1);
          clearTimeout(w.timer);
          w.resolve(data);
          return;
        }
      }
      events.push(data);
    });
    ws.addEventListener('open', () => {
      resolve({
        ws,
        events,
        send(obj) {
          ws.send(JSON.stringify(obj));
        },
        wait(type, pred = () => true, timeoutMs = 3000) {
          const idx = events.findIndex((e) => e.type === type && pred(e));
          if (idx >= 0) return Promise.resolve(events.splice(idx, 1)[0]);
          return new Promise((res, rej) => {
            const timer = setTimeout(() => {
              const i = waiters.findIndex((w) => w.timer === timer);
              if (i >= 0) waiters.splice(i, 1);
              rej(new Error(`timeout waiting for ${type}; seen: ${events.map((e) => e.type).join(',')}`));
            }, timeoutMs);
            waiters.push({
              pred: (e) => e.type === type && pred(e),
              resolve: res,
              timer,
            });
          });
        },
        close() {
          try {
            ws.close();
          } catch {
            /* ignore */
          }
          sockets.delete(ws);
        },
      });
    });
    ws.addEventListener('error', () => reject(new Error('WebSocket connection error')));
  });
}

let alice;
let bob;
let charlie;
let dave;
let erin;

test('health and info endpoints', async () => {
  const health = await fetch(`${rootUrl}/health`);
  assert.equal(health.status, 200);
  const healthData = await health.json();
  assert.equal(healthData.ok, true);
  assert.equal(healthData.name, 'NOVA Messenger');
  const info = await fetch(`${base}/info`);
  const infoData = await info.json();
  assert.equal(infoData.features.e2eePrivate, true);
});

test('account lifecycle: validation, verification, login, tampered token', async () => {
  const bad = await api('/auth/register', {
    method: 'POST',
    body: { email: 'not-an-email', username: 'x', password: '123', displayName: 'x' },
  });
  assert.equal(bad.status, 400);

  const weak = await api('/auth/register', {
    method: 'POST',
    body: { email: 'weak@example.com', username: 'weakuser', password: 'password', displayName: 'Weak' },
  });
  assert.equal(weak.status, 400);

  alice = await createAccount('alice', 'alice@example.com');

  const dupUser = await api('/auth/register', {
    method: 'POST',
    body: { email: 'alice2@example.com', username: 'alice', password: 'Password123' },
  });
  assert.equal(dupUser.status, 409);
  assert.equal(dupUser.data.error.code, 'USERNAME_TAKEN');

  const dupEmail = await api('/auth/register', {
    method: 'POST',
    body: { email: 'alice@example.com', username: 'alice2', password: 'Password123' },
  });
  assert.equal(dupEmail.status, 409);

  const wrongLogin = await api('/auth/login', {
    method: 'POST',
    body: { login: 'alice@example.com', password: 'WrongPassword1' },
  });
  assert.equal(wrongLogin.status, 401);

  const me = await api('/me', { token: alice.token });
  assert.equal(me.status, 200);
  assert.equal(me.data.user.email, 'alice@example.com');
  assert.equal(me.data.user.emailVerified, true);

  const noAuth = await api('/me');
  assert.equal(noAuth.status, 401);

  const tampered = `${alice.token.slice(0, -3)}abc`;
  const tamperedRes = await api('/me', { token: tampered });
  assert.equal(tamperedRes.status, 401);

  // Refresh token rotation
  const refreshed = await api('/auth/refresh', { method: 'POST', body: { refreshToken: alice.refreshToken } });
  assert.equal(refreshed.status, 200);
  assert.notEqual(refreshed.data.refreshToken, alice.refreshToken);
  alice.token = refreshed.data.accessToken;
  alice.refreshToken = refreshed.data.refreshToken;
  const reused = await api('/auth/refresh', { method: 'POST', body: { refreshToken: 'invalid-refresh-token-value-123' } });
  assert.equal(reused.status, 401);

  // Forgotten password flow
  bob = await createAccount('bob', 'bob@example.com');
  charlie = await createAccount('charlie', 'charlie@example.com');
  dave = await createAccount('dave', 'dave@example.com');
  erin = await createAccount('erin', 'erin@example.com');

  const forgot = await api('/auth/forgot-password', { method: 'POST', body: { email: 'charlie@example.com' } });
  assert.equal(forgot.status, 200);
  const reset = await api('/auth/reset-password', {
    method: 'POST',
    body: { email: 'charlie@example.com', code: forgot.data.devCode, newPassword: 'NewPassword456' },
  });
  assert.equal(reset.status, 200);
  // All sessions revoked after password reset
  const afterReset = await api('/me', { token: charlie.token });
  assert.equal(afterReset.status, 401);
  const reLogin = await api('/auth/login', {
    method: 'POST',
    body: { login: 'charlie', password: 'NewPassword456', device: { id: 'charlie-2', name: 'Charlie PC', platform: 'test' } },
  });
  assert.equal(reLogin.status, 200);
  charlie.token = reLogin.data.accessToken;
  charlie.refreshToken = reLogin.data.refreshToken;
  charlie.sessionId = reLogin.data.sessionId;
  charlie.deviceId = reLogin.data.deviceId;
  charlie.password = 'NewPassword456';
});

test('profile, settings, contacts, blocks, search', async () => {
  const update = await api('/me', {
    method: 'PATCH',
    token: alice.token,
    body: { displayName: 'Alice A', bio: 'NOVA user', username: 'alice_nova' },
  });
  assert.equal(update.status, 200);
  assert.equal(update.data.user.username, 'alice_nova');

  const taken = await api('/me', { method: 'PATCH', token: alice.token, body: { username: 'bob' } });
  assert.equal(taken.status, 409);

  const settings = await api('/me/settings', {
    method: 'PATCH',
    token: alice.token,
    body: { theme: 'dark', language: 'fa', lastSeenPrivacy: 'contacts', notificationPreview: false, fontScale: 1.1 },
  });
  assert.equal(settings.status, 200);
  assert.equal(settings.data.settings.theme, 'dark');
  assert.equal(settings.data.settings.notificationPreview, false);

  const badSettings = await api('/me/settings', {
    method: 'PATCH',
    token: alice.token,
    body: { lastSeenPrivacy: 'everyone-on-earth' },
  });
  assert.equal(badSettings.status, 400);

  const search = await api('/users/search?q=bo', { token: alice.token });
  assert.equal(search.status, 200);
  assert.ok(search.data.users.some((u) => u.username === 'bob'));

  // SQL-injection style input is treated as data by parameterized queries.
  const inj = await api(`/users/search?q=${encodeURIComponent("' OR 1=1 --")}`, { token: alice.token });
  assert.equal(inj.status, 200);
  assert.equal(inj.data.users.length, 0);

  const addContact = await api('/contacts', { method: 'POST', token: alice.token, body: { userId: bob.id } });
  assert.equal(addContact.status, 201);
  const contacts = await api('/contacts', { token: alice.token });
  assert.ok(contacts.data.contacts.some((c) => c.id === bob.id));

  const profile = await api(`/users/${bob.id}`, { token: alice.token });
  assert.equal(profile.status, 200);
  assert.equal(profile.data.user.username, 'bob');
});

test('private chat: online delivery, receipts, idempotency, edit, reactions, pin, delete, clear', async () => {
  const aliceWs = await connectWs(alice.token);
  const bobWs = await connectWs(bob.token);
  await aliceWs.wait('ready');
  await bobWs.wait('ready');

  const convRes = await api('/conversations/private', { method: 'POST', token: alice.token, body: { userId: bob.id } });
  assert.equal(convRes.status, 201, JSON.stringify(convRes.data));
  const conv = convRes.data.conversation;
  assert.equal(conv.type, 'private');
  assert.equal(conv.peer.id, bob.id);

  const sameRes = await api('/conversations/private', { method: 'POST', token: bob.token, body: { userId: alice.id } });
  assert.equal(sameRes.status, 200);
  assert.equal(sameRes.data.conversation.id, conv.id);

  // Online message delivery
  const sent = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'm-1', body: 'Hello Bob', type: 'text' },
  });
  assert.equal(sent.status, 201, JSON.stringify(sent.data));
  const msg = sent.data.message;
  assert.equal(msg.body, 'Hello Bob');

  const deliveredEvent = await bobWs.wait('message.new', (e) => e.message.id === msg.id);
  assert.equal(deliveredEvent.message.body, 'Hello Bob');
  assert.equal(deliveredEvent.conversationId, conv.id);

  // Bob acknowledges delivery; Alice receives receipt
  bobWs.send({ type: 'delivered', messageIds: [msg.id] });
  const receipt = await aliceWs.wait('receipt.updated', (e) => e.messageId === msg.id);
  assert.equal(receipt.status, 'delivered');

  // Bob marks read; Alice receives read receipt
  const read = await api(`/messages/${msg.id}/read`, { method: 'POST', token: bob.token });
  assert.equal(read.status, 200);
  const readReceipt = await aliceWs.wait('receipt.updated', (e) => e.messageId === msg.id && e.status === 'read');
  assert.equal(readReceipt.userId, bob.id);

  // Idempotency: resending the same clientMsgId must not duplicate
  const resend = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'm-1', body: 'Hello again', type: 'text' },
  });
  assert.equal(resend.status, 200);
  assert.equal(resend.data.duplicate, true);
  assert.equal(resend.data.message.id, msg.id);

  const list = await api(`/conversations/${conv.id}/messages`, { token: bob.token });
  assert.equal(list.status, 200);
  assert.equal(list.data.messages.length, 1);
  assert.ok(list.data.messages[0].receipts.some((r) => r.userId === bob.id && r.status === 'read'));

  // Edit message
  const edited = await api(`/messages/${msg.id}`, {
    method: 'PATCH',
    token: alice.token,
    body: { text: 'Hello Bob (edited)' },
  });
  assert.equal(edited.status, 200);
  assert.equal(edited.data.message.body, 'Hello Bob (edited)');
  assert.ok(edited.data.message.editedAt);
  await bobWs.wait('message.updated', (e) => e.message.id === msg.id && e.message.body.includes('edited'));

  // Bob cannot edit Alice's message
  const forbiddenEdit = await api(`/messages/${msg.id}`, {
    method: 'PATCH',
    token: bob.token,
    body: { text: 'hacked' },
  });
  assert.equal(forbiddenEdit.status, 403);

  // Reactions
  const react = await api(`/messages/${msg.id}/reactions`, { method: 'POST', token: bob.token, body: { emoji: '👍' } });
  assert.equal(react.status, 200);
  assert.equal(react.data.added, true);
  assert.equal(react.data.reactions[0].count, 1);
  await aliceWs.wait('message.reaction', (e) => e.messageId === msg.id);
  const toggle = await api(`/messages/${msg.id}/reactions`, { method: 'POST', token: bob.token, body: { emoji: '👍' } });
  assert.equal(toggle.data.added, false);
  assert.equal(toggle.data.reactions.length, 0);

  // Pin
  const pinned = await api(`/messages/${msg.id}/pin`, { method: 'POST', token: alice.token, body: { pin: true } });
  assert.equal(pinned.status, 200);
  assert.equal(pinned.data.message.pinned, true);
  const pinnedList = await api(`/conversations/${conv.id}/pinned`, { token: bob.token });
  assert.equal(pinnedList.data.messages.length, 1);

  // Reply preview reference
  const reply = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: bob.token,
    body: { clientMsgId: 'm-2', body: 'Replying to you', replyToId: msg.id },
  });
  assert.equal(reply.status, 201);
  assert.equal(reply.data.message.replyToId, msg.id);

  // Delete for everyone
  const del = await api(`/messages/${msg.id}?scope=all`, { method: 'DELETE', token: alice.token });
  assert.equal(del.status, 200);
  await bobWs.wait('message.deleted', (e) => e.messageId === msg.id && e.scope === 'all');
  const afterDelete = await api(`/conversations/${conv.id}/messages`, { token: bob.token });
  const tombstone = afterDelete.data.messages.find((m) => m.id === msg.id);
  assert.ok(tombstone.deletedAt);
  assert.equal(tombstone.body, '');

  // Alice cannot delete Bob's reply for everyone in a private chat
  const delForbidden = await api(`/messages/${reply.data.message.id}?scope=all`, { method: 'DELETE', token: alice.token });
  assert.equal(delForbidden.status, 403);

  // Clear history for Bob only
  const clear = await api(`/conversations/${conv.id}/clear`, { method: 'POST', token: bob.token });
  assert.equal(clear.status, 200);
  const bobList = await api(`/conversations/${conv.id}/messages`, { token: bob.token });
  assert.equal(bobList.data.messages.length, 0);
  const aliceList = await api(`/conversations/${conv.id}/messages`, { token: alice.token });
  assert.equal(aliceList.data.messages.length, 2);

  // Conversation list includes unread and last message
  const convList = await api('/conversations', { token: bob.token });
  assert.equal(convList.status, 200);
  assert.ok(convList.data.conversations.some((c) => c.id === conv.id));

  // Mute / archive / pin conversation
  const patched = await api(`/conversations/${conv.id}`, {
    method: 'PATCH',
    token: bob.token,
    body: { pinned: true, archived: true, mutedUntil: Date.now() + 3600000 },
  });
  assert.equal(patched.status, 200);
  assert.equal(patched.data.conversation.pinned, true);
  assert.equal(patched.data.conversation.archived, true);

  // Offline queue scenario: Bob disconnects, Alice sends, message stays queued until Bob reconnects
  bobWs.close();
  await new Promise((r) => setTimeout(r, 100));

  const offlineSent = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'm-offline', body: 'Sent while you were offline' },
  });
  assert.equal(offlineSent.status, 201);
  const offlineMsgId = offlineSent.data.message.id;

  const queuedRow = app.db
    .prepare("SELECT * FROM delivery_queue WHERE message_id = ? AND recipient_id = ? AND status = 'pending'")
    .get(offlineMsgId, bob.id);
  assert.ok(queuedRow, 'message is stored in the offline delivery queue');

  const bobWs2 = await connectWs(bob.token);
  await bobWs2.wait('ready');
  const queuedEvent = await bobWs2.wait('message.new', (e) => e.message.id === offlineMsgId);
  assert.equal(queuedEvent.queued, true);
  assert.equal(queuedEvent.message.body, 'Sent while you were offline');
  bobWs2.send({ type: 'delivered', messageIds: [offlineMsgId] });
  const offlineReceipt = await aliceWs.wait('receipt.updated', (e) => e.messageId === offlineMsgId);
  assert.equal(offlineReceipt.status, 'delivered');
  await new Promise((r) => setTimeout(r, 100));
  const queueAfter = app.db.prepare('SELECT status FROM delivery_queue WHERE message_id = ? AND recipient_id = ?').get(offlineMsgId, bob.id);
  assert.equal(queueAfter.status, 'delivered');

  // Typing indicator relay
  aliceWs.send({ type: 'typing', conversationId: conv.id, isTyping: true });
  const typingEvent = await bobWs2.wait('typing', (e) => e.conversationId === conv.id && e.userId === alice.id);
  assert.equal(typingEvent.isTyping, true);

  // Blocked users cannot message each other
  const block = await api('/blocks', { method: 'POST', token: bob.token, body: { userId: alice.id } });
  assert.equal(block.status, 200);
  const blockedSend = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'm-blocked', body: 'Should fail' },
  });
  assert.equal(blockedSend.status, 403);
  assert.equal(blockedSend.data.error.code, 'BLOCKED');
  const unblock = await api(`/blocks/${alice.id}`, { method: 'DELETE', token: bob.token });
  assert.equal(unblock.status, 200);
  const unblockedSend = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'm-unblocked', body: 'Works again' },
  });
  assert.equal(unblockedSend.status, 201);

  // Search inside conversation (non-encrypted messages)
  const found = await api(`/conversations/${conv.id}/messages/search?q=Works`, { token: bob.token });
  assert.equal(found.status, 200);
  assert.ok(found.data.messages.some((m) => m.body === 'Works again'));

  aliceWs.close();
  bobWs2.close();
});

test('privacy: third user cannot read a private conversation', async () => {
  const convs = await api('/conversations', { token: alice.token });
  const conv = convs.data.conversations.find((c) => c.peer?.id === bob.id);
  assert.ok(conv, 'alice has a private conversation with bob');

  const charlieRead = await api(`/conversations/${conv.id}/messages`, { token: charlie.token });
  assert.equal(charlieRead.status, 403);

  const charlieSend = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: charlie.token,
    body: { body: 'intrusion' },
  });
  assert.equal(charlieSend.status, 403);

  const messages = await api(`/conversations/${conv.id}/messages`, { token: alice.token });
  const someMessage = messages.data.messages[0];
  const charlieMessage = await api(`/messages/${someMessage.id}`, { token: charlie.token });
  assert.equal(charlieMessage.status, 403);

  const charliePatch = await api(`/conversations/${conv.id}`, {
    method: 'PATCH',
    token: charlie.token,
    body: { pinned: true },
  });
  assert.equal(charliePatch.status, 403);

  const charlieReadAll = await api(`/conversations/${conv.id}/read`, { method: 'POST', token: charlie.token });
  assert.equal(charlieReadAll.status, 403);

  // Report abuse works
  const report = await api('/reports', {
    method: 'POST',
    token: charlie.token,
    body: { targetType: 'user', targetId: alice.id, reason: 'spam', details: 'test report' },
  });
  assert.equal(report.status, 201);
  const myReports = await api('/me/reports', { token: charlie.token });
  assert.equal(myReports.data.reports.length, 1);
});

test('files: encrypted upload, authorized download, type and size checks', async () => {
  const convs = await api('/conversations', { token: alice.token });
  const conv = convs.data.conversations.find((c) => c.peer?.id === bob.id);
  const payload = Buffer.from('encrypted-bytes-'.repeat(100));

  const upload = await fetch(`${base}/files/upload?conversationId=${conv.id}`, {
    method: 'POST',
    headers: {
      authorization: `Bearer ${alice.token}`,
      'x-file-name': encodeURIComponent('secret.pdf'),
      'x-file-mime': 'application/pdf',
      'x-encrypted': '1',
      'content-type': 'application/octet-stream',
    },
    body: payload,
  });
  assert.equal(upload.status, 201);
  const uploadData = await upload.json();
  const attachment = uploadData.attachment;
  assert.equal(attachment.fileName, 'secret.pdf');
  assert.equal(attachment.size, payload.length);
  assert.equal(attachment.encrypted, true);

  const download = await fetch(`${base}/files/${attachment.id}`, {
    headers: { authorization: `Bearer ${bob.token}` },
  });
  assert.equal(download.status, 200);
  const dlBuf = Buffer.from(await download.arrayBuffer());
  assert.ok(dlBuf.equals(payload));
  assert.equal(download.headers.get('content-type'), 'application/octet-stream');
  assert.equal(download.headers.get('x-content-type-options'), 'nosniff');

  const notMember = await fetch(`${base}/files/${attachment.id}`, {
    headers: { authorization: `Bearer ${charlie.token}` },
  });
  assert.equal(notMember.status, 403);

  // Message with attachment reference
  const msg = await api(`/conversations/${conv.id}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'file-msg-1', type: 'file', attachmentId: attachment.id, encrypted: true, body: '{"v":1}' },
  });
  assert.equal(msg.status, 201);
  assert.equal(msg.data.message.attachmentId, attachment.id);

  // Dangerous MIME type is rejected for unencrypted uploads
  const htmlUpload = await fetch(`${base}/files/upload?conversationId=${conv.id}`, {
    method: 'POST',
    headers: {
      authorization: `Bearer ${alice.token}`,
      'x-file-name': 'evil.html',
      'x-file-mime': 'text/html',
      'content-type': 'text/html',
    },
    body: '<script>alert(1)</script>',
  });
  assert.equal(htmlUpload.status, 415);

  // Unauthenticated upload is rejected
  const anon = await fetch(`${base}/files/upload?conversationId=${conv.id}`, {
    method: 'POST',
    headers: { 'x-file-name': 'a.pdf', 'x-file-mime': 'application/pdf' },
    body: 'x',
  });
  assert.equal(anon.status, 401);

  // Delete by non-owner is forbidden
  const delForbidden = await api(`/files/${attachment.id}`, { method: 'DELETE', token: bob.token });
  assert.equal(delForbidden.status, 403);
});

test('groups: membership, roles, permissions, invites, deletion', async () => {
  const aliceWs = await connectWs(alice.token);
  const bobWs = await connectWs(bob.token);
  const charlieWs = await connectWs(charlie.token);
  await aliceWs.wait('ready');
  await bobWs.wait('ready');
  await charlieWs.wait('ready');

  const created = await api('/groups', {
    method: 'POST',
    token: alice.token,
    body: { title: 'NOVA Team', description: 'Core team', memberIds: [bob.id, charlie.id] },
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  const groupId = created.data.conversation.id;
  assert.equal(created.data.group.members.length, 3);

  const bobNew = await bobWs.wait('conversation.new', (e) => e.conversation.id === groupId);
  assert.equal(bobNew.conversation.type, 'group');

  const hi = await api(`/conversations/${groupId}/messages`, {
    method: 'POST',
    token: bob.token,
    body: { clientMsgId: 'g-1', body: 'Hello group' },
  });
  assert.equal(hi.status, 201);
  const charlieGot = await charlieWs.wait('message.new', (e) => e.message.id === hi.data.message.id);
  assert.equal(charlieGot.message.body, 'Hello group');
  await aliceWs.wait('message.new', (e) => e.message.id === hi.data.message.id);

  // Member cannot add members
  const addByMember = await api(`/groups/${groupId}/members`, {
    method: 'POST',
    token: charlie.token,
    body: { userIds: [dave.id] },
  });
  assert.equal(addByMember.status, 403);

  // Owner adds Dave
  const addDave = await api(`/groups/${groupId}/members`, {
    method: 'POST',
    token: alice.token,
    body: { userIds: [dave.id] },
  });
  assert.equal(addDave.status, 200);
  assert.deepEqual(addDave.data.added, [dave.id]);

  // Promote Bob to admin
  const promote = await api(`/groups/${groupId}/members/${bob.id}`, {
    method: 'PATCH',
    token: alice.token,
    body: { role: 'admin' },
  });
  assert.equal(promote.status, 200);

  // Bob as admin adds new member via invite link
  const invite = await api(`/groups/${groupId}/invites`, {
    method: 'POST',
    token: bob.token,
    body: { maxUses: 1, expiresInHours: 24 },
  });
  assert.equal(invite.status, 201);
  const join = await api(`/invites/${invite.data.invite.code}/join`, { method: 'POST', token: erin.token });
  assert.equal(join.status, 200);
  assert.equal(join.data.conversation.id, groupId);
  const reuse = await api(`/invites/${invite.data.invite.code}/join`, { method: 'POST', token: dave.token });
  assert.equal(reuse.status, 410);

  // Restricted member cannot post
  const restrict = await api(`/groups/${groupId}/members/${charlie.id}`, {
    method: 'PATCH',
    token: alice.token,
    body: { canPost: false, canMedia: false },
  });
  assert.equal(restrict.status, 200);
  const blockedPost = await api(`/conversations/${groupId}/messages`, {
    method: 'POST',
    token: charlie.token,
    body: { body: 'should be blocked' },
  });
  assert.equal(blockedPost.status, 403);

  // Admin cannot change admin roles (owner only)
  const roleByAdmin = await api(`/groups/${groupId}/members/${charlie.id}`, {
    method: 'PATCH',
    token: bob.token,
    body: { role: 'admin' },
  });
  assert.equal(roleByAdmin.status, 403);

  // Restore Charlie's permission
  const restore = await api(`/groups/${groupId}/members/${charlie.id}`, {
    method: 'PATCH',
    token: bob.token,
    body: { canPost: true, canMedia: true },
  });
  assert.equal(restore.status, 200);
  const allowedPost = await api(`/conversations/${groupId}/messages`, {
    method: 'POST',
    token: charlie.token,
    body: { body: 'can post again' },
  });
  assert.equal(allowedPost.status, 201);

  // Group details
  const details = await api(`/groups/${groupId}`, { token: charlie.token });
  assert.equal(details.status, 200);
  assert.equal(details.data.group.members.length, 5);

  // Leave group
  const leave = await api(`/groups/${groupId}/members/${dave.id}`, { method: 'DELETE', token: dave.token });
  assert.equal(leave.status, 200);
  const daveAfter = await api(`/groups/${groupId}`, { token: dave.token });
  assert.equal(daveAfter.status, 403);

  // Non-owner cannot delete group
  const delByAdmin = await api(`/groups/${groupId}`, { method: 'DELETE', token: bob.token });
  assert.equal(delByAdmin.status, 403);

  // Owner delete cascades
  const del = await api(`/groups/${groupId}`, { method: 'DELETE', token: alice.token });
  assert.equal(del.status, 200);
  const gone = await api(`/groups/${groupId}`, { token: alice.token });
  assert.equal(gone.status, 404);

  aliceWs.close();
  bobWs.close();
  charlieWs.close();
});

test('channels: public and private channels, posts, views, admins, rate limit', async () => {
  const aliceWs = await connectWs(alice.token);
  const bobWs = await connectWs(bob.token);
  await aliceWs.wait('ready');
  await bobWs.wait('ready');

  const created = await api('/channels', {
    method: 'POST',
    token: alice.token,
    body: { title: 'NOVA News', username: 'novanews', description: 'Official news', isPublic: true },
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  const channelId = created.data.channel.id;
  assert.equal(created.data.channel.username, 'novanews');

  const takeUsername = await api('/channels', {
    method: 'POST',
    token: bob.token,
    body: { title: 'Other', username: 'novanews' },
  });
  assert.equal(takeUsername.status, 409);

  // Public channel info is readable by anyone
  const anonInfo = await api(`/channels/username/novanews`, { token: charlie.token });
  assert.equal(anonInfo.status, 200);
  assert.equal(anonInfo.data.channel.isMember, false);

  // Bob subscribes, cannot post until admin
  const sub = await api(`/channels/${channelId}/subscribe`, { method: 'POST', token: bob.token });
  assert.equal(sub.status, 200);
  assert.equal(sub.data.channel.isMember, true);
  assert.equal(sub.data.channel.subscriberCount, 2);

  const bobPost = await api(`/channels/${channelId}/posts`, {
    method: 'POST',
    token: bob.token,
    body: { body: 'Subscriber cannot post' },
  });
  assert.equal(bobPost.status, 403);

  // Owner posts; subscriber and non-member can read
  const post = await api(`/channels/${channelId}/posts`, {
    method: 'POST',
    token: alice.token,
    body: { clientMsgId: 'post-1', body: 'Welcome to NOVA News' },
  });
  assert.equal(post.status, 201);
  const postId = post.data.post.id;
  const bobEvent = await bobWs.wait('message.new', (e) => e.message.id === postId);
  assert.equal(bobEvent.message.body, 'Welcome to NOVA News');

  const publicPosts = await api(`/channels/${channelId}/posts`, { token: charlie.token });
  assert.equal(publicPosts.status, 200);
  assert.equal(publicPosts.data.posts.length, 1);

  // View counter increments once per user
  const view1 = await api(`/channels/${channelId}/posts/${postId}/view`, { method: 'POST', token: charlie.token });
  assert.equal(view1.data.views, 1);
  const view2 = await api(`/channels/${channelId}/posts/${postId}/view`, { method: 'POST', token: charlie.token });
  assert.equal(view2.data.views, 1);
  const view3 = await api(`/channels/${channelId}/posts/${postId}/view`, { method: 'POST', token: bob.token });
  assert.equal(view3.data.views, 2);

  // Non-member cannot react to posts; member can
  const nonMemberReact = await api(`/messages/${postId}/reactions`, {
    method: 'POST',
    token: charlie.token,
    body: { emoji: '🔥' },
  });
  assert.equal(nonMemberReact.status, 403);
  const memberReact = await api(`/messages/${postId}/reactions`, {
    method: 'POST',
    token: bob.token,
    body: { emoji: '🔥' },
  });
  assert.equal(memberReact.status, 200);

  // Owner promotes Bob to admin; Bob can post and edit
  const promote = await api(`/channels/${channelId}/admins`, {
    method: 'POST',
    token: alice.token,
    body: { userId: bob.id, role: 'admin' },
  });
  assert.equal(promote.status, 200);
  const bobAdminPost = await api(`/channels/${channelId}/posts`, {
    method: 'POST',
    token: bob.token,
    body: { clientMsgId: 'post-2', body: 'Bob admin post' },
  });
  assert.equal(bobAdminPost.status, 201);

  // Non-admin cannot edit owner's post
  const editForbidden = await api(`/channels/${channelId}/posts/${postId}`, {
    method: 'PATCH',
    token: charlie.token,
    body: { text: 'hacked' },
  });
  assert.equal(editForbidden.status, 403);

  // Owner edit
  const editPost = await api(`/channels/${channelId}/posts/${postId}`, {
    method: 'PATCH',
    token: alice.token,
    body: { text: 'Updated welcome message' },
  });
  assert.equal(editPost.status, 200);
  assert.equal(editPost.data.post.body, 'Updated welcome message');

  // Private channel requires invite
  const priv = await api('/channels', {
    method: 'POST',
    token: alice.token,
    body: { title: 'Secret', isPublic: false },
  });
  assert.equal(priv.status, 201);
  const privId = priv.data.channel.id;
  const privInfoOther = await api(`/channels/${privId}`, { token: bob.token });
  assert.equal(privInfoOther.status, 404);
  const privSub = await api(`/channels/${privId}/subscribe`, { method: 'POST', token: bob.token });
  assert.equal(privSub.status, 403);
  const privInvite = await api(`/groups/${privId}/invites`, {
    method: 'POST',
    token: alice.token,
    body: { maxUses: 5 },
  });
  assert.equal(privInvite.status, 201);
  const privJoin = await api(`/invites/${privInvite.data.invite.code}/join`, { method: 'POST', token: bob.token });
  assert.equal(privJoin.status, 200);
  const privInfoJoined = await api(`/channels/${privId}`, { token: bob.token });
  assert.equal(privInfoJoined.status, 200);

  // Channel post rate limit: 30 posts per minute per user (bob already posted 1)
  let limited = false;
  for (let i = 0; i < 32; i++) {
    const r = await api(`/channels/${channelId}/posts`, {
      method: 'POST',
      token: bob.token,
      body: { body: `flood ${i}` },
    });
    if (r.status === 429) {
      limited = true;
      break;
    }
  }
  assert.ok(limited, 'channel post rate limit triggers');

  // Subscribers list is admin-only
  const subsForbidden = await api(`/channels/${channelId}/subscribers`, { token: charlie.token });
  assert.equal(subsForbidden.status, 403);

  // Unsubscribe
  const unsub = await api(`/channels/${channelId}/unsubscribe`, { method: 'POST', token: bob.token });
  assert.equal(unsub.status, 200);
  const bobInfo = await api(`/channels/${channelId}`, { token: bob.token });
  assert.equal(bobInfo.data.channel.isMember, false);

  // Delete channel by owner only
  const delForbidden = await api(`/channels/${channelId}`, { method: 'DELETE', token: bob.token });
  assert.equal(delForbidden.status, 403);
  const del = await api(`/channels/${channelId}`, { method: 'DELETE', token: alice.token });
  assert.equal(del.status, 200);

  aliceWs.close();
  bobWs.close();
});

test('calls: signaling flow and RTC config', async () => {
  const aliceWs = await connectWs(alice.token);
  const bobWs = await connectWs(bob.token);
  await aliceWs.wait('ready');
  await bobWs.wait('ready');

  const rtc = await api('/rtc/config', { token: alice.token });
  assert.equal(rtc.status, 200);
  assert.ok(rtc.data.iceServers.length >= 1);

  const start = await api('/calls', { method: 'POST', token: alice.token, body: { calleeId: bob.id, type: 'audio' } });
  assert.equal(start.status, 201);
  const callId = start.data.call.id;

  const incoming = await bobWs.wait('call.incoming', (e) => e.call.id === callId);
  assert.equal(incoming.caller.id, alice.id);

  // Third user cannot accept
  const charlieAccept = await api(`/calls/${callId}/accept`, { method: 'POST', token: charlie.token });
  assert.equal(charlieAccept.status, 403);

  const accept = await api(`/calls/${callId}/accept`, { method: 'POST', token: bob.token });
  assert.equal(accept.status, 200);
  assert.equal(accept.data.call.status, 'accepted');
  await aliceWs.wait('call.accepted', (e) => e.call.id === callId);

  // Signaling relay
  aliceWs.send({ type: 'call.signal', callId, toUserId: bob.id, data: { sdp: { type: 'offer', sdp: 'v=0' } } });
  const signal = await bobWs.wait('call.signal', (e) => e.callId === callId);
  assert.equal(signal.fromUserId, alice.id);
  assert.equal(signal.data.sdp.type, 'offer');

  // Signaling to non-participant is dropped
  aliceWs.send({ type: 'call.signal', callId, toUserId: charlie.id, data: { sdp: 'x' } });
  await new Promise((r) => setTimeout(r, 100));

  const end = await api(`/calls/${callId}/end`, { method: 'POST', token: bob.token });
  assert.equal(end.status, 200);
  assert.equal(end.data.call.status, 'ended');
  await aliceWs.wait('call.ended', (e) => e.call.id === callId);

  const history = await api('/calls/history', { token: alice.token });
  assert.equal(history.status, 200);
  assert.ok(history.data.calls.some((c) => c.id === callId));

  aliceWs.close();
  bobWs.close();
});

test('devices, E2EE keys, session management, export and account deletion', async () => {
  // Upload device public keys (public material only)
  const keys = {
    identityKey: 'identity-public-key-material-0001',
    signedPrekey: 'signed-prekey-material-0001',
    prekeySignature: 'prekey-signature-material-0001',
    oneTimeKeys: ['otk-material-0000000001', 'otk-material-0000000002'],
  };
  const putKeys = await api(`/me/devices/${alice.deviceId}/keys`, { method: 'PUT', token: alice.token, body: keys });
  assert.equal(putKeys.status, 200, JSON.stringify(putKeys.data));

  const bobFetch = await api(`/users/${alice.id}/keys`, { token: bob.token });
  assert.equal(bobFetch.status, 200);
  assert.equal(bobFetch.data.devices[0].identityKey, keys.identityKey);

  // Non-contact user cannot fetch keys
  await api('/blocks', { method: 'POST', token: erin.token, body: { userId: dave.id } });
  const daveFetchErin = await api(`/users/${erin.id}/keys`, { token: dave.token });
  assert.equal(daveFetchErin.status, 403);

  // Bob cannot write keys to Alice's device
  const hijack = await api(`/me/devices/${alice.deviceId}/keys`, { method: 'PUT', token: bob.token, body: keys });
  assert.equal(hijack.status, 404);

  // Device list includes current session
  const devices = await api('/me/devices', { token: alice.token });
  assert.equal(devices.status, 200);
  assert.ok(devices.data.devices.some((d) => d.current === true));

  // Second login, then logout-others revokes the old session
  const second = await api('/auth/login', {
    method: 'POST',
    body: { login: alice.email, password: alice.password, device: { id: 'alice-second-device', name: 'Second', platform: 'test' } },
  });
  assert.equal(second.status, 200);
  const secondToken = second.data.accessToken;
  const logoutOthers = await api('/me/logout-others', { method: 'POST', token: secondToken });
  assert.equal(logoutOthers.status, 200);
  assert.ok(logoutOthers.data.revoked >= 1);
  const oldSession = await api('/me', { token: alice.token });
  assert.equal(oldSession.status, 401);
  // Continue tests with the surviving session
  alice.token = secondToken;
  const refreshedAlice = await api('/auth/refresh', { method: 'POST', body: { refreshToken: second.data.refreshToken } });
  assert.equal(refreshedAlice.status, 200);
  alice.token = refreshedAlice.data.accessToken;
  alice.refreshToken = refreshedAlice.data.refreshToken;

  // Password change requires current password and revokes other sessions
  const wrongPw = await api('/me/password', {
    method: 'POST',
    token: alice.token,
    body: { currentPassword: 'Wrong1234', newPassword: 'Password789' },
  });
  assert.equal(wrongPw.status, 401);
  const changePw = await api('/me/password', {
    method: 'POST',
    token: alice.token,
    body: { currentPassword: alice.password, newPassword: 'Password789' },
  });
  assert.equal(changePw.status, 200);
  alice.password = 'Password789';

  // Personal data export
  const exp = await api('/me/export', { token: alice.token });
  assert.equal(exp.status, 200);
  assert.equal(exp.data.account.email, alice.email);
  assert.ok(Array.isArray(exp.data.messages));

  // Account deletion (wrong password rejected first)
  const badDelete = await api('/me', { method: 'DELETE', token: dave.token, body: { password: 'WrongPassword1' } });
  assert.equal(badDelete.status, 401);
  const deleteRes = await api('/me', { method: 'DELETE', token: dave.token, body: { password: dave.password } });
  assert.equal(deleteRes.status, 200);
  const daveLogin = await api('/auth/login', {
    method: 'POST',
    body: { login: dave.email, password: dave.password },
  });
  assert.notEqual(daveLogin.status, 200);
  const daveMe = await api('/me', { token: dave.token });
  assert.equal(daveMe.status, 401);
});

test('queue retention maintenance removes old pending deliveries only', async () => {
  const old = Date.now() - 40 * 24 * 3600 * 1000;
  // Insert an old pending queue row referencing an existing message, if one exists
  const msg = app.db.prepare('SELECT * FROM messages LIMIT 1').get();
  if (msg) {
    app.db
      .prepare("INSERT OR IGNORE INTO delivery_queue (id, message_id, recipient_id, status, created_at) VALUES ('dlv_old_test', ?, ?, 'pending', ?)")
      .run(msg.id, charlie.id, old);
    runMaintenance(app.services);
    const row = app.db.prepare("SELECT * FROM delivery_queue WHERE id = 'dlv_old_test'").get();
    assert.equal(row, undefined);
  }
});

test('rate limiting on auth endpoints (isolated app)', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nova-rate-'));
  const rateApp = createApp({
    port: 0,
    host: '127.0.0.1',
    dbPath: path.join(dir, 'rate.sqlite'),
    uploadDir: path.join(dir, 'uploads'),
    jwtSecret: 'rate-test-secret',
    devCodes: true,
    rateAuthMax: 3,
  });
  const { port } = await rateApp.start();
  let got429 = false;
  for (let i = 0; i < 5; i++) {
    const res = await fetch(`http://127.0.0.1:${port}/api/v1/auth/login`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ login: 'nobody@example.com', password: 'WrongPassword1' }),
    });
    if (res.status === 429) {
      got429 = true;
      break;
    }
  }
  assert.ok(got429, 'auth rate limit returns 429');
  await rateApp.close();
  fs.rmSync(dir, { recursive: true, force: true });
});
