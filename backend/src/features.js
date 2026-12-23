import { HttpError, now, newId, requireString, hashPassword } from './util.js';
import { publicUser, formatMessage, getMembership, requireMembership, formatPoll } from './shared.js';

export const BOT_USER_ID = 'usr_novabot0001';
const STORY_TTL_MS = 24 * 3600 * 1000;
const STORY_BACKGROUNDS = ['violet', 'electric', 'cyan', 'sunset', 'forest', 'midnight'];

function isValidAttachmentFor(db, attachmentId, userId) {
  const row = db.prepare('SELECT * FROM attachments WHERE id = ?').get(attachmentId);
  if (!row) throw new HttpError(404, 'ATTACHMENT_NOT_FOUND', 'Attachment not found');
  if (row.owner_id !== userId) throw new HttpError(403, 'FORBIDDEN', 'You can only use your own uploads');
  return row;
}

export function newNovaId(db) {
  for (;;) {
    const code = String(Math.floor(100000000 + Math.random() * 900000000));
    const taken = db.prepare('SELECT 1 AS x FROM users WHERE nova_id = ?').get(code);
    if (!taken) return code;
  }
}

/// Creates the official NOVA bot account, assigns NOVA IDs to users that lack one and
/// makes sure the bot carries the verified badge. Safe to call on every startup.
export function ensureFeatures(db) {
  const missing = db.prepare("SELECT id FROM users WHERE nova_id IS NULL OR nova_id = ''").all();
  for (const row of missing) {
    let code;
    for (;;) {
      code = String(Math.floor(100000000 + Math.random() * 900000000));
      const taken = db.prepare('SELECT 1 AS x FROM users WHERE nova_id = ?').get(code);
      if (!taken) break;
    }
    db.prepare('UPDATE users SET nova_id = ? WHERE id = ?').run(code, row.id);
  }
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS idx_users_nova_id ON users(nova_id)');

  let bot = db.prepare('SELECT * FROM users WHERE id = ?').get(BOT_USER_ID);
  if (!bot) {
    const taken = db.prepare('SELECT id FROM users WHERE username = ? COLLATE NOCASE').get('nova');
    if (!taken) {
      const { hash, salt } = hashPassword(newId('botpass_'));
      db.prepare(
        `INSERT INTO users (id, email, username, password_hash, password_salt, display_name, bio, email_verified, created_at,
                            custom_status, custom_status_emoji, is_verified, nova_id)
         VALUES (?, 'bot@nova.local', 'nova', ?, ?, 'NOVA Bot', 'Official NOVA assistant. Type /help', 1, ?, '', '✅', 1, '100000001')`,
      ).run(BOT_USER_ID, hash, salt, now());
      bot = db.prepare('SELECT * FROM users WHERE id = ?').get(BOT_USER_ID);
    }
  }
  if (bot) {
    db.prepare('UPDATE users SET is_verified = 1 WHERE id = ?').run(BOT_USER_ID);
  }
  return bot;
}

export function getBotRow(db) {
  const row = db.prepare("SELECT * FROM users WHERE id = ? AND deleted_at IS NULL").get(BOT_USER_ID);
  return row || null;
}

/// Handles an incoming message sent to the bot and replies with the matching command answer.
export function handleBotMessage(services, conversationId, userId, incomingRow) {
  const { db, hub } = services;
  const bot = getBotRow(db);
  if (!bot) return;
  const userRow = db.prepare('SELECT * FROM users WHERE id = ?').get(userId);
  if (!userRow) return;
  const raw = String(incomingRow?.body || '').trim();
  const lower = raw.toLowerCase();
  let reply;
  if (lower.startsWith('/id')) {
    reply = `Your NOVA ID: ${userRow.nova_id || '-'}\nآیدی نوا شما: ${userRow.nova_id || '-'}\nShare it so others can find you.`;
  } else if (lower.startsWith('/status')) {
    reply = 'NOVA is online ✅\nنوا آنلاین است.\nServer: NOVA Messenger backend';
  } else {
    reply = botWelcomeText(userRow);
  }
  const botRow = insertBotMessageRow(services, conversationId, bot, reply, incomingRow.created_at);
  if (botRow) {
    hub.broadcastToConversation(conversationId, {
      type: 'message.new',
      conversationId,
      message: formatMessage(db, botRow, null),
    });
  }
}

