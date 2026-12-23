import crypto from 'node:crypto';
import {
  HttpError,
  newId,
  now,
  requireString,
  validateEmail,
  validateUsername,
  validatePassword,
  hashPassword,
  verifyPassword,
  signToken,
  randomToken,
  sha256Hex,
  generateCode,
  hashCode,
} from '../util.js';
import { selfUser, getSettings, formatSettings } from '../shared.js';
import { sendEmail } from '../email.js';
import { sendWebhook } from '../webhooks.js';
import { newNovaId } from '../features.js';

const CODE_TTL_MS = 15 * 60 * 1000;
const MAX_CODE_ATTEMPTS = 5;

function checkAuthRate(services, ip) {
  const result = services.authLimiter.consume(`auth:${ip}`, services.config.rateAuthMax);
  if (!result.allowed) {
    throw new HttpError(429, 'RATE_LIMITED', 'Too many requests. Try again later.');
  }
}

function safeEqualHex(a, b) {
  const ba = Buffer.from(String(a), 'utf8');
  const bb = Buffer.from(String(b), 'utf8');
  return ba.length === bb.length && crypto.timingSafeEqual(ba, bb);
}

function deviceIdFor(userId, clientDeviceId) {
  if (!clientDeviceId) return newId('dev_');
  const digest = sha256Hex(`device:${userId}:${String(clientDeviceId).slice(0, 128)}`).slice(0, 24);
  return `dev_${digest}`;
}

