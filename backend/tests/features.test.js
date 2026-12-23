import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createApp } from '../src/app.js';

let app;
let base;
let tmpDir;

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'nova-features-'));
  app = createApp({
    port: 0,
    host: '127.0.0.1',
    dbPath: path.join(tmpDir, 'test.sqlite'),
    uploadDir: path.join(tmpDir, 'uploads'),
    jwtSecret: 'features-test-secret',
    devCodes: true,
    requireEmailVerification: true,
    rateAuthMax: 5000,
    rateApiMax: 500000,
  });
  const { port } = await app.start();
  base = `http://127.0.0.1:${port}/api/v1`;
});

after(async () => {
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
  return { status: res.status, data };
}

let deviceCounter = 0;
async function createAccount(username) {
  const email = `${username}@example.com`;
  const reg = await api('/auth/register', {
    method: 'POST',
    body: { email, username, password: 'Password123', displayName: username },
  });
  assert.equal(reg.status, 201, `register ${username}: ${JSON.stringify(reg.data)}`);
  const ver = await api('/auth/verify-email', { method: 'POST', body: { email, code: reg.data.devCode } });
  assert.equal(ver.status, 200);
  const login = await api('/auth/login', {
    method: 'POST',
    body: {
      login: email,
      password: 'Password123',
      device: { id: `device-${++deviceCounter}`, name: `Device ${username}`, platform: 'test' },
    },
  });
  assert.equal(login.status, 200, JSON.stringify(login.data));
  return { user: login.data.user, token: login.data.accessToken };
}

test('NOVA ID, custom status and official bot', async () => {
  const alice = await createAccount('alicef');
  const idRes = await api('/me/nova-id', { token: alice.token });
  assert.equal(idRes.status, 200);
  assert.match(idRes.data.novaId, /^\d{9}$/);
  assert.equal(idRes.data.qr, `nova://u/${idRes.data.novaId}`);

  const lookup = await api(`/nova-id/${idRes.data.novaId}`, { token: alice.token });
  assert.equal(lookup.status, 200);
  assert.equal(lookup.data.user.id, alice.user.id);
  const missing = await api('/nova-id/999999999', { token: alice.token });
  assert.equal(missing.status, 404);

  const status = await api('/me/status', {
    method: 'PATCH',
    token: alice.token,
    body: { customStatus: 'Building NOVA', customStatusEmoji: '🚀' },
  });
  assert.equal(status.status, 200);
  assert.equal(status.data.user.customStatus, 'Building NOVA');
  assert.equal(status.data.user.customStatusEmoji, '🚀');

  const bot = await api('/bot', { token: alice.token });
  assert.equal(bot.status, 200);
  assert.equal(bot.data.user.username, 'nova');
  assert.equal(bot.data.user.isVerified, true);

  const conv = await api('/conversations/private', { method: 'POST', token: alice.token, body: { userId: bot.data.user.id } });
  assert.equal(conv.status, 201, JSON.stringify(conv.data));
  const convId = conv.data.conversation.id;
  const sent = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: alice.token,
    body: { type: 'text', body: '/id' },
  });
  assert.equal(sent.status, 201);
  const list = await api(`/conversations/${convId}/messages`, { token: alice.token });
  const reply = list.data.messages.find((m) => m.senderId === bot.data.user.id);
  assert.ok(reply, 'bot replied');
  assert.ok(reply.body.includes(idRes.data.novaId), 'bot reply contains the NOVA ID');
});

test('polls: create, vote, toggle, validation', async () => {
  const a = await createAccount('pollaf');
  const b = await createAccount('pollbf');
  const conv = await api('/conversations/private', { method: 'POST', token: a.token, body: { userId: b.user.id } });
  const convId = conv.data.conversation.id;

  const bad = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: a.token,
    body: { type: 'poll', poll: { question: 'Pick', options: ['only one'] } },
  });
  assert.equal(bad.status, 400);

  const created = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: a.token,
    body: { type: 'poll', poll: { question: 'Best color?', options: ['Violet', 'Cyan', 'Blue'] } },
  });
  assert.equal(created.status, 201, JSON.stringify(created.data));
  const message = created.data.message;
  assert.equal(message.type, 'poll');
  assert.equal(message.poll.question, 'Best color?');
  assert.deepEqual(message.poll.options, ['Violet', 'Cyan', 'Blue']);
  assert.equal(message.poll.totalVotes, 0);

  const voteB = await api(`/messages/${message.id}/poll/votes`, {
    method: 'POST',
    token: b.token,
    body: { optionIndex: 1 },
  });
  assert.equal(voteB.status, 200);
  assert.deepEqual(voteB.data.poll.counts, [0, 1, 0]);
  assert.deepEqual(voteB.data.poll.myVotes, [1]);
  assert.equal(voteB.data.poll.totalVotes, 1);

  // Single-choice poll: a second vote moves the vote instead of adding one.
  const voteA = await api(`/messages/${message.id}/poll/votes`, {
    method: 'POST',
    token: a.token,
    body: { optionIndex: 0 },
  });
  assert.deepEqual(voteA.data.poll.counts, [1, 1, 0]);
  const voteA2 = await api(`/messages/${message.id}/poll/votes`, {
    method: 'POST',
    token: a.token,
    body: { optionIndex: 2 },
  });
  assert.deepEqual(voteA2.data.poll.counts, [0, 1, 1]);
  assert.equal(voteA2.data.poll.totalVotes, 2);

  const invalid = await api(`/messages/${message.id}/poll/votes`, {
    method: 'POST',
    token: a.token,
    body: { optionIndex: 9 },
  });
  assert.equal(invalid.status, 400);

  const fetched = await api(`/messages/${message.id}/poll`, { token: b.token });
  assert.equal(fetched.status, 200);
  assert.deepEqual(fetched.data.poll.counts, [0, 1, 1]);

  // A multiple-choice poll allows toggling several options per user.
  const multi = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: a.token,
    body: { type: 'poll', poll: { question: 'Pick many', options: ['A', 'B'], multiple: true } },
  });
  assert.equal(multi.status, 201);
  const mid = multi.data.message.id;
  await api(`/messages/${mid}/poll/votes`, { method: 'POST', token: a.token, body: { optionIndex: 0 } });
  const both = await api(`/messages/${mid}/poll/votes`, { method: 'POST', token: a.token, body: { optionIndex: 1 } });
  assert.deepEqual(both.data.poll.counts, [1, 1]);
  const toggled = await api(`/messages/${mid}/poll/votes`, { method: 'POST', token: a.token, body: { optionIndex: 0 } });
  assert.deepEqual(toggled.data.poll.counts, [0, 1]);
});

