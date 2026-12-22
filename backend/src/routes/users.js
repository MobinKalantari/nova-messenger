import {
  HttpError,
  now,
  newId,
  requireString,
  validateUsername,
  validatePassword,
  hashPassword,
  verifyPassword,
  parseJsonField,
} from '../util.js';
import {
  publicUser,
  selfUser,
  requireUserRow,
  getSettings,
  formatSettings,
  lastSeenFor,
  shareConversation,
  formatAttachment,
} from '../shared.js';

const THEMES = ['system', 'light', 'dark'];
const LANGUAGES = ['fa', 'en'];
const LAST_SEEN_PRIVACY = ['everyone', 'contacts', 'nobody'];

function likePattern(q) {
  return `%${q.replace(/[\\%_]/g, (m) => `\\${m}`)}%`;
}

export function registerUserRoutes(router, services) {
  const { db, hub } = services;

  router.get('/me', async ({ auth }) => {
    const row = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    if (!row) throw new HttpError(404, 'USER_NOT_FOUND', 'User not found');
    return { user: selfUser(row), settings: formatSettings(getSettings(db, auth.userId)), deviceId: auth.deviceId };
  });

  router.patch('/me', async ({ auth, body }) => {
    const sets = [];
    const vals = [];
    if (body.displayName !== undefined) {
      const v = requireString(body.displayName, 'displayName', { min: 1, max: 64 });
      sets.push('display_name = ?');
      vals.push(v);
    }
    if (body.bio !== undefined) {
      const v = requireString(body.bio ?? '', 'bio', { min: 0, max: 280 });
      sets.push('bio = ?');
      vals.push(v);
    }
    if (body.avatarUrl !== undefined) {
      if (body.avatarUrl === null || body.avatarUrl === '') {
        sets.push('avatar_url = ?');
        vals.push(null);
      } else {
        const v = requireString(body.avatarUrl, 'avatarUrl', { min: 1, max: 512 });
        if (!/^https?:\/\//i.test(v)) throw new HttpError(400, 'VALIDATION_ERROR', 'avatarUrl must be an http(s) URL');
        sets.push('avatar_url = ?');
        vals.push(v);
      }
    }
    if (body.username !== undefined) {
      const username = validateUsername(body.username);
      const taken = db.prepare('SELECT id FROM users WHERE username = ? AND id != ?').get(username, auth.userId);
      if (taken) throw new HttpError(409, 'USERNAME_TAKEN', 'This username is already taken');
      sets.push('username = ?');
      vals.push(username);
    }
    if (sets.length) {
      vals.push(auth.userId);
      db.prepare(`UPDATE users SET ${sets.join(', ')} WHERE id = ?`).run(...vals);
    }
    const row = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    return { user: selfUser(row) };
  });

  router.post('/me/password', async ({ auth, body }) => {
    const currentPassword = requireString(body.currentPassword, 'currentPassword', { max: 128, trim: false });
    const newPassword = validatePassword(body.newPassword);
    const user = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    if (!user || !verifyPassword(currentPassword, user.password_salt, user.password_hash)) {
      throw new HttpError(401, 'INVALID_CREDENTIALS', 'Current password is incorrect');
    }
    const { hash, salt } = hashPassword(newPassword);
    const t = now();
    db.prepare('UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?').run(hash, salt, auth.userId);
    db.prepare('UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND id != ? AND revoked_at IS NULL').run(
      t,
      auth.userId,
      auth.sessionId,
    );
    return { ok: true };
  });

  router.get('/me/settings', async ({ auth }) => {
    return { settings: formatSettings(getSettings(db, auth.userId)) };
  });

  router.patch('/me/settings', async ({ auth, body }) => {
    const sets = [];
    const vals = [];
    const add = (column, value) => {
      sets.push(`${column} = ?`);
      vals.push(value);
    };
    if (body.theme !== undefined) {
      if (!THEMES.includes(body.theme)) throw new HttpError(400, 'VALIDATION_ERROR', 'theme must be system, light or dark');
      add('theme', body.theme);
    }
    if (body.language !== undefined) {
      if (!LANGUAGES.includes(body.language)) throw new HttpError(400, 'VALIDATION_ERROR', 'language must be fa or en');
      add('language', body.language);
    }
    if (body.fontScale !== undefined) {
      const f = Number(body.fontScale);
      if (!Number.isFinite(f) || f < 0.8 || f > 1.5) {
        throw new HttpError(400, 'VALIDATION_ERROR', 'fontScale must be between 0.8 and 1.5');
      }
      add('font_scale', f);
    }
    if (body.chatColor !== undefined) {
      add('chat_color', requireString(body.chatColor, 'chatColor', { min: 1, max: 24 }));
    }
    if (body.lastSeenPrivacy !== undefined) {
      if (!LAST_SEEN_PRIVACY.includes(body.lastSeenPrivacy)) {
        throw new HttpError(400, 'VALIDATION_ERROR', 'lastSeenPrivacy must be everyone, contacts or nobody');
      }
      add('last_seen_privacy', body.lastSeenPrivacy);
    }
    for (const [key, column] of [
      ['readReceipts', 'read_receipts'],
      ['notificationPreview', 'notification_preview'],
      ['autoDownloadMedia', 'auto_download_media'],
    ]) {
      if (body[key] !== undefined) {
        if (typeof body[key] !== 'boolean') throw new HttpError(400, 'VALIDATION_ERROR', `${key} must be a boolean`);
        add(column, body[key] ? 1 : 0);
      }
    }
    getSettings(db, auth.userId);
    if (sets.length) {
      vals.push(auth.userId);
      db.prepare(`UPDATE user_settings SET ${sets.join(', ')} WHERE user_id = ?`).run(...vals);
    }
    return { settings: formatSettings(getSettings(db, auth.userId)) };
  });

  router.get('/me/devices', async ({ auth }) => {
    const rows = db
      .prepare(
        `SELECT * FROM sessions WHERE user_id = ? AND revoked_at IS NULL AND expires_at > ? ORDER BY last_seen_at DESC`,
      )
      .all(auth.userId, now());
    return {
      devices: rows.map((s) => ({
        id: s.id,
        deviceId: s.device_id,
        name: s.device_name,
        platform: s.platform,
        createdAt: s.created_at,
        lastSeenAt: s.last_seen_at,
        current: s.id === auth.sessionId,
      })),
    };
  });

  router.get('/me/devices/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM user_devices WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'DEVICE_NOT_FOUND', 'Device not found');
    return {
      device: {
        id: row.id,
        name: row.name,
        platform: row.platform,
        lastSeenAt: row.last_seen_at,
        createdAt: row.created_at,
        hasKeys: !!row.identity_key,
      },
    };
  });

  router.patch('/me/devices/:id', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM user_devices WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'DEVICE_NOT_FOUND', 'Device not found');
    const sets = [];
    const vals = [];
    if (body.name !== undefined) {
      sets.push('name = ?');
      vals.push(requireString(body.name, 'name', { min: 1, max: 80 }));
    }
    if (body.pushToken !== undefined) {
      sets.push('push_token = ?');
      vals.push(body.pushToken === null ? null : requireString(body.pushToken, 'pushToken', { min: 1, max: 2048 }));
    }
    if (sets.length) {
      vals.push(params.id, auth.userId);
      db.prepare(`UPDATE user_devices SET ${sets.join(', ')} WHERE id = ? AND user_id = ?`).run(...vals);
    }
    return { ok: true };
  });

  router.put('/me/devices/:id/keys', async ({ auth, params, body }) => {
    const row = db.prepare('SELECT * FROM user_devices WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!row) throw new HttpError(404, 'DEVICE_NOT_FOUND', 'Device not found');
    const identityKey = requireString(body.identityKey, 'identityKey', { min: 16, max: 4096 });
    const signedPrekey = requireString(body.signedPrekey, 'signedPrekey', { min: 16, max: 4096 });
    const prekeySignature = requireString(body.prekeySignature, 'prekeySignature', { min: 16, max: 4096 });
    if (!Array.isArray(body.oneTimeKeys) || body.oneTimeKeys.length > 200) {
      throw new HttpError(400, 'VALIDATION_ERROR', 'oneTimeKeys must be an array of at most 200 items');
    }
    const oneTimeKeys = body.oneTimeKeys.map((key, index) => requireString(key, `oneTimeKeys[${index}]`, { min: 16, max: 4096 }));
    db.prepare(
      `UPDATE user_devices SET identity_key = ?, signed_prekey = ?, prekey_signature = ?, one_time_keys = ?, last_seen_at = ?
       WHERE id = ? AND user_id = ?`,
    ).run(identityKey, signedPrekey, prekeySignature, JSON.stringify(oneTimeKeys), now(), params.id, auth.userId);
    return { ok: true };
  });

  router.delete('/me/devices/:id', async ({ auth, params }) => {
    const session = db.prepare('SELECT * FROM sessions WHERE id = ? AND user_id = ?').get(params.id, auth.userId);
    if (!session) throw new HttpError(404, 'DEVICE_NOT_FOUND', 'Session not found');
    db.prepare('UPDATE sessions SET revoked_at = ? WHERE id = ?').run(now(), session.id);
    const remaining = db
      .prepare('SELECT COUNT(*) AS c FROM sessions WHERE device_id = ? AND user_id = ? AND revoked_at IS NULL AND expires_at > ?')
      .get(session.device_id, auth.userId, now());
    if (!remaining.c) {
      db.prepare('DELETE FROM user_devices WHERE id = ? AND user_id = ?').run(session.device_id, auth.userId);
    }
    return { ok: true, loggedOut: session.id === auth.sessionId };
  });

  router.post('/me/logout-others', async ({ auth }) => {
    const result = db
      .prepare('UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND id != ? AND revoked_at IS NULL')
      .run(now(), auth.userId, auth.sessionId);
    return { ok: true, revoked: Number(result.changes) };
  });

  router.get('/users/search', async ({ auth, query }) => {
    const q = requireString(query.q ?? '', 'q', { min: 1, max: 64 });
    const pattern = likePattern(q);
    const rows = db
      .prepare(
        `SELECT * FROM users WHERE deleted_at IS NULL AND id != ?
         AND (username LIKE ? ESCAPE '\\' OR display_name LIKE ? ESCAPE '\\')
         ORDER BY username ASC LIMIT 20`,
      )
      .all(auth.userId, pattern, pattern);
    return { users: rows.map((r) => ({ ...publicUser(r), online: hub.isOnline(r.id) })) };
  });

  router.get('/users/:id', async ({ auth, params }) => {
    const row = requireUserRow(db, params.id);
    const presence = lastSeenFor(db, row.id, auth.userId, hub);
    const blockedByMe = !!db
      .prepare('SELECT 1 AS x FROM blocks WHERE blocker_id = ? AND blocked_id = ?')
      .get(auth.userId, row.id);
    const isContact = !!db
      .prepare('SELECT 1 AS x FROM contacts WHERE user_id = ? AND contact_id = ?')
      .get(auth.userId, row.id);
    return {
      user: publicUser(row),
      online: presence.online,
      lastSeenAt: presence.lastSeenAt,
      blockedByMe,
      isContact,
      sharedConversation: shareConversation(db, auth.userId, row.id),
    };
  });

  router.get('/users/:id/keys', async ({ auth, params }) => {
    requireUserRow(db, params.id);
    if (params.id !== auth.userId && !shareConversation(db, auth.userId, params.id)) {
      throw new HttpError(403, 'FORBIDDEN', 'You can only read keys of users you share a conversation with');
    }
    const rows = db
      .prepare('SELECT * FROM user_devices WHERE user_id = ? AND identity_key IS NOT NULL ORDER BY last_seen_at DESC')
      .all(params.id);
    return {
      devices: rows.map((d) => ({
        deviceId: d.id,
        identityKey: d.identity_key,
        signedPrekey: d.signed_prekey,
        prekeySignature: d.prekey_signature,
        oneTimeKeys: parseJsonField(d.one_time_keys) || [],
        updatedAt: d.last_seen_at,
      })),
    };
  });

  router.post('/contacts', async ({ auth, body }) => {
    const userId = requireString(body.userId, 'userId', { min: 1, max: 64 });
    requireUserRow(db, userId);
    if (userId === auth.userId) throw new HttpError(400, 'VALIDATION_ERROR', 'You cannot add yourself as a contact');
    const alias = body.alias === undefined ? '' : requireString(body.alias, 'alias', { min: 0, max: 64 });
    db.prepare('INSERT INTO contacts (user_id, contact_id, alias, created_at) VALUES (?, ?, ?, ?) ON CONFLICT(user_id, contact_id) DO UPDATE SET alias = excluded.alias').run(
      auth.userId,
      userId,
      alias,
      now(),
    );
    return { status: 201, body: { ok: true } };
  });

  router.get('/contacts', async ({ auth }) => {
    const rows = db
      .prepare(
        `SELECT u.*, c.alias FROM contacts c JOIN users u ON u.id = c.contact_id
         WHERE c.user_id = ? AND u.deleted_at IS NULL ORDER BY u.display_name COLLATE NOCASE ASC`,
      )
      .all(auth.userId);
    return {
      contacts: rows.map((r) => ({ ...publicUser(r), alias: r.alias || '', online: hub.isOnline(r.id) })),
    };
  });

  router.delete('/contacts/:userId', async ({ auth, params }) => {
    db.prepare('DELETE FROM contacts WHERE user_id = ? AND contact_id = ?').run(auth.userId, params.userId);
    return { ok: true };
  });

  router.post('/blocks', async ({ auth, body }) => {
    const userId = requireString(body.userId, 'userId', { min: 1, max: 64 });
    requireUserRow(db, userId);
    if (userId === auth.userId) throw new HttpError(400, 'VALIDATION_ERROR', 'You cannot block yourself');
    db.prepare('INSERT OR IGNORE INTO blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)').run(
      auth.userId,
      userId,
      now(),
    );
    return { ok: true };
  });

  router.get('/blocks', async ({ auth }) => {
    const rows = db
      .prepare(
        `SELECT u.* FROM blocks b JOIN users u ON u.id = b.blocked_id WHERE b.blocker_id = ? ORDER BY b.created_at DESC`,
      )
      .all(auth.userId);
    return { blocked: rows.map((r) => publicUser(r)) };
  });

  router.delete('/blocks/:userId', async ({ auth, params }) => {
    db.prepare('DELETE FROM blocks WHERE blocker_id = ? AND blocked_id = ?').run(auth.userId, params.userId);
    return { ok: true };
  });

  router.post('/reports', async ({ auth, body }) => {
    const targetType = requireString(body.targetType, 'targetType', { min: 1, max: 32 });
    const allowed = ['user', 'message', 'conversation', 'channel', 'group'];
    if (!allowed.includes(targetType)) throw new HttpError(400, 'VALIDATION_ERROR', 'targetType is not supported');
    const targetId = requireString(body.targetId, 'targetId', { min: 1, max: 64 });
    const reason = requireString(body.reason, 'reason', { min: 1, max: 64 });
    const details = body.details === undefined ? '' : requireString(body.details, 'details', { min: 0, max: 1000 });

    const table = { user: 'users', message: 'messages', conversation: 'conversations', channel: 'conversations', group: 'conversations' }[targetType];
    const target = db.prepare(`SELECT 1 AS x FROM ${table} WHERE id = ?`).get(targetId);
    if (!target) throw new HttpError(404, 'TARGET_NOT_FOUND', 'Reported item was not found');

    const id = newId('rep_');
    db.prepare(
      'INSERT INTO reports (id, reporter_id, target_type, target_id, reason, details, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    ).run(id, auth.userId, targetType, targetId, reason, details, now());
    return { status: 201, body: { report: { id, status: 'open', createdAt: now() } } };
  });

  router.get('/me/reports', async ({ auth }) => {
    const rows = db.prepare('SELECT * FROM reports WHERE reporter_id = ? ORDER BY created_at DESC LIMIT 100').all(auth.userId);
    return {
      reports: rows.map((r) => ({
        id: r.id,
        targetType: r.target_type,
        targetId: r.target_id,
        reason: r.reason,
        details: r.details,
        status: r.status,
        createdAt: r.created_at,
      })),
    };
  });

  router.get('/me/export', async ({ auth }) => {
    const user = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    const settings = getSettings(db, auth.userId);
    const memberships = db
      .prepare('SELECT * FROM conversation_members WHERE user_id = ?')
      .all(auth.userId);
    const conversations = memberships.map((m) => {
      const conv = db.prepare('SELECT * FROM conversations WHERE id = ?').get(m.conversation_id);
      return { ...conv, membership: m };
    });
    const messages = db.prepare('SELECT * FROM messages WHERE sender_id = ? ORDER BY created_at ASC').all(auth.userId);
    const attachments = db.prepare('SELECT * FROM attachments WHERE owner_id = ?').all(auth.userId);
    const contacts = db.prepare('SELECT * FROM contacts WHERE user_id = ?').all(auth.userId);
    const reports = db.prepare('SELECT * FROM reports WHERE reporter_id = ?').all(auth.userId);
    return {
      exportedAt: now(),
      account: selfUser(user),
      settings: formatSettings(settings),
      conversations,
      messages,
      attachments: attachments.map(formatAttachment),
      contacts,
      reports,
      note: 'Encrypted message bodies are exported as stored ciphertext. Private keys stay on your devices and are never stored on the server.',
    };
  });

  router.delete('/me', async ({ auth, body }) => {
    const password = requireString(body.password, 'password', { max: 128, trim: false });
    const user = db.prepare('SELECT * FROM users WHERE id = ? AND deleted_at IS NULL').get(auth.userId);
    if (!user || !verifyPassword(password, user.password_salt, user.password_hash)) {
      throw new HttpError(401, 'INVALID_CREDENTIALS', 'Password is incorrect');
    }
    const t = now();
    const suffix = auth.userId.replace(/[^a-z0-9]/gi, '').slice(-10);
    db.prepare(
      `UPDATE users SET deleted_at = ?, email = ?, username = ?, display_name = 'Deleted user', bio = '', avatar_url = NULL
       WHERE id = ?`,
    ).run(t, `deleted.${suffix}@invalid.local`, `deleted_${suffix}`, auth.userId);
    db.prepare('UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL').run(t, auth.userId);
    db.prepare('DELETE FROM user_devices WHERE user_id = ?').run(auth.userId);
    db.prepare('DELETE FROM email_codes WHERE email = ?').run(user.email);
    return { ok: true, deleted: true };
  });
}