function createSession(services, userId, device) {
  const { db, config } = services;
  const createdAt = now();
  const sessionId = newId('ses_');
  const refreshToken = randomToken(32);
  const deviceId = deviceIdFor(userId, device?.id);
  const deviceName = (typeof device?.name === 'string' ? device.name.trim() : 'Unknown device').slice(0, 80) || 'Unknown device';
  const platform = (typeof device?.platform === 'string' ? device.platform.trim() : 'unknown').slice(0, 32) || 'unknown';

  db.prepare(
    `INSERT INTO sessions (id, user_id, device_id, device_name, platform, refresh_hash, created_at, last_seen_at, expires_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).run(
    sessionId,
    userId,
    deviceId,
    deviceName,
    platform,
    sha256Hex(refreshToken),
    createdAt,
    createdAt,
    createdAt + config.refreshTtlSeconds * 1000,
  );

  const existingDevice = db.prepare('SELECT id FROM user_devices WHERE id = ? AND user_id = ?').get(deviceId, userId);
  if (existingDevice) {
    db.prepare('UPDATE user_devices SET name = ?, platform = ?, last_seen_at = ? WHERE id = ? AND user_id = ?').run(
      deviceName,
      platform,
      createdAt,
      deviceId,
      userId,
    );
  } else {
    db.prepare(
      'INSERT INTO user_devices (id, user_id, name, platform, last_seen_at, created_at) VALUES (?, ?, ?, ?, ?, ?)',
    ).run(deviceId, userId, deviceName, platform, createdAt, createdAt);
  }

  const accessToken = signToken({ sub: userId, sid: sessionId }, config.jwtSecret, config.accessTtlSeconds);
  return { accessToken, refreshToken, sessionId, deviceId };
}

function issueCode(services, email, purpose) {
  const code = generateCode();
  const codeHash = hashCode(code, services.config.jwtSecret);
  services.db
    .prepare('INSERT INTO email_codes (id, email, purpose, code_hash, expires_at) VALUES (?, ?, ?, ?, ?)')
    .run(newId('code_'), email, purpose, codeHash, now() + CODE_TTL_MS);
  return code;
}

async function deliverCode(services, { email, purpose, code, displayName }) {
  const isReset = purpose === 'reset_password';
  const subject = isReset ? 'NOVA password reset code' : 'Verify your NOVA account';
  const text = isReset
    ? `Your NOVA password reset code is ${code}. It expires in 15 minutes. If you did not request this, ignore this email.`
    : `Welcome to NOVA${displayName ? `, ${displayName}` : ''}! Your verification code is ${code}. It expires in 15 minutes.`;
  await sendEmail(services, { to: email, subject, text });
}

function withDevCode(services, code) {
  return services.config.devCodes ? { devCode: code } : {};
}

export function registerAuthRoutes(router, services) {
  const { db, config } = services;

  router.post(
    '/auth/register',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const email = validateEmail(body.email);
      const username = validateUsername(body.username);
      const password = validatePassword(body.password);
      const displayName =
        body.displayName === undefined || body.displayName === null
          ? username
          : requireString(body.displayName, 'displayName', { min: 1, max: 64 });

      if (db.prepare('SELECT id FROM users WHERE email = ?').get(email)) {
        throw new HttpError(409, 'EMAIL_TAKEN', 'This email is already registered');
      }
      if (db.prepare('SELECT id FROM users WHERE username = ?').get(username)) {
        throw new HttpError(409, 'USERNAME_TAKEN', 'This username is already taken');
      }

      const { hash, salt } = hashPassword(password);
      const id = newId('usr_');
      try {
        db.prepare(
          `INSERT INTO users (id, email, username, password_hash, password_salt, display_name, created_at, nova_id)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        ).run(id, email, username, hash, salt, displayName, now(), newNovaId(db));
        db.prepare('INSERT INTO user_settings (user_id) VALUES (?)').run(id);
      } catch (error) {
        if (String(error.message).includes('UNIQUE')) {
          throw new HttpError(409, 'ACCOUNT_CONFLICT', 'Email or username is already taken');
        }
        throw error;
      }

      let code = null;
      if (config.requireEmailVerification) {
        code = issueCode(services, email, 'verify_email');
        await deliverCode(services, { email, purpose: 'verify_email', code, displayName });
      } else {
        db.prepare('UPDATE users SET email_verified = 1 WHERE id = ?').run(id);
      }
      const user = db.prepare('SELECT * FROM users WHERE id = ?').get(id);
      const created = selfUser(user);
      void sendWebhook(services, {
        eventType: 'user.registered',
        eventId: id,
        payload: { user: created },
      });
      return {
        status: 201,
        body: {
          user: created,
          verificationRequired: config.requireEmailVerification,
          ...(code ? withDevCode(services, code) : {}),
        },
      };
    },
    { auth: false },
  );

  router.post(
    '/auth/verify-email',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const email = validateEmail(body.email);
      const code = requireString(body.code, 'code', { min: 4, max: 10 });
      const row = db
        .prepare(
          `SELECT * FROM email_codes WHERE email = ? AND purpose = 'verify_email' AND used_at IS NULL
           ORDER BY expires_at DESC LIMIT 1`,
        )
        .get(email);
      if (!row || row.expires_at < now() || row.attempts >= MAX_CODE_ATTEMPTS) {
        throw new HttpError(400, 'INVALID_CODE', 'Verification code is invalid or expired');
      }
      if (!safeEqualHex(hashCode(code, config.jwtSecret), row.code_hash)) {
        db.prepare('UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?').run(row.id);
        throw new HttpError(400, 'INVALID_CODE', 'Verification code is invalid or expired');
      }
      db.prepare('UPDATE email_codes SET used_at = ? WHERE id = ?').run(now(), row.id);
      const result = db
        .prepare('UPDATE users SET email_verified = 1 WHERE email = ? AND deleted_at IS NULL')
        .run(email);
      if (Number(result.changes) === 0) throw new HttpError(404, 'USER_NOT_FOUND', 'Account not found');
      return { ok: true, emailVerified: true };
    },
    { auth: false },
  );

  router.post(
    '/auth/resend-code',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const email = validateEmail(body.email);
      const purpose = body.purpose === 'reset_password' ? 'reset_password' : 'verify_email';
      const user = db.prepare('SELECT * FROM users WHERE email = ? AND deleted_at IS NULL').get(email);
      let code = null;
      if (user && (purpose === 'reset_password' || !user.email_verified)) {
        code = issueCode(services, email, purpose);
        await deliverCode(services, { email, purpose, code, displayName: user.display_name });
      }
      return { ok: true, ...(code ? withDevCode(services, code) : {}) };
    },
    { auth: false },
  );

  router.post(
    '/auth/login',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const loginRaw = requireString(body.login ?? body.email ?? body.username, 'login', { max: 254 })
        .toLowerCase()
        .trim();
      const password = requireString(body.password, 'password', { max: 128, trim: false });
      const user = db
        .prepare('SELECT * FROM users WHERE deleted_at IS NULL AND (email = ? OR username = ?)')
        .get(loginRaw, loginRaw);
      if (!user) {
        // Equalize timing with a dummy hash check.
        verifyPassword(password, '0'.repeat(32), '0'.repeat(128));
        throw new HttpError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect');
      }
      if (!verifyPassword(password, user.password_salt, user.password_hash)) {
        throw new HttpError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect');
      }
      if (config.requireEmailVerification && !user.email_verified) {
        throw new HttpError(403, 'EMAIL_NOT_VERIFIED', 'Verify your email before signing in');
      }
      const session = createSession(services, user.id, body.device);
      return {
        user: selfUser(user),
        settings: formatSettings(getSettings(db, user.id)),
        ...session,
      };
    },
    { auth: false },
  );

  router.post(
    '/auth/refresh',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const refreshToken = requireString(body.refreshToken, 'refreshToken', { min: 20, max: 200 });
      const session = db.prepare('SELECT * FROM sessions WHERE refresh_hash = ?').get(sha256Hex(refreshToken));
      if (!session || session.revoked_at || session.expires_at <= now()) {
        throw new HttpError(401, 'INVALID_REFRESH_TOKEN', 'Session is invalid or expired');
      }
      const user = db.prepare('SELECT * FROM users WHERE id = ? AND deleted_at IS NULL').get(session.user_id);
      if (!user) throw new HttpError(401, 'INVALID_REFRESH_TOKEN', 'Session is invalid or expired');

      const newRefresh = randomToken(32);
      const t = now();
      db.prepare('UPDATE sessions SET refresh_hash = ?, last_seen_at = ?, expires_at = ? WHERE id = ?').run(
        sha256Hex(newRefresh),
        t,
        t + config.refreshTtlSeconds * 1000,
        session.id,
      );
      const accessToken = signToken({ sub: user.id, sid: session.id }, config.jwtSecret, config.accessTtlSeconds);
      return {
        accessToken,
        refreshToken: newRefresh,
        user: selfUser(user),
        settings: formatSettings(getSettings(db, user.id)),
      };
    },
    { auth: false },
  );

  router.post('/auth/logout', async ({ auth }) => {
    db.prepare('UPDATE sessions SET revoked_at = ? WHERE id = ? AND user_id = ?').run(now(), auth.sessionId, auth.userId);
    return { ok: true };
  });

  router.post(
    '/auth/forgot-password',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const email = validateEmail(body.email);
      const user = db.prepare('SELECT * FROM users WHERE email = ? AND deleted_at IS NULL').get(email);
      let code = null;
      if (user) {
        code = issueCode(services, email, 'reset_password');
        await deliverCode(services, { email, purpose: 'reset_password', code, displayName: user.display_name });
      }
      return { ok: true, ...(code ? withDevCode(services, code) : {}) };
    },
    { auth: false },
  );

  router.post(
    '/auth/reset-password',
    async ({ body, ip }) => {
      checkAuthRate(services, ip);
      const email = validateEmail(body.email);
      const code = requireString(body.code, 'code', { min: 4, max: 10 });
      const newPassword = validatePassword(body.newPassword);
      const row = db
        .prepare(
          `SELECT * FROM email_codes WHERE email = ? AND purpose = 'reset_password' AND used_at IS NULL
           ORDER BY expires_at DESC LIMIT 1`,
        )
        .get(email);
      if (!row || row.expires_at < now() || row.attempts >= MAX_CODE_ATTEMPTS) {
        throw new HttpError(400, 'INVALID_CODE', 'Reset code is invalid or expired');
      }
      if (!safeEqualHex(hashCode(code, config.jwtSecret), row.code_hash)) {
        db.prepare('UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?').run(row.id);
        throw new HttpError(400, 'INVALID_CODE', 'Reset code is invalid or expired');
      }
      const user = db.prepare('SELECT * FROM users WHERE email = ? AND deleted_at IS NULL').get(email);
      if (!user) throw new HttpError(400, 'INVALID_CODE', 'Reset code is invalid or expired');
      const { hash, salt } = hashPassword(newPassword);
      const t = now();
      db.prepare('UPDATE email_codes SET used_at = ? WHERE id = ?').run(t, row.id);
      db.prepare('UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?').run(hash, salt, user.id);
      db.prepare('UPDATE sessions SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL').run(t, user.id);
      return { ok: true };
    },
    { auth: false },
  );
}
