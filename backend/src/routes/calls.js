import { HttpError, now, newId, requireString } from '../util.js';
import { requireUserRow, isBlockedEither, publicUser } from '../shared.js';

export function formatCall(row) {
  return {
    id: row.id,
    conversationId: row.conversation_id,
    callerId: row.caller_id,
    calleeId: row.callee_id,
    type: row.type,
    status: row.status,
    createdAt: row.created_at,
    answeredAt: row.answered_at,
    endedAt: row.ended_at,
  };
}

const TERMINAL = new Set(['ended', 'declined', 'canceled', 'missed', 'failed']);

// Ringing calls that nobody answered become missed. Runs from the realtime heartbeat.
export function expireStaleCalls(services) {
  const { db, hub, config } = services;
  const t = now();
  const cutoff = t - (config.callRingTimeoutMs || 45000);
  const stale = db
    .prepare("SELECT * FROM calls WHERE status = 'ringing' AND created_at < ?")
    .all(cutoff);
  for (const row of stale) {
    db.prepare("UPDATE calls SET status = 'missed', ended_at = ? WHERE id = ? AND status = 'ringing'").run(t, row.id);
    const call = formatCall(db.prepare('SELECT * FROM calls WHERE id = ?').get(row.id));
    hub.sendToUser(row.caller_id, { type: 'call.ended', call, reason: 'missed' });
    hub.sendToUser(row.callee_id, { type: 'call.ended', call, reason: 'missed' });
  }
  // Accepted calls left open after both peers vanished must not stay active forever.
  const abandoned = db
    .prepare("SELECT * FROM calls WHERE status = 'accepted' AND answered_at IS NOT NULL AND answered_at < ?")
    .all(t - 6 * 3600 * 1000);
  for (const row of abandoned) {
    if (hub.isOnline(row.caller_id) || hub.isOnline(row.callee_id)) continue;
    db.prepare("UPDATE calls SET status = 'ended', ended_at = ? WHERE id = ?").run(t, row.id);
  }
}