test('chat folders: create, add, replace, remove', async () => {
  const a = await createAccount('foldaf');
  const b = await createAccount('foldbf');
  const c = await createAccount('foldcf');
  const convB = (await api('/conversations/private', { method: 'POST', token: a.token, body: { userId: b.user.id } })).data.conversation.id;
  const convC = (await api('/conversations/private', { method: 'POST', token: a.token, body: { userId: c.user.id } })).data.conversation.id;

  const empty = await api('/folders', { token: a.token });
  assert.deepEqual(empty.data.folders, []);

  const created = await api('/folders', { method: 'POST', token: a.token, body: { name: 'Work', conversationIds: [convB] } });
  assert.equal(created.status, 201);
  const folderId = created.data.folder.id;
  assert.deepEqual(created.data.folder.conversationIds, [convB]);

  const added = await api(`/folders/${folderId}/chats`, { method: 'POST', token: a.token, body: { conversationId: convC } });
  assert.equal(added.status, 200);
  assert.deepEqual(added.data.folder.conversationIds.sort(), [convB, convC].sort());

  // A conversation the user is not a member of is ignored, not stored.
  const convBFromOther = await api('/conversations/private', { method: 'POST', token: b.token, body: { userId: c.user.id } });
  await api(`/folders/${folderId}/chats`, { method: 'POST', token: a.token, body: { conversationId: convBFromOther.data.conversation.id } });
  const afterIgnored = await api('/folders', { token: a.token });
  assert.equal(afterIgnored.data.folders[0].conversationIds.length, 2);

  const replaced = await api(`/folders/${folderId}/chats`, { method: 'PUT', token: a.token, body: { conversationIds: [convB] } });
  assert.deepEqual(replaced.data.folder.conversationIds, [convB]);

  const removed = await api(`/folders/${folderId}/chats/${convB}`, { method: 'DELETE', token: a.token });
  assert.deepEqual(removed.data.folder.conversationIds, []);

  const renamed = await api(`/folders/${folderId}`, { method: 'PATCH', token: a.token, body: { name: 'Friends' } });
  assert.equal(renamed.data.folder.name, 'Friends');

  const otherUser = await api(`/folders/${folderId}`, { method: 'DELETE', token: b.token });
  assert.equal(otherUser.status, 404);
  const deleted = await api(`/folders/${folderId}`, { method: 'DELETE', token: a.token });
  assert.equal(deleted.status, 200);
  const finalList = await api('/folders', { token: a.token });
  assert.equal(finalList.data.folders.length, 0);
});

