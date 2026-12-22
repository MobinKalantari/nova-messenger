import { WebSocketServer } from 'ws';
import { verifyToken, now } from './util.js';
import { getMembership, formatMessage, publicUser } from './shared.js';
import { markDelivered, markRead } from './routes/messaging.js';
import { expireStaleCalls, formatCall } from './routes/calls.js';

export class RealtimeHub {
  constructor(services) {
    this.services = services;
    this.connections = new Map(); // userId -> Set<WebSocket>
    this.wss = null;
    this.heartbeat = null;
  }

  isOnline(userId) {
    const set = this.connections.get(userId);
    return !!set && set.size > 0;
  }

  attach(server) {
    this.wss = new WebSocketServer({ noServer: true, maxPayload: 256 * 1024 });
    server.on('upgrade', (req, socket, head) => {
      try {
        const url = new URL(req.url, 'http://localhost');
        if (url.pathname !== '/ws') {
          socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
          socket.destroy();
          return;
        }
        const token = url.searchParams.get('token') || '';
        const payload = verifyToken(token, this.services.config.jwtSecret);
        if (!payload || !payload.sub || !payload.sid) {
          socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
          socket.destroy();
          return;
        }
        const session = this.services.db
          .prepare('SELECT * FROM sessions WHERE id = ? AND user_id = ?')
          .get(payload.sid, payload.sub);
        if (!session || session.revoked_at || session.expires_at <= now()) {
          socket.write('HTTP/1.1 401 Unauthorized\r\n\r\n');
          socket.destroy();
          return;
        }
        this.wss.handleUpgrade(req, socket, head, (ws) => this.onConnection(ws, payload.sub, session));
      } catch {
        socket.destroy();
      }
    });

    this.heartbeat = setInterval(() => {
      if (!this.wss) return;
      try {
        expireStaleCalls(this.services);
      } catch {
        /* ignore */
      }
      for (const ws of this.wss.clients) {
        if (ws.isAlive === false) {
          ws.terminate();
          continue;
        }
        ws.isAlive = false;
        try {
          ws.ping();
        } catch {
          /* ignore */
        }
      }
    }, 30000);
    this.heartbeat.unref();
  }

  onConnection(ws, userId, session) {
    const { db } = this.services;
    ws.userId = userId;
    ws.isAlive = true;
    ws.on('pong', () => {
      ws.isAlive = true;
    });

    let set = this.connections.get(userId);
    const wasOffline = !set || set.size === 0;
    if (!set) {
      set = new Set();
      this.connections.set(userId, set);
    }
    set.add(ws);

    const t = now();
    db.prepare('UPDATE sessions SET last_seen_at = ? WHERE id = ?').run(t, session.id);
    if (session.device_id) {
      db.prepare('UPDATE user_devices SET last_seen_at = ? WHERE id = ? AND user_id = ?').run(t, session.device_id, userId);
    }

    this.send(ws, { type: 'ready', userId, serverTime: t });

    if (wasOffline) {
      for (const peerId of this.peerIds(db, userId)) {
        this.sendToUser(peerId, { type: 'presence.updated', userId, online: true, lastSeenAt: null });
      }
    }

    // Deliver queued messages (offline queue) and mark them delivered after client ack.
    const pending = db
      .prepare(
        `SELECT q.message_id, q.created_at AS queued_at FROM delivery_queue q
         JOIN messages m ON m.id = q.message_id
         WHERE q.recipient_id = ? AND q.status = 'pending'
         ORDER BY q.created_at ASC LIMIT 200`,
      )
      .all(userId);
    for (const item of pending) {
      const row = db.prepare('SELECT * FROM messages WHERE id = ?').get(item.message_id);
      if (!row) continue;
      this.send(ws, {
        type: 'message.new',
        conversationId: row.conversation_id,
        message: formatMessage(db, row, userId),
        queued: true,
      });
    }
    if (pending.length) {
      this.send(ws, { type: 'queue.sync', pendingMessageIds: pending.map((p) => p.message_id) });
    }

    // Replay live call state after a reconnect: a ringing call for the callee and an accepted call for the caller.
    // Without this, events sent while the socket was down are lost and the call stays stuck.
    const ringTimeout = this.services.config.callRingTimeoutMs || 45000;
    const ringing = db
      .prepare("SELECT * FROM calls WHERE callee_id = ? AND status = 'ringing' AND created_at > ? ORDER BY created_at DESC")
      .all(userId, now() - ringTimeout);
    for (const row of ringing) {
      const caller = db.prepare('SELECT * FROM users WHERE id = ?').get(row.caller_id);
      if (caller) this.send(ws, { type: 'call.incoming', call: formatCall(row), caller: publicUser(caller) });
    }
    const accepted = db
      .prepare("SELECT * FROM calls WHERE caller_id = ? AND status = 'accepted' AND ended_at IS NULL AND answered_at > ? ORDER BY answered_at DESC")
      .all(userId, now() - 10 * 60 * 1000);
    for (const row of accepted) {
      this.send(ws, { type: 'call.accepted', call: formatCall(row) });
    }

    ws.on('message', (data) => {
      try {
        this.handleEvent(ws, userId, data);
      } catch (error) {
        console.error('[ws] event error:', error.message);
      }
    });
    ws.on('close', () => this.onClose(ws, userId, session));
    ws.on('error', () => {
      try {
        ws.terminate();
      } catch {
        /* ignore */
      }
    });
  }

