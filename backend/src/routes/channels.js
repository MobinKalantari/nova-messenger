import { HttpError, now, newId, requireString, clampInt, validateUsername } from '../util.js';
import {
  requireConversation,
  requireMembership,
  isAdmin,
  getMembership,
  formatMessage,
  formatConversation,
  conversationMemberIds,
} from '../shared.js';
import { groupDetails, validateAvatar } from './groups.js';
import { createMessage } from './messaging.js';

function likePattern(q) {
  return `%${q.replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
}

function channelInfo(services, conv, viewerId) {
  const { db } = services;
  const count = db
    .prepare('SELECT COUNT(*) AS c FROM conversation_members WHERE conversation_id = ?')
    .get(conv.id).c;
  const member = viewerId ? getMembership(db, conv.id, viewerId) : null;
  return {
    id: conv.id,
    type: 'channel',
    title: conv.title,
    username: conv.username || null,
    description: conv.description || '',
    avatarUrl: conv.avatar_url || null,
    ownerId: conv.owner_id,
    isPublic: !!conv.is_public,
    subscriberCount: count,
    isMember: !!member,
    myRole: member?.role ?? null,
    canPost: member ? isAdmin(member) || !!member.can_post : false,
    createdAt: conv.created_at,
  };
}

export function registerChannelRoutes(router, services) {
  const { db, hub } = services;

  router.post('/channels', async ({ auth, body }) => {
    const title = requireString(body.title, 'title', { min: 1, max: 128 });
    const description = body.description === undefined ? '' : requireString(body.description, 'description', { min: 0, max: 1000 });
    const avatarUrl = body.avatarUrl === undefined ? null : validateAvatar(body.avatarUrl);
    let username = null;
    if (body.username !== undefined && body.username !== null && body.username !== '') {
      username = validateUsername(body.username);
      if (db.prepare('SELECT id FROM conversations WHERE username = ?').get(username)) {
        throw new HttpError(409, 'USERNAME_TAKEN', 'This channel username is already taken');
      }
    }
    const isPublic = body.isPublic === undefined ? true : !!body.isPublic;
    const id = newId('chn_');
    const t = now();
    db.prepare(
      `INSERT INTO conversations (id, type, title, description, avatar_url, owner_id, username, is_public, created_at)
       VALUES (?, 'channel', ?, ?, ?, ?, ?, ?, ?)`,
    ).run(id, title, description, avatarUrl, auth.userId, username, isPublic ? 1 : 0, t);
    db.prepare(
      `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
       VALUES (?, ?, 'owner', ?, 1, 1)`,
    ).run(id, auth.userId, t);
    const conv = requireConversation(db, id);
    return { status: 201, body: { channel: channelInfo(services, conv, auth.userId) } };
  });

  router.get('/channels/search', async ({ auth, query }) => {
    const q = requireString(query.q ?? '', 'q', { min: 1, max: 64 });
    const pattern = likePattern(q);
    const rows = db
      .prepare(
        `SELECT * FROM conversations WHERE type = 'channel' AND is_public = 1
         AND (title LIKE ? ESCAPE '\\' OR username LIKE ? ESCAPE '\\')
         ORDER BY title ASC LIMIT 30`,
      )
      .all(pattern, pattern);
    return { channels: rows.map((c) => channelInfo(services, c, auth.userId)) };
  });

  router.get('/channels/username/:username', async ({ auth, params }) => {
    const username = validateUsername(params.username);
    const conv = db.prepare('SELECT * FROM conversations WHERE type = ? AND username = ?').get('channel', username);
    if (!conv) throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    if (!conv.is_public && !getMembership(db, conv.id, auth.userId)) {
      throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    }
    return { channel: channelInfo(services, conv, auth.userId) };
  });

  router.get('/channels/:id', async ({ auth, params }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const member = getMembership(db, conv.id, auth.userId);
    if (!conv.is_public && !member) throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    return { channel: channelInfo(services, conv, auth.userId) };
  });

  router.patch('/channels/:id', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only channel admins can edit the channel');
    const sets = [];
    const vals = [];
    if (body.title !== undefined) {
      sets.push('title = ?');
      vals.push(requireString(body.title, 'title', { min: 1, max: 128 }));
    }
    if (body.description !== undefined) {
      sets.push('description = ?');
      vals.push(requireString(body.description ?? '', 'description', { min: 0, max: 1000 }));
    }
    if (body.avatarUrl !== undefined) {
      sets.push('avatar_url = ?');
      vals.push(validateAvatar(body.avatarUrl));
    }
    if (body.username !== undefined) {
      if (body.username === null || body.username === '') {
        sets.push('username = ?');
        vals.push(null);
      } else {
        const username = validateUsername(body.username);
        const taken = db.prepare('SELECT id FROM conversations WHERE username = ? AND id != ?').get(username, params.id);
        if (taken) throw new HttpError(409, 'USERNAME_TAKEN', 'This channel username is already taken');
        sets.push('username = ?');
        vals.push(username);
      }
    }
    if (body.isPublic !== undefined) {
      sets.push('is_public = ?');
      vals.push(body.isPublic ? 1 : 0);
    }
    if (sets.length) {
      vals.push(params.id);
      db.prepare(`UPDATE conversations SET ${sets.join(', ')} WHERE id = ?`).run(...vals);
    }
    const updated = requireConversation(db, params.id);
    hub.broadcastToConversation(params.id, {
      type: 'conversation.updated',
      conversationId: params.id,
      group: groupDetails(services, updated, null),
    });
    return { channel: channelInfo(services, updated, auth.userId) };
  });

  router.post('/channels/:id/subscribe', async ({ auth, params }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    let member = getMembership(db, conv.id, auth.userId);
    if (!member) {
      if (!conv.is_public) {
        throw new HttpError(403, 'INVITE_REQUIRED', 'This channel is private. Use an invite link to join.');
      }
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
         VALUES (?, ?, 'subscriber', ?, 0, 0)`,
      ).run(conv.id, auth.userId, now());
      member = getMembership(db, conv.id, auth.userId);
      hub.broadcastToConversation(conv.id, {
        type: 'conversation.updated',
        conversationId: conv.id,
        group: groupDetails(services, conv, null),
      });
    }
    return { conversation: formatConversation(services, conv, member, auth.userId), channel: channelInfo(services, conv, auth.userId) };
  });

  router.post('/channels/:id/unsubscribe', async ({ auth, params }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const member = getMembership(db, conv.id, auth.userId);
    if (!member) return { ok: true };
    if (member.role === 'owner') throw new HttpError(400, 'OWNER_CANNOT_LEAVE', 'The owner must delete the channel instead');
    db.prepare('DELETE FROM conversation_members WHERE conversation_id = ? AND user_id = ?').run(params.id, auth.userId);
    hub.sendToUser(auth.userId, { type: 'conversation.removed', conversationId: params.id });
    return { ok: true };
  });

  router.post('/channels/:id/admins', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    if (member.role !== 'owner') throw new HttpError(403, 'FORBIDDEN', 'Only the channel owner can manage admins');
    const userId = requireString(body.userId, 'userId', { min: 1, max: 64 });
    const role = body.role === 'admin' ? 'admin' : 'subscriber';
    const target = getMembership(db, params.id, userId);
    if (!target) throw new HttpError(404, 'MEMBER_NOT_FOUND', 'User is not a channel member');
    if (target.role === 'owner') throw new HttpError(403, 'FORBIDDEN', 'The owner role cannot be changed');
    db.prepare(
      'UPDATE conversation_members SET role = ?, can_post = ?, can_media = ? WHERE conversation_id = ? AND user_id = ?',
    ).run(role, role === 'admin' ? 1 : 0, role === 'admin' ? 1 : 0, params.id, userId);
    hub.broadcastToConversation(params.id, {
      type: 'conversation.updated',
      conversationId: params.id,
      group: groupDetails(services, conv, null),
    });
    return { ok: true, role };
  });

  router.get('/channels/:id/posts', async ({ auth, params, query }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const member = getMembership(db, conv.id, auth.userId);
    if (!conv.is_public && !member) throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const limit = clampInt(query.limit, 30, 1, 100);
    const before = query.before !== undefined ? Number(query.before) : Number.MAX_SAFE_INTEGER;
    const rows = db
      .prepare(
        `SELECT m.* FROM messages m
         WHERE m.conversation_id = ? AND m.created_at < ?
           AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
         ORDER BY m.created_at DESC LIMIT ?`,
      )
      .all(params.id, Number.isFinite(before) ? before : Number.MAX_SAFE_INTEGER, auth.userId, limit)
      .reverse();
    return { posts: rows.map((row) => formatMessage(db, row, auth.userId)), hasMore: rows.length === limit };
  });

  router.post('/channels/:id/posts', async ({ auth, params, body }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const result = createMessage(services, auth.userId, params.id, body);
    if (result.duplicate) return { post: result.message, duplicate: true };
    return { status: 201, body: { post: result.message, duplicate: false } };
  });

  router.patch('/channels/:id/posts/:postId', async ({ auth, params, body: input }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const row = db.prepare('SELECT * FROM messages WHERE id = ? AND conversation_id = ?').get(params.postId, params.id);
    if (!row) throw new HttpError(404, 'POST_NOT_FOUND', 'Post not found');
    if (row.deleted_at) throw new HttpError(400, 'MESSAGE_DELETED', 'Deleted posts cannot be edited');
    if (!isAdmin(member) && row.sender_id !== auth.userId) {
      throw new HttpError(403, 'FORBIDDEN', 'Only channel admins or the author can edit this post');
    }
    const rawText = input.text !== undefined ? input.text : input.body;
    if (typeof rawText !== 'string' || rawText.trim().length === 0 || rawText.length > 256 * 1024) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'Post text is not valid');
    }
    db.prepare('UPDATE messages SET body = ?, edited_at = ? WHERE id = ?').run(rawText, now(), row.id);
    const updated = db.prepare('SELECT * FROM messages WHERE id = ?').get(row.id);
    hub.broadcastToConversation(params.id, {
      type: 'message.updated',
      conversationId: params.id,
      message: formatMessage(db, updated, null),
    });
    return { post: formatMessage(db, updated, auth.userId) };
  });

  router.delete('/channels/:id/posts/:postId', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const row = db.prepare('SELECT * FROM messages WHERE id = ? AND conversation_id = ?').get(params.postId, params.id);
    if (!row) throw new HttpError(404, 'POST_NOT_FOUND', 'Post not found');
    if (!isAdmin(member) && row.sender_id !== auth.userId) {
      throw new HttpError(403, 'FORBIDDEN', 'Only channel admins or the author can delete this post');
    }
    db.prepare(
      `UPDATE messages SET deleted_at = ?, body = '', location = NULL, contact_card = NULL, attachment_id = NULL, pinned_at = NULL WHERE id = ?`,
    ).run(now(), row.id);
    db.prepare("DELETE FROM delivery_queue WHERE message_id = ? AND status = 'pending'").run(row.id);
    hub.broadcastToConversation(params.id, {
      type: 'message.deleted',
      conversationId: params.id,
      messageId: row.id,
      scope: 'all',
    });
    return { ok: true };
  });

  router.post('/channels/:id/posts/:postId/view', async ({ auth, params }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const member = getMembership(db, conv.id, auth.userId);
    if (!conv.is_public && !member) throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const row = db.prepare('SELECT * FROM messages WHERE id = ? AND conversation_id = ?').get(params.postId, params.id);
    if (!row) throw new HttpError(404, 'POST_NOT_FOUND', 'Post not found');
    const inserted = db
      .prepare('INSERT OR IGNORE INTO channel_post_views (message_id, user_id, viewed_at) VALUES (?, ?, ?)')
      .run(row.id, auth.userId, now());
    if (Number(inserted.changes) > 0) {
      db.prepare('UPDATE messages SET views = views + 1 WHERE id = ?').run(row.id);
    }
    const updated = db.prepare('SELECT views FROM messages WHERE id = ?').get(row.id);
    return { views: updated.views };
  });

  router.get('/channels/:id/subscribers', async ({ auth, params }) => {
    const conv = requireConversation(db, params.id);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    const member = getMembership(db, conv.id, auth.userId);
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only channel admins can list subscribers');
    const rows = db
      .prepare(
        `SELECT cm.role, cm.joined_at, u.id, u.username, u.display_name, u.avatar_url
         FROM conversation_members cm JOIN users u ON u.id = cm.user_id
         WHERE cm.conversation_id = ? ORDER BY cm.joined_at DESC LIMIT 500`,
      )
      .all(params.id);
    return {
      subscribers: rows.map((r) => ({
        userId: r.id,
        username: r.username,
        displayName: r.display_name,
        avatarUrl: r.avatar_url || null,
        role: r.role,
        joinedAt: r.joined_at,
      })),
    };
  });

  router.delete('/channels/:id', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'channel') throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'Channel not found');
    if (member.role !== 'owner') throw new HttpError(403, 'FORBIDDEN', 'Only the channel owner can delete the channel');
    const memberIds = conversationMemberIds(db, params.id);
    db.prepare('DELETE FROM conversations WHERE id = ?').run(params.id);
    for (const uid of memberIds) {
      if (uid !== auth.userId) hub.sendToUser(uid, { type: 'conversation.removed', conversationId: params.id });
    }
    return { ok: true, deleted: true };
  });
}
