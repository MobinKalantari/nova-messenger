import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { HttpError, now, newId, requireString } from '../util.js';
import { requireConversation, getMembership, formatAttachment } from '../shared.js';
import { readBody } from '../http.js';

const MIME_ALLOW = [
  /^image\/(png|jpeg|gif|webp|bmp|heic|heif)$/i,
  /^video\/(mp4|webm|quicktime|x-matroska|3gpp)$/i,
  /^audio\/(mpeg|ogg|mp4|aac|wav|webm|x-m4a)$/i,
  /^application\/(pdf|zip|x-zip-compressed|msword|vnd\.openxmlformats-officedocument\.[a-z.+-]+|vnd\.ms-[a-z0-9.+-]+|octet-stream)$/i,
  /^text\/plain$/i,
];

function sanitizeFileName(raw) {
  let name = raw || '';
  try {
    name = decodeURIComponent(name);
  } catch {
    name = raw;
  }
  name = name.replace(/[\u0000-\u001f\u007f/\\]/g, '_').trim();
  if (!name) name = 'file';
  return name.slice(0, 200);
}

function canAccessAttachment(db, row, userId) {
  if (row.owner_id === userId) return true;
  if (row.conversation_id) {
    const member = getMembership(db, row.conversation_id, userId);
    if (member) return true;
    const conv = db.prepare('SELECT type, is_public FROM conversations WHERE id = ?').get(row.conversation_id);
    if (conv && conv.type === 'channel' && conv.is_public) return true;
  }
  // Library attachments (stickers, GIFs) are uploaded to the owner's library and shared
  // through a message in a conversation. Any member of that conversation may read them.
  const shared = db
    .prepare(
      `SELECT 1 AS x FROM messages m
       JOIN conversation_members cm ON cm.conversation_id = m.conversation_id AND cm.user_id = ?
       WHERE m.attachment_id = ? AND m.deleted_at IS NULL LIMIT 1`,
    )
    .get(userId, row.id);
  if (shared) return true;
  const channel = db
    .prepare(
      `SELECT 1 AS x FROM messages m JOIN conversations c ON c.id = m.conversation_id
       WHERE m.attachment_id = ? AND c.type = 'channel' AND c.is_public AND m.deleted_at IS NULL LIMIT 1`,
    )
    .get(row.id);
  if (channel) return true;
  // Image stories keep their (encrypted) attachment on the author's account; active stories are visible to their audience.
  const story = db.prepare('SELECT 1 AS x FROM stories WHERE attachment_id = ? AND expires_at > ? LIMIT 1').get(row.id, Date.now());
  return !!story;
}

export function registerFileRoutes(router, services) {
  const { db, config } = services;

  router.post(
    '/files/upload',
    async ({ auth, req, query }) => {
      const conversationId = requireString(query.conversationId ?? '', 'conversationId', { min: 1, max: 64 });
      const { conv, member } = (() => {
        const c = requireConversation(db, conversationId);
        const m = getMembership(db, conversationId, auth.userId);
        if (!m) throw new HttpError(403, 'NOT_A_MEMBER', 'You are not a member of this conversation');
        return { conv: c, member: m };
      })();
      if (conv.type === 'channel' && member.role === 'subscriber' && !member.can_media) {
        throw new HttpError(403, 'FORBIDDEN', 'You do not have permission to upload files here');
      }
      if (conv.type === 'group' && member.role === 'member' && !member.can_media) {
        throw new HttpError(403, 'FORBIDDEN', 'You do not have permission to upload files here');
      }

      const encrypted = req.headers['x-encrypted'] === '1';
      const fileName = sanitizeFileName(String(req.headers['x-file-name'] || 'file'));
      let mime = String(req.headers['x-file-mime'] || 'application/octet-stream').toLowerCase().slice(0, 128);
      if (!/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/i.test(mime) && mime !== 'application/octet-stream') {
        mime = 'application/octet-stream';
      }
      if (!encrypted && !MIME_ALLOW.some((re) => re.test(mime))) {
        throw new HttpError(415, 'UNSUPPORTED_MEDIA_TYPE', 'This file type is not allowed');
      }

      const declaredLength = Number(req.headers['content-length'] || 0);
      if (declaredLength > config.maxUploadBytes) {
        throw new HttpError(413, 'PAYLOAD_TOO_LARGE', `File exceeds the ${config.maxUploadBytes} byte limit`);
      }
      const buf = await readBody(req, config.maxUploadBytes);
      if (buf.length === 0) throw new HttpError(400, 'EMPTY_FILE', 'File is empty');
      if (buf.length > config.maxUploadBytes) {
        throw new HttpError(413, 'PAYLOAD_TOO_LARGE', `File exceeds the ${config.maxUploadBytes} byte limit`);
      }

      const id = newId('fle_');
      const storageKey = `${id}.bin`;
      const target = path.join(config.uploadDir, storageKey);
      fs.mkdirSync(config.uploadDir, { recursive: true });
      fs.writeFileSync(target, buf);
      const sha256 = crypto.createHash('sha256').update(buf).digest('hex');
      db.prepare(
        `INSERT INTO attachments (id, owner_id, conversation_id, file_name, mime, size, sha256, storage_key, encrypted, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      ).run(id, auth.userId, conversationId, fileName, mime, buf.length, sha256, storageKey, encrypted ? 1 : 0, now());
      const row = db.prepare('SELECT * FROM attachments WHERE id = ?').get(id);
      return { status: 201, body: { attachment: formatAttachment(row) } };
    },
    { raw: true },
  );

  router.get('/files/:id/meta', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM attachments WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'FILE_NOT_FOUND', 'File not found');
    if (!canAccessAttachment(db, row, auth.userId)) throw new HttpError(403, 'FORBIDDEN', 'You cannot access this file');
    return { attachment: formatAttachment(row) };
  });

  router.get('/files/:id', async ({ auth, params, res }) => {
    const row = db.prepare('SELECT * FROM attachments WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'FILE_NOT_FOUND', 'File not found');
    if (!canAccessAttachment(db, row, auth.userId)) throw new HttpError(403, 'FORBIDDEN', 'You cannot access this file');
    const filePath = path.join(config.uploadDir, row.storage_key);
    if (!fs.existsSync(filePath)) throw new HttpError(410, 'FILE_GONE', 'File is no longer stored on the server');
    const stat = fs.statSync(filePath);
    res.writeHead(200, {
      'content-type': 'application/octet-stream',
      'content-length': stat.size,
      'content-disposition': `attachment; filename*=UTF-8''${encodeURIComponent(row.file_name)}`,
      'cache-control': 'private, no-store',
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
    });
    fs.createReadStream(filePath).pipe(res);
    return undefined;
  });

  router.delete('/files/:id', async ({ auth, params }) => {
    const row = db.prepare('SELECT * FROM attachments WHERE id = ?').get(params.id);
    if (!row) throw new HttpError(404, 'FILE_NOT_FOUND', 'File not found');
    if (row.owner_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'Only the owner can delete this file');
    db.prepare('DELETE FROM attachments WHERE id = ?').run(row.id);
    // A forwarded attachment points at the same stored object. Keep the object until no row uses it.
    const stillUsed = db.prepare('SELECT COUNT(*) AS c FROM attachments WHERE storage_key = ?').get(row.storage_key).c;
    if (!stillUsed) {
      try {
        fs.unlinkSync(path.join(config.uploadDir, row.storage_key));
      } catch {
        /* file may already be removed by retention */
      }
    }
    return { ok: true };
  });
}