  onClose(ws, userId) {
    const { db } = this.services;
    const set = this.connections.get(userId);
    if (!set) return;
    set.delete(ws);
    if (set.size === 0) {
      this.connections.delete(userId);
      const t = now();
      db.prepare('UPDATE sessions SET last_seen_at = ? WHERE user_id = ? AND revoked_at IS NULL').run(t, userId);
      for (const peerId of this.peerIds(db, userId)) {
        this.sendToUser(peerId, { type: 'presence.updated', userId, online: false, lastSeenAt: t });
      }
    }
  }

  peerIds(db, userId) {
    return db
      .prepare(
        `SELECT DISTINCT other.user_id FROM conversation_members mine
         JOIN conversation_members other ON other.conversation_id = mine.conversation_id
         WHERE mine.user_id = ? AND other.user_id != ?`,
      )
      .all(userId, userId)
      .map((r) => r.user_id);
  }

  handleEvent(ws, userId, raw) {
    const { db } = this.services;
    let msg;
    try {
      msg = JSON.parse(raw.toString());
    } catch {
      return;
    }
    if (!msg || typeof msg.type !== 'string') return;

    switch (msg.type) {
      case 'ping':
        this.send(ws, { type: 'pong', t: now() });
        break;
      case 'delivered':
        markDelivered(this.services, userId, Array.isArray(msg.messageIds) ? msg.messageIds : []);
        break;
      case 'read': {
        const conversationId = typeof msg.conversationId === 'string' ? msg.conversationId : '';
        const messageId = typeof msg.messageId === 'string' ? msg.messageId : null;
        try {
          markRead(this.services, userId, conversationId, messageId);
        } catch {
          /* ignore invalid read events */
        }
        break;
      }
      case 'typing': {
        const conversationId = typeof msg.conversationId === 'string' ? msg.conversationId : '';
        if (!getMembership(db, conversationId, userId)) break;
        this.broadcastToConversation(
          conversationId,
          { type: 'typing', conversationId, userId, isTyping: msg.isTyping !== false },
          userId,
        );
        break;
      }
      case 'call.signal': {
        const callId = typeof msg.callId === 'string' ? msg.callId : '';
        const toUserId = typeof msg.toUserId === 'string' ? msg.toUserId : '';
        if (!callId || !toUserId || toUserId === userId) break;
        const call = db.prepare('SELECT * FROM calls WHERE id = ?').get(callId);
        if (!call) break;
        if (['ended', 'declined', 'canceled', 'missed', 'failed'].includes(call.status)) break;
        const participants = [call.caller_id, call.callee_id];
        if (!participants.includes(userId) || !participants.includes(toUserId)) break;
        const data = msg.data && typeof msg.data === 'object' ? msg.data : null;
        if (!data) break;
        this.sendToUser(toUserId, { type: 'call.signal', callId, fromUserId: userId, data });
        break;
      }
      default:
        break;
    }
  }

  send(ws, event) {
    if (!ws || ws.readyState !== 1) return false;
    try {
      ws.send(JSON.stringify(event));
      return true;
    } catch {
      return false;
    }
  }

  sendToUser(userId, event) {
    const set = this.connections.get(userId);
    if (!set) return 0;
    let sent = 0;
    for (const ws of set) {
      if (this.send(ws, event)) sent += 1;
    }
    return sent;
  }

  broadcastToConversation(conversationId, event, excludeUserId) {
    const { db } = this.services;
    const rows = db
      .prepare('SELECT user_id FROM conversation_members WHERE conversation_id = ?')
      .all(conversationId);
    for (const row of rows) {
      if (row.user_id === excludeUserId) continue;
      this.sendToUser(row.user_id, event);
    }
  }

  async close() {
    if (this.heartbeat) clearInterval(this.heartbeat);
    if (!this.wss) return;
    for (const ws of this.wss.clients) {
      try {
        ws.terminate();
      } catch {
        /* ignore */
      }
    }
    await new Promise((resolve) => this.wss.close(() => resolve()));
    this.wss = null;
  }
}