export function registerCallRoutes(router, services) {
  const { db, hub, config } = services;

  router.post('/calls', async ({ auth, body }) => {
    const calleeId = requireString(body.calleeId, 'calleeId', { min: 1, max: 64 });
    const type = body.type === 'video' ? 'video' : body.type === 'audio' ? 'audio' : null;
    if (!type) throw new HttpError(400, 'VALIDATION_ERROR', 'type must be audio or video');
    const callee = requireUserRow(db, calleeId);
    if (callee.id === auth.userId) throw new HttpError(400, 'VALIDATION_ERROR', 'You cannot call yourself');
    if (isBlockedEither(db, auth.userId, callee.id)) {
      throw new HttpError(403, 'BLOCKED', 'Calling is not available between these users');
    }
    const activeCutoff = now() - Math.max(120000, config.callRingTimeoutMs || 45000);
    const busy = db
      .prepare(
        `SELECT id FROM calls WHERE status IN ('ringing', 'accepted') AND created_at > ?
         AND (caller_id = ? OR callee_id = ? OR caller_id = ? OR callee_id = ?) LIMIT 1`,
      )
      .get(activeCutoff, auth.userId, auth.userId, callee.id, callee.id);
    if (busy) throw new HttpError(409, 'CALL_IN_PROGRESS', 'One of the users is already in another call');
    const caller = db.prepare('SELECT * FROM users WHERE id = ?').get(auth.userId);
    const id = newId('cal_');
    db.prepare(
      `INSERT INTO calls (id, conversation_id, caller_id, callee_id, type, status, created_at) VALUES (?, ?, ?, ?, ?, 'ringing', ?)`,
    ).run(id, '', auth.userId, calleeId, type, now());
    const row = db.prepare('SELECT * FROM calls WHERE id = ?').get(id);
    const call = formatCall(row);
    hub.sendToUser(calleeId, { type: 'call.incoming', call, caller: publicUser(caller) });
    return { status: 201, body: { call } };
  });

  function requireCallParticipant(id, userId) {
    const row = db.prepare('SELECT * FROM calls WHERE id = ?').get(id);
    if (!row) throw new HttpError(404, 'CALL_NOT_FOUND', 'Call not found');
    if (row.caller_id !== userId && row.callee_id !== userId) {
      throw new HttpError(403, 'FORBIDDEN', 'You are not part of this call');
    }
    return row;
  }

  router.post('/calls/:id/accept', async ({ auth, params }) => {
    const row = requireCallParticipant(params.id, auth.userId);
    if (row.callee_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'Only the callee can accept the call');
    if (row.status !== 'ringing') throw new HttpError(409, 'INVALID_CALL_STATE', 'Call is no longer ringing');
    const t = now();
    db.prepare("UPDATE calls SET status = 'accepted', answered_at = ? WHERE id = ?").run(t, row.id);
    const call = formatCall(db.prepare('SELECT * FROM calls WHERE id = ?').get(row.id));
    hub.sendToUser(row.caller_id, { type: 'call.accepted', call });
    return { call };
  });

  router.post('/calls/:id/decline', async ({ auth, params }) => {
    const row = requireCallParticipant(params.id, auth.userId);
    if (row.callee_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'Only the callee can decline the call');
    if (row.status !== 'ringing') throw new HttpError(409, 'INVALID_CALL_STATE', 'Call is no longer ringing');
    const t = now();
    db.prepare("UPDATE calls SET status = 'declined', ended_at = ? WHERE id = ?").run(t, row.id);
    const call = formatCall(db.prepare('SELECT * FROM calls WHERE id = ?').get(row.id));
    hub.sendToUser(row.caller_id, { type: 'call.ended', call, reason: 'declined' });
    return { call };
  });

  router.post('/calls/:id/cancel', async ({ auth, params }) => {
    const row = requireCallParticipant(params.id, auth.userId);
    if (row.caller_id !== auth.userId) throw new HttpError(403, 'FORBIDDEN', 'Only the caller can cancel the call');
    if (row.status !== 'ringing') throw new HttpError(409, 'INVALID_CALL_STATE', 'Call is no longer ringing');
    const t = now();
    db.prepare("UPDATE calls SET status = 'canceled', ended_at = ? WHERE id = ?").run(t, row.id);
    const call = formatCall(db.prepare('SELECT * FROM calls WHERE id = ?').get(row.id));
    hub.sendToUser(row.callee_id, { type: 'call.ended', call, reason: 'canceled' });
    return { call };
  });

  router.post('/calls/:id/end', async ({ auth, params }) => {
    const row = requireCallParticipant(params.id, auth.userId);
    if (row.status === 'ended' || row.status === 'declined' || row.status === 'canceled' || row.status === 'missed') {
      return { call: formatCall(row) };
    }
    const t = now();
    db.prepare("UPDATE calls SET status = 'ended', ended_at = ? WHERE id = ?").run(t, row.id);
    const call = formatCall(db.prepare('SELECT * FROM calls WHERE id = ?').get(row.id));
    const otherId = row.caller_id === auth.userId ? row.callee_id : row.caller_id;
    hub.sendToUser(otherId, { type: 'call.ended', call, reason: 'ended' });
    return { call };
  });

  router.get('/calls/history', async ({ auth, query }) => {
    const limit = Math.min(100, Math.max(1, Number.parseInt(query.limit, 10) || 50));
    const rows = db
      .prepare('SELECT * FROM calls WHERE caller_id = ? OR callee_id = ? ORDER BY created_at DESC LIMIT ?')
      .all(auth.userId, auth.userId, limit);
    return {
      calls: rows.map((r) => {
        const peerId = r.caller_id === auth.userId ? r.callee_id : r.caller_id;
        const peer = db.prepare('SELECT * FROM users WHERE id = ?').get(peerId);
        return {
          ...formatCall(r),
          direction: r.caller_id === auth.userId ? 'outgoing' : 'incoming',
          peer: publicUser(peer),
        };
      }),
    };
  });

  router.get('/calls/:id', async ({ auth, params }) => {
    const row = requireCallParticipant(params.id, auth.userId);
    return { call: formatCall(row) };
  });

  router.get('/rtc/config', async () => {
    const iceServers = [];
    const stunUrls = (config.stunUrls || []).filter(Boolean);
    if (stunUrls.length) iceServers.push({ urls: stunUrls });
    if (config.turnUrl) {
      iceServers.push({
        urls: config.turnUrl,
        username: config.turnUsername || '',
        credential: config.turnCredential || '',
      });
    }
    return {
      iceServers,
      turnConfigured: !!config.turnUrl,
      note: 'STUN alone works for many home networks. TURN is required for symmetric NAT and restrictive firewalls.',
    };
  });
}
