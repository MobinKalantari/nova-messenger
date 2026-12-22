import { HttpError, now, newId, requireString, randomToken } from '../util.js';
import {
  requireUserRow,
  requireConversation,
  requireMembership,
  isAdmin,
  getMembership,
  conversationMemberIds,
  formatConversation,
  publicUser,
} from '../shared.js';

function validateAvatar(value) {
  if (value === null || value === '') return null;
  const v = requireString(value, 'avatarUrl', { min: 1, max: 512 });
  if (!/^https?:\/\//i.test(v)) throw new HttpError(400, 'VALIDATION_ERROR', 'avatarUrl must be an http(s) URL');
  return v;
}

function groupDetails(services, conv, viewerId) {
  const { db } = services;
  const members = db
    .prepare(
      `SELECT cm.*, u.username, u.display_name, u.avatar_url, u.bio, u.created_at AS user_created_at
       FROM conversation_members cm JOIN users u ON u.id = cm.user_id
       WHERE cm.conversation_id = ? ORDER BY CASE cm.role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 ELSE 2 END, cm.joined_at ASC`,
    )
    .all(conv.id);
  return {
    id: conv.id,
    type: conv.type,
    title: conv.title,
    description: conv.description || '',
    avatarUrl: conv.avatar_url || null,
    ownerId: conv.owner_id,
    createdAt: conv.created_at,
    members: members.map((m) => ({
      user: {
        id: m.user_id,
        username: m.username,
        displayName: m.display_name,
        avatarUrl: m.avatar_url || null,
        bio: m.bio || '',
        createdAt: m.user_created_at,
      },
      role: m.role,
      canPost: isAdmin(m) || !!m.can_post,
      canMedia: isAdmin(m) || !!m.can_media,
      joinedAt: m.joined_at,
    })),
    viewerRole: getMembership(db, conv.id, viewerId)?.role ?? null,
  };
}

export function registerGroupRoutes(router, services) {
  const { db, hub } = services;

  router.post('/groups', async ({ auth, body }) => {
    const title = requireString(body.title, 'title', { min: 1, max: 80 });
    const description = body.description === undefined ? '' : requireString(body.description, 'description', { min: 0, max: 500 });
    const avatarUrl = body.avatarUrl === undefined ? null : validateAvatar(body.avatarUrl);
    if (!Array.isArray(body.memberIds)) throw new HttpError(400, 'VALIDATION_ERROR', 'memberIds must be an array');
    if (body.memberIds.length > 100) throw new HttpError(400, 'VALIDATION_ERROR', 'A group can start with at most 100 members');
    const memberIds = [...new Set(body.memberIds.map((id, i) => requireString(id, `memberIds[${i}]`, { min: 1, max: 64 })))];
    for (const id of memberIds) {
      if (id === auth.userId) continue;
      requireUserRow(db, id);
    }
    const id = newId('grp_');
    const t = now();
    db.prepare(
      `INSERT INTO conversations (id, type, title, description, avatar_url, owner_id, created_at)
       VALUES (?, 'group', ?, ?, ?, ?, ?)`,
    ).run(id, title, description, avatarUrl, auth.userId, t);
    db.prepare(
      `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
       VALUES (?, ?, 'owner', ?, 1, 1)`,
    ).run(id, auth.userId, t);
    for (const uid of memberIds) {
      if (uid === auth.userId) continue;
      db.prepare(
        `INSERT OR IGNORE INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
         VALUES (?, ?, 'member', ?, 1, 1)`,
      ).run(id, uid, t);
    }
    const conv = requireConversation(db, id);
    for (const uid of conversationMemberIds(db, id)) {
      if (uid === auth.userId) continue;
      hub.sendToUser(uid, { type: 'conversation.new', conversation: formatConversation(services, conv, getMembership(db, id, uid), uid) });
    }
    const member = getMembership(db, id, auth.userId);
    return { status: 201, body: { conversation: formatConversation(services, conv, member, auth.userId), group: groupDetails(services, conv, auth.userId) } };
  });

  router.get('/groups/:id', async ({ auth, params }) => {
    const { conv } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    return { group: groupDetails(services, conv, auth.userId) };
  });

  router.patch('/groups/:id', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only group admins can edit the group');
    const sets = [];
    const vals = [];
    if (body.title !== undefined) {
      sets.push('title = ?');
      vals.push(requireString(body.title, 'title', { min: 1, max: 80 }));
    }
    if (body.description !== undefined) {
      sets.push('description = ?');
      vals.push(requireString(body.description ?? '', 'description', { min: 0, max: 500 }));
    }
    if (body.avatarUrl !== undefined) {
      sets.push('avatar_url = ?');
      vals.push(validateAvatar(body.avatarUrl));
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
    return { group: groupDetails(services, updated, auth.userId) };
  });

  router.post('/groups/:id/members', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only group admins can add members');
    if (!Array.isArray(body.userIds) || body.userIds.length === 0 || body.userIds.length > 100) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'userIds must contain 1 to 100 user ids');
    }
    const added = [];
    for (const [i, raw] of body.userIds.entries()) {
      const uid = requireString(raw, `userIds[${i}]`, { min: 1, max: 64 });
      requireUserRow(db, uid);
      if (getMembership(db, params.id, uid)) continue;
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
         VALUES (?, ?, 'member', ?, 1, 1)`,
      ).run(params.id, uid, now());
      added.push(uid);
      hub.sendToUser(uid, {
        type: 'conversation.new',
        conversation: formatConversation(services, conv, getMembership(db, params.id, uid), uid),
      });
    }
    if (added.length) {
      hub.broadcastToConversation(params.id, {
        type: 'conversation.updated',
        conversationId: params.id,
        group: groupDetails(services, conv, null),
      });
    }
    return { added, group: groupDetails(services, conv, auth.userId) };
  });

  router.delete('/groups/:id/members/:userId', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    const targetId = params.userId;
    if (targetId === auth.userId) {
      if (member.role === 'owner') throw new HttpError(400, 'OWNER_CANNOT_LEAVE', 'The owner must delete the group or transfer ownership');
    } else {
      if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only group admins can remove members');
      const target = getMembership(db, params.id, targetId);
      if (!target) throw new HttpError(404, 'MEMBER_NOT_FOUND', 'Member not found');
      if (target.role === 'owner' || (target.role === 'admin' && member.role !== 'owner')) {
        throw new HttpError(403, 'FORBIDDEN', 'You cannot remove this member');
      }
    }
    db.prepare('DELETE FROM conversation_members WHERE conversation_id = ? AND user_id = ?').run(params.id, targetId);
    hub.broadcastToConversation(params.id, {
      type: 'conversation.member_left',
      conversationId: params.id,
      userId: targetId,
      group: groupDetails(services, conv, null),
    });
    hub.sendToUser(targetId, { type: 'conversation.removed', conversationId: params.id });
    return { ok: true };
  });

  router.patch('/groups/:id/members/:userId', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only group admins can change member permissions');
    const target = getMembership(db, params.id, params.userId);
    if (!target) throw new HttpError(404, 'MEMBER_NOT_FOUND', 'Member not found');
    if (target.role === 'owner') throw new HttpError(403, 'FORBIDDEN', 'The owner role cannot be changed');
    const sets = [];
    const vals = [];
    if (body.role !== undefined) {
      if (member.role !== 'owner') throw new HttpError(403, 'FORBIDDEN', 'Only the owner can change admin roles');
      if (!['admin', 'member'].includes(body.role)) throw new HttpError(400, 'VALIDATION_ERROR', 'role must be admin or member');
      sets.push('role = ?');
      vals.push(body.role);
    }
    if (body.canPost !== undefined) {
      if (member.role !== 'owner' && target.role === 'admin') {
        throw new HttpError(403, 'FORBIDDEN', 'Only the owner can restrict an admin');
      }
      sets.push('can_post = ?');
      vals.push(body.canPost ? 1 : 0);
    }
    if (body.canMedia !== undefined) {
      if (member.role !== 'owner' && target.role === 'admin') {
        throw new HttpError(403, 'FORBIDDEN', 'Only the owner can restrict an admin');
      }
      sets.push('can_media = ?');
      vals.push(body.canMedia ? 1 : 0);
    }
    if (sets.length) {
      vals.push(params.id, params.userId);
      db.prepare(`UPDATE conversation_members SET ${sets.join(', ')} WHERE conversation_id = ? AND user_id = ?`).run(...vals);
      hub.broadcastToConversation(params.id, {
        type: 'conversation.updated',
        conversationId: params.id,
        group: groupDetails(services, conv, null),
      });
    }
    return { group: groupDetails(services, conv, auth.userId) };
  });

  router.post('/groups/:id/invites', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group' && conv.type !== 'channel') {
      throw new HttpError(400, 'VALIDATION_ERROR', 'Invites are only available for groups and channels');
    }
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only admins can create invite links');
    let expiresAt = null;
    if (body.expiresInHours !== undefined && body.expiresInHours !== null) {
      const hours = Number(body.expiresInHours);
      if (!Number.isFinite(hours) || hours <= 0 || hours > 24 * 90) {
        throw new HttpError(400, 'VALIDATION_ERROR', 'expiresInHours must be between 1 and 2160');
      }
      expiresAt = now() + Math.floor(hours * 3600 * 1000);
    }
    let maxUses = null;
    if (body.maxUses !== undefined && body.maxUses !== null) {
      const uses = Number(body.maxUses);
      if (!Number.isInteger(uses) || uses < 1 || uses > 100000) {
        throw new HttpError(400, 'VALIDATION_ERROR', 'maxUses must be between 1 and 100000');
      }
      maxUses = uses;
    }
    const code = randomToken(9);
    const id = newId('inv_');
    db.prepare(
      `INSERT INTO group_invites (id, conversation_id, code, created_by, expires_at, max_uses, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ).run(id, params.id, code, auth.userId, expiresAt, maxUses, now());
    return {
      status: 201,
      body: { invite: { id, code, url: `${services.config.publicUrl}/join/${code}`, expiresAt, maxUses } },
    };
  });

  router.get('/groups/:id/invites', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group' && conv.type !== 'channel') throw new HttpError(404, 'NOT_FOUND', 'Not found');
    if (!isAdmin(member)) throw new HttpError(403, 'FORBIDDEN', 'Only admins can list invite links');
    const rows = db
      .prepare('SELECT * FROM group_invites WHERE conversation_id = ? ORDER BY created_at DESC LIMIT 100')
      .all(params.id);
    return {
      invites: rows.map((r) => ({
        id: r.id,
        code: r.code,
        url: `${services.config.publicUrl}/join/${r.code}`,
        expiresAt: r.expires_at,
        maxUses: r.max_uses,
        uses: r.uses,
        createdAt: r.created_at,
      })),
    };
  });

  router.post('/invites/:code/join', async ({ auth, params }) => {
    const invite = db.prepare('SELECT * FROM group_invites WHERE code = ?').get(params.code);
    if (!invite) throw new HttpError(404, 'INVITE_NOT_FOUND', 'Invite link is not valid');
    if (invite.expires_at && invite.expires_at <= now()) throw new HttpError(410, 'INVITE_EXPIRED', 'Invite link has expired');
    if (invite.max_uses && invite.uses >= invite.max_uses) {
      throw new HttpError(410, 'INVITE_EXHAUSTED', 'Invite link has no remaining uses');
    }
    const conv = requireConversation(db, invite.conversation_id);
    let member = getMembership(db, conv.id, auth.userId);
    if (!member) {
      const isChannel = conv.type === 'channel';
      db.prepare(
        `INSERT INTO conversation_members (conversation_id, user_id, role, joined_at, can_post, can_media)
         VALUES (?, ?, ?, ?, ?, ?)`,
      ).run(conv.id, auth.userId, isChannel ? 'subscriber' : 'member', now(), isChannel ? 0 : 1, isChannel ? 0 : 1);
      db.prepare('UPDATE group_invites SET uses = uses + 1 WHERE id = ?').run(invite.id);
      member = getMembership(db, conv.id, auth.userId);
      hub.broadcastToConversation(conv.id, {
        type: 'conversation.updated',
        conversationId: conv.id,
        group: groupDetails(services, conv, null),
      });
    }
    return { conversation: formatConversation(services, conv, member, auth.userId) };
  });

  router.delete('/groups/:id', async ({ auth, params }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    if (member.role !== 'owner') throw new HttpError(403, 'FORBIDDEN', 'Only the group owner can delete the group');
    const memberIds = conversationMemberIds(db, params.id);
    db.prepare('DELETE FROM conversations WHERE id = ?').run(params.id);
    for (const uid of memberIds) {
      if (uid !== auth.userId) hub.sendToUser(uid, { type: 'conversation.removed', conversationId: params.id });
    }
    return { ok: true, deleted: true };
  });

  router.post('/groups/:id/transfer-ownership', async ({ auth, params, body }) => {
    const { conv, member } = requireMembership(db, params.id, auth.userId);
    if (conv.type !== 'group') throw new HttpError(404, 'GROUP_NOT_FOUND', 'Group not found');
    if (member.role !== 'owner') throw new HttpError(403, 'FORBIDDEN', 'Only the owner can transfer ownership');
    const newOwnerId = requireString(body.userId, 'userId', { min: 1, max: 64 });
    const target = getMembership(db, params.id, newOwnerId);
    if (!target) throw new HttpError(404, 'MEMBER_NOT_FOUND', 'Member not found');
    if (newOwnerId === auth.userId) throw new HttpError(400, 'VALIDATION_ERROR', 'You already own this group');
    const t = now();
    db.prepare("UPDATE conversation_members SET role = 'owner' WHERE conversation_id = ? AND user_id = ?").run(params.id, newOwnerId);
    db.prepare("UPDATE conversation_members SET role = 'admin' WHERE conversation_id = ? AND user_id = ?").run(params.id, auth.userId);
    db.prepare('UPDATE conversations SET owner_id = ? WHERE id = ?').run(newOwnerId, params.id);
    hub.broadcastToConversation(params.id, {
      type: 'conversation.updated',
      conversationId: params.id,
      group: groupDetails(services, conv, null),
    });
    return { ok: true, ownerId: newOwnerId, updatedAt: t };
  });
}

export { groupDetails, validateAvatar };