test('stories: post, visibility, view, delete', async () => {
  const a = await createAccount('storyaf');
  const b = await createAccount('storybf');
  const c = await createAccount('storycf');
  // b and a share a conversation; c does not know a.
  await api('/conversations/private', { method: 'POST', token: a.token, body: { userId: b.user.id } });

  const posted = await api('/stories', {
    method: 'POST',
    token: a.token,
    body: { type: 'text', content: 'Hello stories', background: 'sunset' },
  });
  assert.equal(posted.status, 201, JSON.stringify(posted.data));
  assert.equal(posted.data.story.content, 'Hello stories');
  assert.equal(posted.data.story.background, 'sunset');
  assert.ok(posted.data.story.expiresAt > Date.now() + 23 * 3600 * 1000);

  const badBg = await api('/stories', { method: 'POST', token: a.token, body: { type: 'text', content: 'x', background: 'evil' } });
  assert.equal(badBg.status, 400);

  const feedB = await api('/stories', { token: b.token });
  assert.equal(feedB.status, 200);
  const groupA = feedB.data.groups.find((g) => g.user.id === a.user.id);
  assert.ok(groupA, 'b sees a story group');
  assert.equal(groupA.hasUnviewed, true);
  assert.equal(groupA.stories[0].viewed, false);

  const viewB = await api(`/stories/${posted.data.story.id}/view`, { method: 'POST', token: b.token });
  assert.equal(viewB.status, 200);
  const feedB2 = await api('/stories', { token: b.token });
  const groupA2 = feedB2.data.groups.find((g) => g.user.id === a.user.id);
  assert.equal(groupA2.hasUnviewed, false);
  assert.equal(groupA2.stories[0].viewCount, 1);

  const feedC = await api('/stories', { token: c.token });
  assert.equal(feedC.data.groups.some((g) => g.user.id === a.user.id), false);

  // Image story with an uploaded GIF-like image attachment owned by the user.
  const convB = (await api('/conversations/private', { method: 'POST', token: b.token, body: { userId: a.user.id } })).data.conversation.id;
  const bytes = Buffer.from([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0, 0, 0xff, 0xff, 0xff, 0x00, 0x3b]);
  const up = await api(`/files/upload?conversationId=${convB}`, {
    method: 'POST',
    token: a.token,
    raw: bytes,
    headers: { 'x-file-name': 'pic.gif', 'x-file-mime': 'image/gif', 'x-encrypted': '0' },
  });
  assert.equal(up.status, 201, JSON.stringify(up.data));
  const imageStory = await api('/stories', {
    method: 'POST',
    token: a.token,
    body: { type: 'image', attachmentId: up.data.attachment.id },
  });
  assert.equal(imageStory.status, 201, JSON.stringify(imageStory.data));
  assert.equal(imageStory.data.story.type, 'image');

  const forbiddenDelete = await api(`/stories/${imageStory.data.story.id}`, { method: 'DELETE', token: b.token });
  assert.equal(forbiddenDelete.status, 403);
  const del = await api(`/stories/${imageStory.data.story.id}`, { method: 'DELETE', token: a.token });
  assert.equal(del.status, 200);
});

test('stickers and My GIFs: library, sending, recipient access', async () => {
  const a = await createAccount('stickeraf');
  const b = await createAccount('stickerbf');
  const conv = await api('/conversations/private', { method: 'POST', token: a.token, body: { userId: b.user.id } });
  const convId = conv.data.conversation.id;

  const packs = await api('/sticker-packs', { token: a.token });
  assert.equal(packs.status, 200);
  assert.equal(packs.data.packs.length, 1, 'default sticker pack is created');
  const packId = packs.data.packs[0].id;

  const sticker = await api(`/sticker-packs/${packId}/stickers`, {
    method: 'POST',
    token: a.token,
    body: { emoji: '😀' },
  });
  assert.equal(sticker.status, 201, JSON.stringify(sticker.data));
  assert.equal(sticker.data.sticker.emoji, '😀');

  const sent = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: a.token,
    body: { type: 'sticker', body: '😀' },
  });
  assert.equal(sent.status, 201);
  assert.equal(sent.data.message.type, 'sticker');

  // Upload a GIF for the library and add it to My GIFs.
  const gifBytes = Buffer.from([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0, 1, 0, 0, 0xff, 0xff, 0xff, 0x00, 0x3b]);
  const up = await api(`/files/upload?conversationId=${convId}`, {
    method: 'POST',
    token: a.token,
    raw: gifBytes,
    headers: { 'x-file-name': 'party.gif', 'x-file-mime': 'image/gif', 'x-encrypted': '0' },
  });
  assert.equal(up.status, 201, JSON.stringify(up.data));
  const gifId = up.data.attachment.id;
  const added = await api('/me/gifs', { method: 'POST', token: a.token, body: { attachmentId: gifId, title: 'Party' } });
  assert.equal(added.status, 201, JSON.stringify(added.data));
  const gifList = await api('/me/gifs', { token: a.token });
  assert.equal(gifList.data.gifs.length, 1);
  assert.equal(gifList.data.gifs[0].title, 'Party');

  const notGif = await api('/me/gifs', { method: 'POST', token: a.token, body: { attachmentId: 'missing' } });
  assert.equal(notGif.status, 404);

  const sentGif = await api(`/conversations/${convId}/messages`, {
    method: 'POST',
    token: a.token,
    body: { type: 'gif', body: '', attachmentId: gifId },
  });
  assert.equal(sentGif.status, 201, JSON.stringify(sentGif.data));
  assert.equal(sentGif.data.message.type, 'gif');

  // The recipient can download the GIF that was sent.
  const download = await api(`/files/${gifId}`, { token: b.token });
  assert.equal(download.status, 200);

  const delSticker = await api(`/stickers/${sticker.data.sticker.id}`, { method: 'DELETE', token: a.token });
  assert.equal(delSticker.status, 200);
  const delGif = await api(`/me/gifs/${added.data.gif.id}`, { method: 'DELETE', token: a.token });
  assert.equal(delGif.status, 200);
});