function insertBotMessageRow(services, conversationId, bot, text, parentCreatedAt) {
  const { db } = services;
  const id = newId('msg_');
  const createdAt = Math.max(now(), (parentCreatedAt || 0) + 1);
  db.prepare(
    `INSERT INTO messages (id, conversation_id, sender_id, type, body, encrypted, created_at)
     VALUES (?, ?, ?, 'text', ?, 0, ?)`,
  ).run(id, conversationId, bot.id, text, createdAt);
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id = ?').all(conversationId);
  for (const m of members) {
    if (m.user_id === bot.id) continue;
    db.prepare('INSERT OR IGNORE INTO delivery_queue (id, message_id, recipient_id, created_at) VALUES (?, ?, ?, ?)').run(
      newId('dlv_'),
      id,
      m.user_id,
      createdAt,
    );
  }
  return db.prepare('SELECT * FROM messages WHERE id = ?').get(id);
}

function visibleStoryUserIds(db, viewerId) {
  const rows = db
    .prepare(
      `SELECT DISTINCT uid FROM (
         SELECT ? AS uid
         UNION SELECT cm2.user_id AS uid FROM conversation_members cm1
           JOIN conversation_members cm2 ON cm2.conversation_id = cm1.conversation_id WHERE cm1.user_id = ?
         UNION SELECT contact_id AS uid FROM contacts WHERE user_id = ?
         UNION SELECT user_id AS uid FROM contacts WHERE contact_id = ?
       )`,
    )
    .all(viewerId, viewerId, viewerId, viewerId);
  return rows.map((r) => r.uid);
}

function formatStory(db, row, viewerId) {
  const viewed = db
    .prepare('SELECT 1 AS x FROM story_views WHERE story_id = ? AND user_id = ?')
    .get(row.id, viewerId);
  const views = db.prepare('SELECT COUNT(*) AS c FROM story_views WHERE story_id = ? AND user_id != ?').get(row.id, row.user_id);
  return {
    id: row.id,
    userId: row.user_id,
    type: row.type,
    content: row.content,
    background: row.background,
    attachmentId: row.attachment_id,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    viewed: !!viewed,
    viewCount: views?.c ?? 0,
  };
}

function formatFolder(db, row) {
  const items = db
    .prepare('SELECT conversation_id FROM chat_folder_items WHERE folder_id = ? ORDER BY added_at ASC')
    .all(row.id)
    .map((r) => r.conversation_id);
  return { id: row.id, name: row.name, position: row.position, createdAt: row.created_at, conversationIds: items };
}

function formatSticker(row) {
  return { id: row.id, emoji: row.emoji || '', attachmentId: row.attachment_id || null, createdAt: row.created_at };
}

