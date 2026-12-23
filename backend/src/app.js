import http from 'node:http';
import fs from 'node:fs';
import { loadConfig } from './config.js';
import { openDatabase } from './db.js';
import { Router, readJson, sendJson, sendError } from './http.js';
import { HttpError, RateLimiter, verifyToken, now } from './util.js';
import { sendEmail } from './email.js';
import { createSvixClient } from './webhooks.js';
import { RealtimeHub } from './realtime.js';
import { registerAuthRoutes } from './routes/auth.js';
import { registerUserRoutes } from './routes/users.js';
import { registerMessagingRoutes } from './routes/messaging.js';
import { registerGroupRoutes } from './routes/groups.js';
import { registerChannelRoutes } from './routes/channels.js';
import { registerFileRoutes } from './routes/files.js';
import { registerCallRoutes } from './routes/calls.js';
import { registerFeatureRoutes, ensureFeatures } from './features.js';

export const VERSION = '0.1.0';

export function runMaintenance(services) {
  const { db, config } = services;
  const t = now();
  const cutoff = t - config.queueRetentionDays * 86400 * 1000;
  db.prepare("DELETE FROM delivery_queue WHERE status = 'pending' AND created_at < ?").run(cutoff);
  db.prepare('DELETE FROM email_codes WHERE expires_at < ?').run(t - 86400 * 1000);
  db.prepare("UPDATE calls SET status = 'missed', ended_at = ? WHERE status = 'ringing' AND created_at < ?").run(
    t,
    t - 120000,
  );
  db.prepare('DELETE FROM sessions WHERE revoked_at IS NOT NULL AND expires_at < ?').run(t - 7 * 86400 * 1000);
  db.prepare('DELETE FROM stories WHERE expires_at < ?').run(t - 86400 * 1000);
  try {
    const expired = db.prepare('SELECT storage_key, id FROM attachments WHERE created_at < ?').all(t - 90 * 86400 * 1000);
    // Attachments older than 90 days are not auto-deleted by default. Retention only affects the delivery queue.
    void expired;
  } catch {
    /* ignore */
  }
}

export function createApp(overrides = {}) {
  const config = loadConfig(overrides);
  fs.mkdirSync(config.uploadDir, { recursive: true });
  const db = openDatabase(config.dbPath, config.migrationsDir);
  ensureFeatures(db);
  const services = {
    db,
    config,
    hub: null,
    email: sendEmail,
    svix: createSvixClient(config.svixApiKey),
    authLimiter: new RateLimiter(config.rateWindowMs),
    apiLimiter: new RateLimiter(config.rateWindowMs),
    channelPostLimiter: new RateLimiter(60000),
  };
  const hub = new RealtimeHub(services);
  services.hub = hub;

  const router = new Router('/api/v1');
  registerAuthRoutes(router, services);
  registerUserRoutes(router, services);
  registerMessagingRoutes(router, services);
  registerGroupRoutes(router, services);
  registerChannelRoutes(router, services);
  registerFileRoutes(router, services);
  registerCallRoutes(router, services);
  registerFeatureRoutes(router, services);

  const server = http.createServer(async (req, res) => {
    res.setHeader('access-control-allow-origin', '*');
    res.setHeader('access-control-allow-methods', 'GET,POST,PUT,PATCH,DELETE,OPTIONS');
    res.setHeader('access-control-allow-headers', 'authorization,content-type,x-file-name,x-file-mime,x-encrypted');
    res.setHeader('x-content-type-options', 'nosniff');
    if (req.method === 'OPTIONS') {
      res.writeHead(204);
      res.end();
      return;
    }
    try {
      const url = new URL(req.url, 'http://localhost');
      const pathname = url.pathname;

      if (pathname === '/health' && req.method === 'GET') {
        sendJson(res, 200, { ok: true, name: 'NOVA Messenger', version: VERSION, time: now() });
        return;
      }
      if (pathname === '/api/v1/info' && req.method === 'GET') {
        sendJson(res, 200, {
          name: 'NOVA Messenger',
          version: VERSION,
          features: {
            privateChat: true,
            e2eePrivate: true,
            groups: true,
            channels: true,
            offlineQueue: true,
            files: true,
            callsSignaling: true,
            stories: true,
            polls: true,
            folders: true,
            stickers: true,
            gifs: true,
            customStatus: true,
            novaId: true,
            officialBot: true,
            push: 'token-registration-only',
          },
        });
        return;
      }

      const { route, params, pathMatched } = router.match(req.method, pathname);
      if (!route) {
        sendJson(res, pathMatched ? 405 : 404, {
          error: {
            code: pathMatched ? 'METHOD_NOT_ALLOWED' : 'NOT_FOUND',
            message: pathMatched ? 'Method is not allowed for this route' : 'Route not found',
          },
        });
        return;
      }

      const ip = req.socket.remoteAddress || 'unknown';
      const ctx = {
        req,
        res,
        params,
        query: Object.fromEntries(url.searchParams),
        ip,
        services,
      };

      if (route.opts.auth !== false) {
        const header = req.headers.authorization || '';
        const token = header.startsWith('Bearer ') ? header.slice(7) : '';
        const payload = verifyToken(token, config.jwtSecret);
        if (!payload || !payload.sub || !payload.sid) {
          throw new HttpError(401, 'UNAUTHORIZED', 'Authentication required');
        }
        const session = db.prepare('SELECT * FROM sessions WHERE id = ? AND user_id = ?').get(payload.sid, payload.sub);
        if (!session || session.revoked_at || session.expires_at <= now()) {
          throw new HttpError(401, 'UNAUTHORIZED', 'Session is invalid or expired');
        }
        const rate = services.apiLimiter.consume(`user:${payload.sub}`, config.rateApiMax);
        if (!rate.allowed) throw new HttpError(429, 'RATE_LIMITED', 'Too many requests. Try again later.');
        ctx.auth = { userId: payload.sub, sessionId: payload.sid, deviceId: session.device_id };
      }

      if (!route.opts.raw) {
        ctx.body = await readJson(req, route.opts.maxBytes || 1024 * 1024);
      }
      const result = await route.handler(ctx);
      if (res.headersSent || res.writableEnded) return;
      if (result && typeof result === 'object' && typeof result.status === 'number' && 'body' in result) {
        sendJson(res, result.status, result.body);
      } else {
        sendJson(res, 200, result ?? { ok: true });
      }
    } catch (error) {
      if (!res.headersSent) {
        sendError(res, error);
      } else {
        try {
          res.end();
        } catch {
          /* ignore */
        }
      }
    }
  });

  hub.attach(server);

  let maintenanceTimer = null;
  return {
    server,
    db,
    config,
    services,
    hub,
    start() {
      return new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(config.port, config.host, () => {
          maintenanceTimer = setInterval(() => {
            try {
              runMaintenance(services);
            } catch (error) {
              console.error('[maintenance]', error.message);
            }
          }, 6 * 3600 * 1000);
          maintenanceTimer.unref();
          resolve({ port: server.address().port, host: config.host });
        });
      });
    },
    async close() {
      if (maintenanceTimer) clearInterval(maintenanceTimer);
      await hub.close();
      await new Promise((resolve) => {
        server.close(() => resolve());
        if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
      });
      try {
        db.close();
      } catch {
        /* already closed */
      }
    },
  };
}
