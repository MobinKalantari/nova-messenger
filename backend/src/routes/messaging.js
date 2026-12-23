import { HttpError, now, newId, requireString, clampInt } from '../util.js';
import { sendWebhook } from '../webhooks.js';
import { BOT_USER_ID, handleBotMessage } from '../features.js';
import {
  requireConversation,
  requireMembership,
  requireUserRow,
  isAdmin,
  isBlockedEither,
  formatMessage,
  formatConversation,
  getMembership,
  conversationMemberIds,
  dmKeyFor,
} from '../shared.js';

const MESSAGE_TYPES = ['text', 'image', 'video', 'audio', 'file', 'location', 'contact', 'poll', 'sticker', 'gif'];
const MAX_BODY_CHARS = 256 * 1024;

function likePattern(q) {
  return `%${q.replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
}

function canReadConversation(db, conv, userId) {
  const member = getMembership(db, conv.id, userId);
  if (member) return { allowed: true, member };
  if (conv.type === 'channel' && conv.is_public) return { allowed: true, member: null };
  return { allowed: false, member: null };
}

export function upsertReceipt(db, messageId, userId, status) {
  const existing = db
    .prepare('SELECT status FROM message_receipts WHERE message_id = ? AND user_id = ?')
    .get(messageId, userId);
  if (!existing) {
    db.prepare('INSERT INTO message_receipts (message_id, user_id, status, updated_at) VALUES (?, ?, ?, ?)').run(
      messageId,
      userId,
      status,
      now(),
    );
    return true;
  }
  if (existing.status === 'delivered' && status === 'read') {
    db.prepare('UPDATE message_receipts SET status = ?, updated_at = ? WHERE message_id = ? AND user_id = ?').run(
      status,
      now(),
      messageId,
      userId,
    );
    return true;
  }
  return false;
}

export function markDelivered(services, userId, messageIds) {
  const { db, hub } = services;
  if (!Array.isArray(messageIds)) return { updated: 0 };
  const membershipCache = new Map();
  let updated = 0;
  for (const messageId of messageIds.slice(0, 500)) {
    if (typeof messageId !== 'string') continue;
    const msg = db.prepare('SELECT * FROM messages WHERE id = ?').get(messageId);
    if (!msg || msg.sender_id === userId) continue;
    if (!membershipCache.has(msg.conversation_id)) {
      membershipCache.set(msg.conversation_id, !!getMembership(db, msg.conversation_id, userId));
    }
    if (!membershipCache.get(msg.conversation_id)) continue;
    const changed = upsertReceipt(db, msg.id, userId, 'delivered');
    const queueResult = db
      .prepare(
        `UPDATE delivery_queue SET status = 'delivered', delivered_at = COALESCE(delivered_at, ?)
         WHERE message_id = ? AND recipient_id = ? AND status = 'pending'`,
      )
      .run(now(), msg.id, userId);
    if (changed || Number(queueResult.changes) > 0) {
      updated += 1;
      hub.sendToUser(msg.sender_id, {
        type: 'receipt.updated',
        conversationId: msg.conversation_id,
        messageId: msg.id,
        userId,
        status: 'delivered',
      });
    }
  }
  return { updated };
}

export function markRead(services, userId, conversationId, messageId) {
  const { db, hub } = services;
  const { member } = requireMembership(db, conversationId, userId);
  let target = null;
  if (messageId) {
    target = db.prepare('SELECT * FROM messages WHERE id = ? AND conversation_id = ?').get(messageId, conversationId);
    if (!target) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
  } else {
    target = db
      .prepare('SELECT * FROM messages WHERE conversation_id = ? ORDER BY created_at DESC LIMIT 1')
      .get(conversationId);
  }
  const readAt = Math.max(now(), target?.created_at ?? 0);
  db.prepare(
    `UPDATE conversation_members SET last_read_at = ?, last_read_message_id = ?
     WHERE conversation_id = ? AND user_id = ?`,
  ).run(readAt, target?.id ?? null, conversationId, userId);

  if (target) {
    const others = db
      .prepare(
        `SELECT id, sender_id FROM messages
         WHERE conversation_id = ? AND sender_id != ? AND created_at <= ? AND deleted_at IS NULL`,
      )
      .all(conversationId, userId, target.created_at);
    for (const m of others.slice(-200)) {
      upsertReceipt(db, m.id, userId, 'read');
      db.prepare(
        `UPDATE delivery_queue SET status = 'delivered', delivered_at = COALESCE(delivered_at, ?)
         WHERE message_id = ? AND recipient_id = ?`,
      ).run(now(), m.id, userId);
      hub.sendToUser(m.sender_id, {
        type: 'receipt.updated',
        conversationId,
        messageId: m.id,
        userId,
        status: 'read',
      });
    }
  }
  return { ok: true, lastReadAt: readAt, lastReadMessageId: target?.id ?? null, member };
}

export function createMessage(services, userId, conversationId, input) {
  const { db, hub } = services;
  const { conv, member } = requireMembership(db, conversationId, userId);

  // Server-side permission checks.
  if (conv.type === 'channel') {
    if (!isAdmin(member) && !member.can_post) {
      throw new HttpError(403, 'FORBIDDEN', 'You do not have permission to post in this channel');
    }
    const limited = services.channelPostLimiter.consume(`cpost:${userId}`, services.config.rateChannelPostMax);
    if (!limited.allowed) throw new HttpError(429, 'RATE_LIMITED', 'Too many channel posts. Slow down.');
  } else if (conv.type === 'group') {
    if (!isAdmin(member) && !member.can_post) {
      throw new HttpError(403, 'FORBIDDEN', 'You do not have permission to send messages in this group');
    }
  } else if (conv.type === 'private') {
    const other = db
      .prepare('SELECT user_id FROM conversation_members WHERE conversation_id = ? AND user_id != ? LIMIT 1')
      .get(conversationId, userId);
    if (other && isBlockedEither(db, userId, other.user_id)) {
      throw new HttpError(403, 'BLOCKED', 'Messaging is not available between these users');
    }
  }

  const clientMsgId =
    input.clientMsgId === undefined || input.clientMsgId === null
      ? null
      : requireString(input.clientMsgId, 'clientMsgId', { min: 1, max: 128 });

  if (clientMsgId) {
    const existing = db
      .prepare('SELECT * FROM messages WHERE conversation_id = ? AND sender_id = ? AND client_msg_id = ?')
      .get(conversationId, userId, clientMsgId);
    if (existing) {
      return { message: formatMessage(db, existing, userId), duplicate: true };
    }
  }

  const type = input.type === undefined ? 'text' : String(input.type);
  if (!MESSAGE_TYPES.includes(type)) {
    throw new HttpError(400, 'VALIDATION_ERROR', 'Unsupported message type');
  }
  const encrypted = input.encrypted ? 1 : 0;
  let body = input.body === undefined || input.body === null ? '' : input.body;
  if (typeof body !== 'string') throw new HttpError(400, 'VALIDATION_ERROR', 'body must be a string');
  if (body.length > MAX_BODY_CHARS) throw new HttpError(400, 'VALIDATION_ERROR', 'Message body is too long');

  let replyToId = null;
  if (input.replyToId !== undefined && input.replyToId !== null && input.replyToId !== '') {
    replyToId = requireString(input.replyToId, 'replyToId', { min: 1, max: 64 });
    const reply = db
      .prepare('SELECT id FROM messages WHERE id = ? AND conversation_id = ? AND deleted_at IS NULL')
      .get(replyToId, conversationId);
    if (!reply) throw new HttpError(400, 'VALIDATION_ERROR', 'replyToId does not point to a message in this conversation');
  }

  let pollInput = null;
  if (type === 'poll') {
    const p = input.poll;
    if (!p || typeof p !== 'object' || Array.isArray(p)) throw new HttpError(400, 'VALIDATION_ERROR', 'poll object is required');
    const question = requireString(p.question ?? body, 'poll.question', { min: 1, max: 200 });
    if (!Array.isArray(p.options)) throw new HttpError(400, 'VALIDATION_ERROR', 'poll.options must be an array');
    const options = p.options.slice(0, 12).map((o, i) => requireString(String(o ?? ''), `poll.options[${i}]`, { min: 1, max: 100 }));
    if (options.length < 2 || options.length > 10) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'A poll needs between 2 and 10 options');
    }
    pollInput = { question, options, multiple: p.multiple ? 1 : 0, anonymous: p.anonymous ? 1 : 0 };
    body = question;
  }

  let attachmentId = null;
  if (input.attachmentId !== undefined && input.attachmentId !== null && input.attachmentId !== '') {
    attachmentId = requireString(input.attachmentId, 'attachmentId', { min: 1, max: 64 });
    const attachment = db.prepare('SELECT * FROM attachments WHERE id = ?').get(attachmentId);
    if (!attachment) throw new HttpError(404, 'ATTACHMENT_NOT_FOUND', 'Attachment not found');
    if (attachment.owner_id !== userId) {
      throw new HttpError(403, 'FORBIDDEN', 'You can only attach your own uploads');
    }
    const isLibraryType = type === 'sticker' || type === 'gif';
    if (attachment.conversation_id && attachment.conversation_id !== conversationId && !isLibraryType) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'Attachment belongs to another conversation');
    }
    if (conv.type !== 'private' && !isAdmin(member) && !member.can_media) {
      throw new HttpError(403, 'FORBIDDEN', 'You do not have permission to send media here');
    }
    if (!isLibraryType) db.prepare('UPDATE attachments SET conversation_id = ? WHERE id = ?').run(conversationId, attachmentId);
  }

  let locationJson = null;
  if (input.location !== undefined && input.location !== null) {
    const lat = Number(input.location.lat);
    const lng = Number(input.location.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'location must contain valid lat and lng');
    }
    locationJson = JSON.stringify({ lat, lng });
  }

  let contactJson = null;
  if (input.contactCard !== undefined && input.contactCard !== null) {
    if (typeof input.contactCard !== 'object') throw new HttpError(400, 'VALIDATION_ERROR', 'contactCard must be an object');
    const name = requireString(input.contactCard.name, 'contactCard.name', { min: 1, max: 100 });
    const card = { name };
    if (input.contactCard.userId) {
      card.userId = requireString(input.contactCard.userId, 'contactCard.userId', { min: 1, max: 64 });
      requireUserRow(db, card.userId);
    }
    if (input.contactCard.phone) card.phone = requireString(input.contactCard.phone, 'contactCard.phone', { min: 1, max: 40 });
    contactJson = JSON.stringify(card);
  }

  let effectiveType = type;
  if (attachmentId && type === 'text') effectiveType = 'file';
  const hasContent =
    body.trim().length > 0 || !!attachmentId || !!locationJson || !!contactJson || encrypted === 1 || !!pollInput;
  if (!hasContent) throw new HttpError(400, 'VALIDATION_ERROR', 'Message is empty');

  const lastRow = db.prepare('SELECT MAX(created_at) AS m FROM messages WHERE conversation_id = ?').get(conversationId);
  const createdAt = Math.max(now(), (lastRow?.m ?? 0) + 1);
  const id = newId('msg_');

  try {
    db.prepare(
      `INSERT INTO messages (id, conversation_id, sender_id, client_msg_id, type, body, encrypted, reply_to_id,
                             attachment_id, location, contact_card, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    ).run(id, conversationId, userId, clientMsgId, effectiveType, body, encrypted, replyToId, attachmentId, locationJson, contactJson, createdAt);
  } catch (error) {
    if (String(error.message).includes('UNIQUE') && clientMsgId) {
      const existing = db
        .prepare('SELECT * FROM messages WHERE conversation_id = ? AND sender_id = ? AND client_msg_id = ?')
        .get(conversationId, userId, clientMsgId);
      if (existing) return { message: formatMessage(db, existing, userId), duplicate: true };
    }
    throw error;
  }

  if (pollInput) {
    db.prepare('INSERT INTO polls (message_id, question, options, multiple, anonymous, created_at) VALUES (?, ?, ?, ?, ?, ?)').run(
      id,
      pollInput.question,
      JSON.stringify(pollInput.options),
      pollInput.multiple,
      pollInput.anonymous,
      createdAt,
    );
  }

  const recipients = conversationMemberIds(db, conversationId).filter((uid) => uid !== userId);
  for (const recipientId of recipients) {
    db.prepare(
      `INSERT OR IGNORE INTO delivery_queue (id, message_id, recipient_id, created_at) VALUES (?, ?, ?, ?)`,
    ).run(newId('dlv_'), id, recipientId, createdAt);
  }

  const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(id);
  const broadcastMessage = formatMessage(db, row, null);
  hub.broadcastToConversation(conversationId, { type: 'message.new', conversationId, message: broadcastMessage }, userId);

  if (conv.type === 'private' && userId !== BOT_USER_ID) {
    const other = db
      .prepare('SELECT user_id FROM conversation_members WHERE conversation_id = ? AND user_id != ? LIMIT 1')
      .get(conversationId, userId);
    if (other && other.user_id === BOT_USER_ID) {
      try {
        handleBotMessage(services, conversationId, userId, row);
      } catch (error) {
        console.error('[bot]', error.message);
      }
    }
  }

  const formatted = formatMessage(db, row, userId);
  void sendWebhook(services, {
    eventType: 'message.created',
    eventId: id,
    payload: {
      message: formatted,
      conversationId,
      conversationType: conv.type,
      senderId: userId,
    },
    channels: [`conversation_${conversationId}`],
  });

  return { message: formatted, duplicate: false, recipients };
}