export function registerFeatureRoutes(router, services) {
  const { db, hub } = services;

  // ---- Official bot ----
  router.get('/bot', async () => {
    const bot = getBotRow(db);
    if (!bot) throw new HttpError(404, 'BOT_NOT_FOUND', 'The official bot is not available on this server');
    return { user: { ...publicUser(bot), online: true, customStatus: bot.custom_status, customStatusEmoji: bot.custom_status_emoji } };
  });

  // ---- NOVA ID ----
  router.get('/me/nova-id', async ({ auth }) => {
    const row = db.prepare('SELECT nova_id FROM users WHERE id = ?').get(auth.userId);
    if (!row) throw new HttpError(404, 'USER_NOT_FOUND', 'User not found');
    return { novaId: row.nova_id, qr: `nova://u/${row.nova_id}` };
  });

  router.get('/nova-id/:novaId', async ({ auth, params }) => {
    const raw = requireString(params.novaId, 'novaId', { min: 3, max: 24 }).replace(/[^0-9a-zA-Z]/g, '');
    const row = db.prepare('SELECT * FROM users WHERE nova_id = ? AND deleted_at IS NULL').get(raw);
    if (!row) throw new HttpError(404, 'USER_NOT_FOUND', 'No account has this NOVA ID');
    const presence = { online: hub ? hub.isOnline(row.id) : false };
    return {
      user: {
        ...publicUser(row),
        online: presence.online,
        customStatus: row.custom_status || '',
        customStatusEmoji: row.custom_status_emoji || '',
        isVerified: !!row.is_verified,
      },
    };
  });

  // ---- Custom status ----
  router.patch('/me/status', async ({ auth, body }) => {
    const status = requireString(body.customStatus ?? '', 'customStatus', { min: 0, max: 80, trim: true });
    const emoji = requireString(body.customStatusEmoji ?? '', 'customStatusEmoji', { min: 0, max: 16, trim: true });
    db.prepare('UPDATE users SET custom_status = ?, custom_status_emoji = ? WHERE id = ?').run(status, emoji, auth.userId);
    const row = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    return { user: { ...publicUser(row), email: row.email, emailVerified: !!row.email_verified, novaId: row.nova_id } };
  });

  // ---- Stories ----
  router.post('/stories', async ({ auth, body }) => {
    const type = body.type === undefined ? 'text' : String(body.type);
    if (type !== 'text' && type !== 'image') throw new HttpError(400, 'VALIDATION_ERROR', 'type must be text or image');
    let content = '';
    let attachmentId = null;
    let background = 'violet';
    if (type === 'text') {
      content = requireString(body.content ?? '', 'content', { min: 1, max: 500 });
      const bg = body.background === undefined ? 'violet' : String(body.background);
      if (!STORY_BACKGROUNDS.includes(bg)) throw new HttpError(400, 'VALIDATION_ERROR', 'Unknown story background');
      background = bg;
    } else {
      attachmentId = requireString(body.attachmentId ?? '', 'attachmentId', { min: 1, max: 64 });
      const att = isValidAttachmentFor(db, attachmentId, auth.userId);
      if (!/^image\//i.test(att.mime) && !att.encrypted) {
        throw new HttpError(400, 'VALIDATION_ERROR', 'Stories only accept images');
      }
      content = body.content === undefined ? '' : requireString(String(body.content ?? ''), 'content', { min: 0, max: 300 });
    }
    const id = newId('sto_');
    const t = now();
    const expiresAt = t + STORY_TTL_MS;
    db.prepare(
      `INSERT INTO stories (id, user_id, type, content, background, attachment_id, created_at, expires_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(id, auth.userId, type, content, background, attachmentId, t, expiresAt);
    db.prepare('INSERT OR IGNORE INTO story_views (story_id, user_id, viewed_at) VALUES (?, ?, ?)').run(id, auth.userId, t);
    const row = db.prepare('SELECT * FROM stories WHERE id = ?').get(id);
    for (const peerId of visibleStoryUserIds(db, auth.userId)) {
      if (peerId !== auth.userId) hub.sendToUser(peerId, { type: 'stories.updated' });
    }
    return { status: 201, body: { story: formatStory(db, row, auth.userId) } };
  });

  router.get('/stories', async ({ auth }) => {
    const t = now();
    const ids = visibleStoryUserIds(db, auth.userId);
    const placeholders = ids.map(() => '?').join(',');
    const rows = ids.length
      ? db
          .prepare(`SELECT * FROM stories WHERE user_id IN (${placeholders}) AND expires_at > ? ORDER BY created_at ASC`)
          .all(...ids, t)
      : [];
    const grouped = new Map();
    for (const row of rows) {
      if (!grouped.has(row.user_id)) grouped.set(row.user_id, []);
      grouped.get(row.user_id).push(formatStory(db, row, auth.userId));
    }
    const groups = [];
    for (const [userId, stories] of grouped) {
      const userRow = db.prepare('SELECT * FROM users WHERE id = ?').get(userId);
      if (!userRow) continue;
      groups.push({
        user: {
          ...publicUser(userRow),
          online: hub ? hub.isOnline(userId) : false,
          customStatus: userRow.custom_status || '',
          customStatusEmoji: userRow.custom_status_emoji || '',
          isVerified: !!userRow.is_verified,
        },
        mine: userId === auth.userId,
        hasUnviewed: stories.some((s) => !s.viewed),
        stories,
      });
    }
    groups.sort((a, b) => {
      if (a.mine !== b.mine) return a.mine ? -1 : 1;
      const ta = a.stories[a.stories.length - 1]?.createdAt ?? 0;
      const tb = b.stories[b.stories.length - 1]?.createdAt ?? 0;
      return tb - ta;
    });
    return { groups };
  });

  router.post('/stories/:id/view', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM stories WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'STORY_NOT_FOUND', 'Story not found');
    if (row.expires_at <= now()) throw new HttpError(410, 'STORY_EXPIRED', 'This story has expired');
    db.prepare('INSERT OR IGNORE INTO story_views (story_id, user_id, viewed_at) VALUES (?, ?, ?)').run(row.id, auth.userId, now());
    return { ok: true };
  });

  router.delete('/stories/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM stories WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'STORY_NOT_FOUND', 'Story not found');
    if (row.user_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'You can only delete your own stories');
    db.prepare('DELETE FROM stories WHERE id = ?').run(row.id);
    return { ok: true };
  });

  // ---- Chat folders ----
  router.get('/folders', async ({ auth }) => {
    const rows = db.prepare('SELECT * FROM chat_folders WHERE user_id = ? ORDER BY position ASC, created_at ASC').all(auth.userId);
    return { folders: rows.map((r) => formatFolder(db, r)) };
  });

  router.post('/folders', async ({ auth, body }) => {
    const name = requireString(body.name ?? '', 'name', { min: 1, max: 40 });
    const count = db.prepare('SELECT COUNT(*) AS c FROM chat_folders WHERE user_id = ?').get(auth.userId);
    if ((count?.c ?? 0) >= 20) throw new HttpError(400, 'TOO_MANY_FOLDERS', 'You can have at most 20 folders');
    const id = newId('fld_');
    const position = (count?.c ?? 0) + 1;
    db.prepare('INSERT INTO chat_folders (id, user_id, name, position, created_at) VALUES (?, ?, ?, ?, ?)').run(
      id,
      auth.userId,
      name,
      position,
      now(),
    );
    if (Array.isArray(body.conversationIds)) {
      for (const cid of body.conversationIds) {
        if (typeof cid !== 'string') continue;
        if (!getMembership(db, cid, auth.userId)) continue;
        db.prepare('INSERT OR IGNORE INTO chat_folder_items (folder_id, conversation_id, added_at) VALUES (?, ?, ?)').run(id, cid, now());
      }
    }
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ?').get(id);
    return { status: 201, body: { folder: formatFolder(db, row) } };
  });

  router.patch('/folders/:id', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'FOLDER_NOT_FOUND', 'Folder not found');
    if (body.name !== undefined) {
      const name = requireString(body.name, 'name', { min: 1, max: 40 });
      db.prepare('UPDATE chat_folders SET name = ? WHERE id = ?').run(name, row.id);
    }
    if (body.position !== undefined && Number.isFinite(Number(body.position))) {
      db.prepare('UPDATE chat_folders SET position = ? WHERE id = ?').run(Math.floor(Number(body.position)), row.id);
    }
    return { folder: formatFolder(db, db.prepare('SELECT * FROM chat_folders WHERE id = ?').get(row.id)) };
  });

  router.delete('/folders/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'FOLDER_NOT_FOUND', 'Folder not found');
    db.prepare('DELETE FROM chat_folders WHERE id = ?').run(row.id);
    return { ok: true };
  });

  router.put('/folders/:id/chats', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'FOLDER_NOT_FOUND', 'Folder not found');
    if (!Array.isArray(body.conversationIds)) throw new HttpError(400, 'VALIDATION_ERROR', 'conversationIds must be an array');
    db.prepare('DELETE FROM chat_folder_items WHERE folder_id = ?').run(row.id);
    for (const cid of body.conversationIds) {
      if (typeof cid !== 'string') continue;
      if (!getMembership(db, cid, auth.userId)) continue;
      db.prepare('INSERT OR IGNORE INTO chat_folder_items (folder_id, conversation_id, added_at) VALUES (?, ?, ?)').run(row.id, cid, now());
    }
    return { folder: formatFolder(db, row) };
  });

  router.post('/folders/:id/chats', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'FOLDER_NOT_FOUND', 'Folder not found');
    const cid = requireString(body.conversationId ?? '', 'conversationId', { min: 1, max: 64 });
    if (!getMembership(db, cid, auth.userId)) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
    db.prepare('INSERT OR IGNORE INTO chat_folder_items (folder_id, conversation_id, added_at) VALUES (?, ?, ?)').run(row.id, cid, now());
    return { folder: formatFolder(db, row) };
  });

  router.delete('/folders/:id/chats/:conversationId', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM chat_folders WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'FOLDER_NOT_FOUND', 'Folder not found');
    db.prepare('DELETE FROM chat_folder_items WHERE folder_id = ? AND conversation_id = ?').run(row.id, params.conversationId);
    return { folder: formatFolder(db, row) };
  });

  // ---- Stickers ----
  router.get('/sticker-packs', async ({ auth }) => {
    let rows = db.prepare('SELECT * FROM sticker_packs WHERE user_id = ? ORDER BY created_at ASC').all(auth.userId);
    if (rows.length === 0) {
      const id = newId('spk_');
      db.prepare('INSERT INTO sticker_packs (id, user_id, name, created_at) VALUES (?, ?, ?, ?)').run(id, auth.userId, 'My Stickers', now());
      rows = db.prepare('SELECT * FROM sticker_packs WHERE user_id = ?').all(auth.userId);
    }
    const packs = rows.map((p) => ({
      id: p.id,
      name: p.name,
      createdAt: p.created_at,
      stickers: db.prepare('SELECT * FROM stickers WHERE pack_id = ? ORDER BY created_at ASC').all(p.id).map(formatSticker),
    }));
    return { packs };
  });

  router.post('/sticker-packs', async ({ auth, body }) => {
    const name = requireString(body.name ?? '', 'name', { min: 1, max: 40 });
    const id = newId('spk_');
    db.prepare('INSERT INTO sticker_packs (id, user_id, name, created_at) VALUES (?, ?, ?, ?)').run(id, auth.userId, name, now());
    return { status: 201, body: { pack: { id, name, createdAt: now(), stickers: [] } } };
  });

  router.delete('/sticker-packs/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM sticker_packs WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'PACK_NOT_FOUND', 'Sticker pack not found');
    db.prepare('DELETE FROM sticker_packs WHERE id = ?').run(row.id);
    return { ok: true };
  });

  router.post('/sticker-packs/:id/stickers', async ({ auth, params, body }) => {
    const pack = db.prepare('SELECT * FROM sticker_packs WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!pack) throw new HttpError(404, 'PACK_NOT_FOUND', 'Sticker pack not found');
    let emoji = '';
    let attachmentId = null;
    if (body.attachmentId) {
      attachmentId = requireString(body.attachmentId, 'attachmentId', { min: 1, max: 64 });
      isValidAttachmentFor(db, attachmentId, auth.userId);
    } else {
      emoji = requireString(body.emoji ?? '', 'emoji', { min: 1, max: 16 });
    }
    const id = newId('stk_');
    db.prepare('INSERT INTO stickers (id, pack_id, emoji, attachment_id, created_at) VALUES (?, ?, ?, ?, ?)').run(
      id,
      pack.id,
      emoji,
      attachmentId,
      now(),
    );
    return { status: 201, body: { sticker: formatSticker(db.prepare('SELECT * FROM stickers WHERE id = ?').get(id)) } };
  });

  router.delete('/stickers/:id', async ({ auth, params }) => {
    const row = db
      .prepare('SELECT s.*, p.user_id AS owner_id FROM stickers s JOIN sticker_packs p ON p.id = s.pack_id WHERE s.id = ?')
      .get(params.id);
    if (!row) throw new HttpError(404, 'STICKER_NOT_FOUND', 'Sticker not found');
    if (row.owner_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'This sticker is not yours');
    db.prepare('DELETE FROM stickers WHERE id = ?').run(row.id);
    return { ok: true };
  });

  // ---- GIF library (My GIFs) ----
  router.get('/me/gifs', async ({ auth }) => {
    const rows = db.prepare('SELECT * FROM user_gifs WHERE user_id = ? ORDER BY created_at DESC LIMIT 200').all(auth.userId);
    return {
      gifs: rows.map((r) => ({ id: r.id, title: r.title, attachmentId: r.attachment_id, createdAt: r.created_at })),
    };
  });

  router.post('/me/gifs', async ({ auth, body }) => {
    const attachmentId = requireString(body.attachmentId ?? '', 'attachmentId', { min: 1, max: 64 });
    const att = isValidAttachmentFor(db, attachmentId, auth.userId);
    if (!/gif/i.test(att.mime) && !att.encrypted) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'Only GIF files can be added to My GIFs');
    }
    const title = body.title === undefined ? '' : requireString(String(body.title ?? ''), 'title', { min: 0, max: 80 });
    const id = newId('gif_');
    db.prepare('INSERT INTO user_gifs (id, user_id, title, attachment_id, created_at) VALUES (?, ?, ?, ?, ?)').run(
      id,
      auth.userId,
      title,
      attachmentId,
      now(),
    );
    return { status: 201, body: { gif: { id, title, attachmentId, createdAt: now() } } };
  });

  router.delete('/me/gifs/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM user_gifs WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'GIF_NOT_FOUND', 'GIF not found');
    db.prepare('DELETE FROM user_gifs WHERE id = ?').run(row.id);
    return { ok: true };
  });

  // ---- Polls ----
  router.get('/messages/:id/poll', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    requireMembership(db, row.conversation_id, auth.userId);
    const poll = formatPoll(db, row.id, auth.userId);
    if (!poll) throw new HttpError(404, 'POLL_NOT_FOUND', 'This message is not a poll');
    return { poll };
  });

  router.post('/messages/:id/poll/votes', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    if (row.deleted_at) throw new HttpError(400, 'MESSAGE_DELETED', 'This poll was deleted');
    requireMembership(db, row.conversation_id, auth.userId);
    const pollRow = db.prepare('SELECT * FROM polls WHERE message_id = ?').get(row.id);
    if (!pollRow) throw new HttpError(404, 'POLL_NOT_FOUND', 'This message is not a poll');
    let options;
    try {
      options = JSON.parse(pollRow.options);
    } catch {
      options = [];
    }
    const rawIndex = body.optionIndex !== undefined ? Number(body.optionIndex) : NaN;
    if (!Number.isInteger(rawIndex) || rawIndex < 0 || rawIndex >= options.length) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'optionIndex is out of range');
    }
    const existing = db
      .prepare('SELECT 1 AS x FROM poll_votes WHERE message_id = ? AND user_id = ? AND option_index = ?')
      .get(row.id, auth.userId, rawIndex);
    if (pollRow.multiple) {
      if (existing) {
        db.prepare('DELETE FROM poll_votes WHERE message_id = ? AND user_id = ? AND option_index = ?').run(
          row.id,
          auth.userId,
          rawIndex,
        );
      } else {
        db.prepare('INSERT INTO poll_votes (message_id, user_id, option_index, created_at) VALUES (?, ?, ?, ?)').run(
          row.id,
          auth.userId,
          rawIndex,
          now(),
        );
      }
    } else {
      db.prepare('DELETE FROM poll_votes WHERE message_id = ? AND user_id = ?').run(row.id, auth.userId);
      if (!existing) {
        db.prepare('INSERT INTO poll_votes (message_id, user_id, option_index, created_at) VALUES (?, ?, ?, ?)').run(
          row.id,
          auth.userId,
          rawIndex,
          now(),
        );
      }
    }
    const poll = formatPoll(db, row.id, auth.userId);
    const broadcastPoll = { ...poll, myVotes: [] };
    hub.broadcastToConversation(row.conversation_id, {
      type: 'poll.updated',
      conversationId: row.conversation_id,
      messageId: row.id,
      poll: broadcastPoll,
    });
    return { poll };
  });
}

export { STORY_TTL_MS, visibleStoryUserIds };
