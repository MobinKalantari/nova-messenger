import { HttpError, parseJsonField } from './util.js';

export function publicUser(row) {
  if (!row) return null;
  return {
    id: row.id,
    username: row.username,
    displayName: row.display_name,
    bio: row.bio || '',
    avatarUrl: row.avatar_url || null,
    createdAt: row.created_at,
    customStatus: row.custom_status || '',
    customStatusEmoji: row.custom_status_emoji || '',
    isVerified: !!row.is_verified,
  };
}

export function selfUser(row) {
  return {
    ...publicUser(row),
    email: row.email,
    emailVerified: !!row.email_verified,
    novaId: row.nova_id || null,
  };
}

export function formatPoll(db, messageId, viewerId) {
  const poll = db.prepare('SELECT * FROM polls WHERE message_id = ?').get(messageId);
  if (!poll) return null;
  let options;
  try {
    options = JSON.parse(poll.options);
  } catch {
    options = [];
  }
  if (!Array.isArray(options)) options = [];
  const rows = db.prepare('SELECT user_id, option_index FROM poll_votes WHERE message_id = ?').all(messageId);
  const counts = options.map(() => 0);
  const voters = new Set();
  const myVotes = [];
  for (const r of rows) {
    if (r.option_index >= 0 && r.option_index < counts.length) counts[r.option_index] += 1;
    voters.add(r.user_id);
    if (viewerId && r.user_id === viewerId) myVotes.push(r.option_index);
  }
  return {
    question: poll.question,
    options,
    multiple: !!poll.multiple,
    anonymous: !!poll.anonymous,
    counts,
    totalVotes: voters.size,
    myVotes,
    createdAt: poll.created_at,
  };
}

export function requireUserRow(db, userId) {
  const row = db.prepare('SELECT * FROM users WHERE id = ? AND deleted_at IS NULL').get(userId);
  if (!row) throw new HttpError(404, 'USER_NOT_FOUND', 'User not found');
  return row;
}

export function dmKeyFor(a, b) {
  return [a, b].sort().join(':');
}

export function requireConversation(db, conversationId) {
  const conv = db.prepare('SELECT * FROM conversations WHERE id = ?').get(conversationId);
  if (!conv) throw new HttpError(404, 'CONVERSATION_NOT_FOUND', 'Conversation not found');
  return conv;
}

export function getMembership(db, conversationId, userId) {
  return db
    .prepare('SELECT * FROM conversation_members WHERE conversation_id = ? AND user_id = ?')
    .get(conversationId, userId);
}

export function requireMembership(db, conversationId, userId) {
  const conv = requireConversation(db, conversationId);
  const member = getMembership(db, conversationId, userId);
  if (!member) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
  return { conv, member };
}

export function isAdmin(member) {
  return member && (member.role === 'owner' || member.role === 'admin');
}

export function isBlockedEither(db, a, b) {
  const row = db
    .prepare(
      'SELECT 1 AS x FROM blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1',
    )
    .get(a, b, b, a);
  return !!row;
}

export function conversationMemberIds(db, conversationId) {
  return db
    .prepare('SELECT user_id FROM conversation_members WHERE conversation_id = ?')
    .all(conversationId)
    .map((r) => r.user_id);
}

export function formatMessage(db, row, viewerId) {
  if (!row) return null;
  const reactions = db
    .prepare('SELECT emoji, COUNT(*) AS count FROM message_reactions WHERE message_id = ? GROUP BY emoji ORDER BY emoji')
    .all(row.id)
    .map((r) => ({ emoji: r.emoji, count: r.count }));
  const myReactions = viewerId
    ? db
        .prepare('SELECT emoji FROM message_reactions WHERE message_id = ? AND user_id = ?')
        .all(row.id, viewerId)
        .map((r) => r.emoji)
    : [];
  const receiptRows = db
    .prepare('SELECT user_id, status FROM message_receipts WHERE message_id = ?')
    .all(row.id);
  const deleted = !!row.deleted_at;
  return {
    id: row.id,
    conversationId: row.conversation_id,
    senderId: row.sender_id,
    clientMsgId: row.client_msg_id,
    type: row.type,
    body: deleted ? '' : row.body,
    encrypted: !!row.encrypted,
    replyToId: row.reply_to_id,
    attachmentId: deleted ? null : row.attachment_id,
    location: deleted ? null : parseJsonField(row.location),
    contactCard: deleted ? null : parseJsonField(row.contact_card),
    poll: deleted ? null : formatPoll(db, row.id, viewerId),
    createdAt: row.created_at,
    editedAt: row.edited_at,
    deletedAt: row.deleted_at,
    pinned: !!row.pinned_at,
    views: row.views,
    reactions,
    myReactions,
    receipts: receiptRows.map((r) => ({ userId: r.user_id, status: r.status })),
  };
}