export function registerMessagingRoutes(router, services) {
  const { db, hub } = services;

  router.post('/conversations/private', async ({ auth, body }) => {
    const targetId = requireString(body.userId, 'userId', { min: 1, max: 64 });
    const target = requireUserRow(db, targetId);
    if (target.id === auth.userId) throw new HttpError(400, 'VALIDATION_ERROR', 'Use the self chat endpoint');
    if (isBlockedEither(db, auth.userId, target.id)) {
      throw new HttpError(403, 'BLOCKED', 'Messaging is not available between these users');
    }
    const dmKey = dmKeyFor(auth.userId, target.id);
    let conv = db.prepare('SELECT * FROM conversations WHERE dm_key = ?').get(dmKey);
    let created = false;
    if (!conv) {
      const id = newId('cnv_');
      const t = now();
      db.prepare(
        `INSERT INTO conversations (id, type, title, owner_id, dm_key, created_at) VALUES (?, 'private', '', NULL, ?, ?)`,
      ).run(id, dmKey, t);
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at) VALUES (?, ?, 'member', ?)`,
      ).run(id, auth.userId, t);
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at) VALUES (?, ?, 'member', ?)`,
      ).run(id, target.id, t);
      db.prepare('INSERT OR IGNORE INTO contacts (user_id, contact_id, created_at) VALUES (?, ?, ?)').run(auth.userId, target.id, t);
      db.prepare('INSERT OR IGNORE INTO contacts (user_id, contact_id, created_at) VALUES (?, ?, ?)').run(target.id, auth.userId, t);
      conv = db.prepare('SELECT * FROM conversations WHERE id = ?').get(id);
      created = true;
    }
    const member = getMembership(db, conv.id, auth.userId);
    const other = getMembership(db, conv.id, target.id);
    if (created) {
      hub.sendToUser(target.id, {
        type: 'conversation.new',
        conversation: formatConversation(services, conv, other, target.id),
      });
    }
    const payload = { conversation: formatConversation(services, conv, member, auth.userId) };
    return created ? { status: 201, body: payload } : payload;
  });

  router.post('/conversations/self', async ({ auth }) => {
    const dmKey = `self:${auth.userId}`;
    let conv = db.prepare('SELECT * FROM conversations WHERE dm_key = ?').get(dmKey);
    let created = false;
    if (!conv) {
      const id = newId('cnv_');
      db.prepare(
        `INSERT INTO conversations (id, type, title, owner_id, dm_key, created_at) VALUES (?, 'self', '', ?, ?, ?)`,
      ).run(id, auth.userId, dmKey, now());
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at) VALUES (?, ?, 'owner', ?)`,
      ).run(id, auth.userId, now());
      conv = db.prepare('SELECT * FROM conversations WHERE id = ?').get(id);
      created = true;
    }
    const member = getMembership(db, conv.id, auth.userId);
    const payload = { conversation: formatConversation(services, conv, member, auth.userId) };
    return created ? { status: 201, body: payload } : payload;
  });

  router.get('/conversations', async ({ auth, query }) => {
    const archivedFilter = query.archived === '1' ? 1 : query.archived === 'all' ? null : 0;
    const rows = db
      .prepare(
        `SELECT cm.archived AS m_archived, c.* FROM conversation_members cm
         JOIN conversations c ON c.id = cm.conversation_id WHERE cm.user_id = ?`,
      )
      .all(auth.userId);
    const conversations = [];
    for (const conv of rows) {
      if (archivedFilter !== null && Number(conv.m_archived) !== archivedFilter) continue;
      const member = getMembership(db, conv.id, auth.userId);
      conversations.push(formatConversation(services, conv, member, auth.userId));
    }
    conversations.sort((a, b) => {
      if (a.pinned !== b.pinned) return a.pinned ? -1 : 1;
      const ta = a.lastMessage?.createdAt ?? a.createdAt;
      const tb = b.lastMessage?.createdAt ?? b.createdAt;
      return tb - ta;
    });
    return { conversations };
  });

  router.get('/conversations/:id', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    return { conversation: formatConversation(services, conv, member, auth.userId) };
  });

  router.patch('/conversations/:id', async ({ auth, params, body }) => {
    const { member } = requireMembership(db, params.id, auth.userId);
    const sets = [];
    const vals = [];
    if (body.pinned !== undefined) {
      sets.push('pinned = ?');
      vals.push(body.pinned ? 1 : 0);
    }
    if (body.archived !== undefined) {
      sets.push('archived = ?');
      vals.push(body.archived ? 1 : 0);
    }
    if (body.mutedUntil !== undefined) {
      if (body.mutedUntil !== null) {
        const n = Number(body.mutedUntil);
        if (!Number.isFinite(n) || n < 0) throw new HttpError(400, 'VALIDATION_ERROR', 'mutedUntil must be null or a timestamp');
        sets.push('muted_until = ?');
        vals.push(n === 0 ? null : Math.floor(n));
      } else {
        sets.push('muted_until = ?');
        vals.push(null);
      }
    }
    if (sets.length) {
      vals.push(params.id, auth.userId);
      db.prepare(`UPDATE conversation_members SET ${sets.join(', ')} WHERE conversation_id = ? AND user_id = ?`).run(...vals);
    }
    const conv = requireConversation(db, params.id);
    const updatedMember = getMembership(db, params.id, auth.userId);
    return { conversation: formatConversation(services, conv, updatedMember, auth.userId) };
  });

  router.post('/conversations/:id/read', async ({ auth, params, body }) => {
    return markRead(services, auth.userId, params.id, body.messageId);
  });

  router.post('/conversations/:id/clear', async ({ auth, params }) => {
    requireMembership(db, params.id, auth.userId);
    const rows = db.prepare('SELECT id FROM messages WHERE conversation_id = ?').all(params.id);
    const t = now();
    for (const row of rows) {
      db.prepare('INSERT OR IGNORE INTO message_user_deletes (message_id, user_id, deleted_at) VALUES (?, ?, ?)').run(
        row.id,
        auth.userId,
        t,
      );
    }
    db.prepare(
      'UPDATE conversation_members SET last_read_at = ?, last_read_message_id = NULL WHERE conversation_id = ? AND user_id = ?',
    ).run(t, params.id, auth.userId);
    return { ok: true, cleared: rows.length };
  });

  router.post('/conversations/:id/leave', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type === 'private' || conv.type === 'self') {
      throw new HttpError(400, 'VALIDATION_ERROR', 'You cannot leave a private conversation');
    }
    if (member.role === 'owner') {
      throw new HttpError(400, 'OWNER_CANNOT_LEAVE', 'Transfer ownership or delete the conversation instead');
    }
    db.prepare('DELETE FROM conversation_members WHERE conversation_id = ? AND user_id = ?').run(params.id, auth.userId);
    hub.broadcastToConversation(params.id, { type: 'conversation.member_left', conversationId: params.id, userId: auth.userId });
    return { ok: true };
  });

  router.post('/conversations/:id/typing', async ({ auth, params, body }) => {
    requireMembership(db, params.id, auth.userId);
    hub.broadcastToConversation(
      params.id,
      { type: 'typing', conversationId: params.id, userId: auth.userId, isTyping: body.isTyping !== false },
      auth.userId,
    );
    return { ok: true };
  });

  router.post('/conversations/:id/messages', async ({ auth, params, body }) => {
    const result = createMessage(services, auth.userId, params.id, body);
    if (result.duplicate) return { message: result.message, duplicate: true };
    return { status: 201, body: { message: result.message, duplicate: false } };
  });

  router.get('/conversations/:id/messages', async ({ auth, params, query }) => {
    const conv = requireConversation(db, params.id);
    const access = canReadConversation(db, conv, auth.userId);
    if (!access.allowed) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
    const limit = clampInt(query.limit, 50, 1, 100);
    const before = query.before !== undefined ? Number(query.before) : null;
    const after = query.after !== undefined ? Number(query.after) : null;
    let rows;
    if (after !== null && Number.isFinite(after)) {
      rows = db
        .prepare(
          `SELECT m.* FROM messages m
           WHERE m.conversation_id = ? AND m.created_at > ?
             AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
           ORDER BY m.created_at ASC LIMIT ?`,
        )
        .all(params.id, after, auth.userId, limit);
    } else {
      const beforeTs = before !== null && Number.isFinite(before) ? before : Number.MAX_SAFE_INTEGER;
      rows = db
        .prepare(
          `SELECT m.* FROM messages m
           WHERE m.conversation_id = ? AND m.created_at < ?
             AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
           ORDER BY m.created_at DESC LIMIT ?`,
        )
        .all(params.id, beforeTs, auth.userId, limit)
        .reverse();
    }
    return {
      messages: rows.map((row) => formatMessage(db, row, auth.userId)),
      hasMore: rows.length === limit,
      myRole: access.member?.role ?? null,
    };
  });

  router.get('/conversations/:id/messages/search', async ({ auth, params, query }) => {
    const conv = requireConversation(db, params.id);
    const access = canReadConversation(db, conv, auth.userId);
    if (!access.allowed) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
    const q = requireString(query.q ?? '', 'q', { min: 1, max: 100 });
    const rows = db
      .prepare(
        `SELECT m.* FROM messages m
         WHERE m.conversation_id = ? AND m.deleted_at IS NULL AND m.encrypted = 0 AND m.body LIKE ? ESCAPE '\\'
           AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
         ORDER BY m.created_at DESC LIMIT 50`,
      )
      .all(params.id, likePattern(q), auth.userId);
    return { messages: rows.map((row) => formatMessage(db, row, auth.userId)) };
  });

  router.get('/conversations/:id/pinned', async ({ auth, params }) => {
    requireMembership(db, params.id, auth.userId);
    const rows = db
      .prepare(
        `SELECT * FROM messages WHERE conversation_id = ? AND pinned_at IS NOT NULL AND deleted_at IS NULL
         ORDER BY pinned_at DESC`,
      )
      .all(params.id);
    return { messages: rows.map((row) => formatMessage(db, row, auth.userId)) };
  });

  router.get('/messages/search', async ({ auth, query }) => {
    const q = requireString(query.q ?? '', 'q', { min: 1, max: 100 });
    const rows = db
      .prepare(
        `SELECT m.* FROM messages m
         JOIN conversation_members cm ON cm.conversation_id = m.conversation_id AND cm.user_id = ?
         WHERE m.deleted_at IS NULL AND m.encrypted = 0 AND m.body LIKE ? ESCAPE '\\'
           AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
         ORDER BY m.created_at DESC LIMIT 50`,
      )
      .all(auth.userId, likePattern(q), auth.userId);
    return { messages: rows.map((row) => formatMessage(db, row, auth.userId)) };
  });

  router.get('/messages/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    const conv = requireConversation(db, row.conversation_id);
    const access = canReadConversation(db, conv, auth.userId);
    if (!access.allowed) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
    const hidden = db
      .prepare('SELECT 1 AS x FROM message_user_deletes WHERE message_id = ? AND user_id = ?')
      .get(row.id, auth.userId);
    if (hidden) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    return { message: formatMessage(db, row, auth.userId) };
  });

  router.patch('/messages/:id', async ({ auth, params, body: input }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    const { conv, member } = requireMembership(db, row.conversation_id, auth.userId);
    if (row.deleted_at) throw new HttpError(400, 'MESSAGE_DELETED', 'Deleted messages cannot be edited');
    const isOwner = row.sender_id === auth.userId;
    if (!isOwner && !(conv.type === 'channel' && isAdmin(member))) {
      throw new HttpError(403, 'FORBIDDEN', 'You can only edit your own messages');
    }
    const rawText = input.text !== undefined ? input.text : input.body;
    if (rawText === undefined) throw new HttpError(400, 'VALIDATION_ERROR', 'Nothing to update');
    if (typeof rawText !== 'string') throw new HttpError(400, 'VALIDATION_ERROR', 'Message text must be a string');
    if (rawText.length > MAX_BODY_CHARS) throw new HttpError(400, 'VALIDATION_ERROR', 'Message body is too long');
    if (!row.encrypted && row.type === 'text' && rawText.trim().length === 0) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'Message body cannot be empty');
    }
    const t = now();
    db.prepare('UPDATE messages SET body = ?, edited_at = ? WHERE id = ?').run(rawText, t, row.id);
    const updated = db.prepare('SELECT * FROM messages WHERE id = ?').get(row.id);
    hub.broadcastToConversation(row.conversation_id, {
      type: 'message.updated',
      conversationId: row.conversation_id,
      message: formatMessage(db, updated, null),
    });
    return { message: formatMessage(db, updated, auth.userId) };
  });

  router.delete('/messages/:id', async ({ auth, params, query }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    const { conv, member } = requireMembership(db, row.conversation_id, auth.userId);
    const scope = query.scope === 'all' ? 'all' : 'me';
    if (scope === 'me') {
      db.prepare('INSERT OR REPLACE INTO message_user_deletes (message_id, user_id, deleted_at) VALUES (?, ?, ?)').run(
        row.id,
        auth.userId,
        now(),
      );
      hub.sendToUser(auth.userId, {
        type: 'message.deleted',
        conversationId: row.conversation_id,
        messageId: row.id,
        scope: 'me',
      });
      return { ok: true, scope };
    }
    const canDeleteAll = row.sender_id === auth.userId || ((conv.type === 'group' || conv.type === 'channel') && isAdmin(member));
    if (!canDeleteAll) throw new HttpError(403, 'FORBIDDEN', 'You cannot delete this message for everyone');
    const t = now();
    db.prepare(
      `UPDATE messages SET deleted_at = ?, body = '', location = NULL, contact_card = NULL, attachment_id = NULL, pinned_at = NULL
       WHERE id = ?`,
    ).run(t, row.id);
    db.prepare("DELETE FROM delivery_queue WHERE message_id = ? AND status = 'pending'").run(row.id);
    hub.broadcastToConversation(row.conversation_id, {
      type: 'message.deleted',
      conversationId: row.conversation_id,
      messageId: row.id,
      scope: 'all',
    });
    return { ok: true, scope };
  });

  router.post('/messages/:id/reactions', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    if (row.deleted_at) throw new HttpError(400, 'MESSAGE_DELETED', 'Deleted messages cannot be reacted to');
    const conv = requireConversation(db, row.conversation_id);
    const access = canReadConversation(db, conv, auth.userId);
    if (!access.allowed || !access.member) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
    const emoji = requireString(body.emoji, 'emoji', { min: 1, max: 16 });
    const existing = db
      .prepare('SELECT 1 AS x FROM message_reactions WHERE message_id = ? AND user_id = ? AND emoji = ?')
      .get(row.id, auth.userId, emoji);
    let added;
    if (existing) {
      db.prepare('DELETE FROM message_reactions WHERE message_id = ? AND user_id = ? AND emoji = ?').run(
        row.id,
        auth.userId,
        emoji,
      );
      added = false;
    } else {
      db.prepare(
        'INSERT INTO message_reactions (message_id, user_id, emoji, created_at) VALUES (?, ?, ?, ?)',
      ).run(row.id, auth.userId, emoji, now());
      added = true;
    }
    const reactions = db
      .prepare('SELECT emoji, COUNT(*) AS count FROM message_reactions WHERE message_id = ? GROUP BY emoji ORDER BY emoji')
      .all(row.id)
      .map((r) => ({ emoji: r.emoji, count: r.count }));
    hub.broadcastToConversation(row.conversation_id, {
      type: 'message.reaction',
      conversationId: row.conversation_id,
      messageId: row.id,
      reactions,
      userId: auth.userId,
      emoji,
      added,
    });
    return { reactions, added };
  });

  router.post('/messages/:id/read', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    const result = markRead(services, auth.userId, row.conversation_id, row.id);
    return { ok: true, lastReadAt: result.lastReadAt };
  });

  router.post('/messages/:id/delivered', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    return markDelivered(services, auth.userId, [row.id]);
  });

  router.post('/messages/:id/pin', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'MESSAGE_NOT_FOUND', 'Message not found');
    if (row.deleted_at) throw new HttpError(400, 'MESSAGE_DELETED', 'Deleted messages cannot be pinned');
    const { conv, member } = requireMembership(db, row.conversation_id, auth.userId);
    const canPin =
      conv.type === 'private' ||
      conv.type === 'self' ||
      isAdmin(member) ||
      row.sender_id === auth.userId;
    if (!canPin) throw new HttpError(403, 'FORBIDDEN', 'You cannot pin this message');
    const shouldPin = body.pin === undefined ? !row.pinned_at : !!body.pin;
    db.prepare('UPDATE messages SET pinned_at = ? WHERE id = ?').run(shouldPin ? now() : null, row.id);
    const updated = db.prepare('SELECT * FROM messages WHERE id = ?').get(row.id);
    hub.broadcastToConversation(row.conversation_id, {
      type: 'message.updated',
      conversationId: row.conversation_id,
      message: formatMessage(db, updated, null),
    });
    return { message: formatMessage(db, updated, auth.userId) };
  });
}