export function formatAttachment(row) {
  return {
    id: row.id,
    fileName: row.file_name,
    mime: row.mime,
    size: row.size,
    sha256: row.sha256,
    encrypted: !!row.encrypted,
    conversationId: row.conversation_id,
    createdAt: row.created_at,
  };
}

export function getSettings(db, userId) {
  let row = db.prepare('SELECT * FROM user_settings WHERE user_id = ?').get(userId);
  if (!row) {
    db.prepare('INSERT INTO user_settings (user_id) VALUES (?)').run(userId);
    row = db.prepare('SELECT * FROM user_settings WHERE user_id = ?').get(userId);
  }
  return row;
}

export function formatSettings(row) {
  return {
    theme: row.theme,
    language: row.language,
    fontScale: row.font_scale,
    chatColor: row.chat_color,
    lastSeenPrivacy: row.last_seen_privacy,
    readReceipts: !!row.read_receipts,
    notificationPreview: !!row.notification_preview,
    autoDownloadMedia: !!row.auto_download_media,
  };
}

export function shareConversation(db, a, b) {
  const row = db
    .prepare(
      `SELECT 1 AS x FROM conversation_members m1
       JOIN conversation_members m2 ON m1.conversation_id = m2.conversation_id
       WHERE m1.user_id = ? AND m2.user_id = ? LIMIT 1`,
    )
    .get(a, b);
  return !!row;
}

export function lastSeenFor(db, targetId, viewerId, hub) {
  const settings = getSettings(db, targetId);
  const privacy = settings.last_seen_privacy;
  let allowed = privacy === 'everyone';
  if (privacy === 'contacts') allowed = viewerId === targetId || shareConversation(db, viewerId, targetId);
  if (viewerId === targetId) allowed = true;
  let lastSeenAt = null;
  if (allowed) {
    const row = db
      .prepare('SELECT MAX(last_seen_at) AS m FROM sessions WHERE user_id = ? AND revoked_at IS NULL')
      .get(targetId);
    lastSeenAt = row?.m ?? null;
  }
  return { online: hub ? hub.isOnline(targetId) : false, lastSeenAt };
}

export function formatConversation(services, conv, member, userId) {
  const { db, hub } = services;
  let peer = null;
  if (conv.type === 'private') {
    const other = db
      .prepare(
        `SELECT u.* FROM conversation_members cm JOIN users u ON u.id = cm.user_id
         WHERE cm.conversation_id = ? AND cm.user_id != ? LIMIT 1`,
      )
      .get(conv.id, userId);
    if (other) {
      const presence = lastSeenFor(db, other.id, userId, hub);
      peer = {
        ...publicUser(other),
        online: presence.online,
        lastSeenAt: presence.lastSeenAt,
      };
    }
  }
  const lastMessageRow = db
    .prepare(
      `SELECT m.* FROM messages m
       WHERE m.conversation_id = ?
         AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)
       ORDER BY m.created_at DESC LIMIT 1`,
    )
    .get(conv.id, userId);
  const unreadRow = db
    .prepare(
      `SELECT COUNT(*) AS c FROM messages m
       WHERE m.conversation_id = ? AND m.sender_id != ? AND m.deleted_at IS NULL
         AND m.created_at > ?
         AND NOT EXISTS (SELECT 1 FROM message_user_deletes d WHERE d.message_id = m.id AND d.user_id = ?)`,
    )
    .get(conv.id, userId, member.last_read_at || 0, userId);
  const memberCountRow = db
    .prepare('SELECT COUNT(*) AS c FROM conversation_members WHERE conversation_id = ?')
    .get(conv.id);

  return {
    id: conv.id,
    type: conv.type,
    title: conv.type === 'private' ? peer?.displayName || 'Chat' : conv.title,
    description: conv.description || '',
    avatarUrl: conv.type === 'private' ? peer?.avatarUrl || null : conv.avatar_url || null,
    username: conv.username || null,
    isPublic: !!conv.is_public,
    ownerId: conv.owner_id || null,
    peer,
    memberCount: memberCountRow.c,
    myRole: member.role,
    canPost: isAdmin(member) || !!member.can_post,
    canMedia: isAdmin(member) || !!member.can_media,
    pinned: !!member.pinned,
    archived: !!member.archived,
    mutedUntil: member.muted_until || null,
    lastReadAt: member.last_read_at || 0,
    lastMessage: lastMessageRow ? formatMessage(db, lastMessageRow, userId) : null,
    unreadCount: unreadRow.c,
    createdAt: conv.created_at,
  };
}
