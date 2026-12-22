import crypto from 'node:crypto';

export class HttpError extends Error {
  constructor(status, code, message, details) {
    super(message);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

export const now = () => Date.now();
export const newId = (prefix = '') => prefix + crypto.randomUUID().replace(/-/g, '');

export function randomToken(bytes = 32) {
  return crypto.randomBytes(bytes).toString('base64url');
}

export function sha256Hex(value) {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function generateCode() {
  return String(crypto.randomInt(0, 1000000)).padStart(6, '0');
}

export function hashCode(code, secret) {
  return crypto.createHmac('sha256', secret).update(`email-code:${code}`).digest('hex');
}

export function signToken(payload, secret, ttlSeconds) {
  const header = { alg: 'HS256', typ: 'JWT' };
  const iat = Math.floor(Date.now() / 1000);
  const body = { ...payload, iat, exp: iat + ttlSeconds };
  const p1 = Buffer.from(JSON.stringify(header)).toString('base64url');
  const p2 = Buffer.from(JSON.stringify(body)).toString('base64url');
  const sig = crypto.createHmac('sha256', secret).update(`${p1}.${p2}`).digest('base64url');
  return `${p1}.${p2}.${sig}`;
}

export function verifyToken(token, secret) {
  const parts = String(token || '').split('.');
  if (parts.length !== 3) return null;
  const [p1, p2, sig] = parts;
  const expected = crypto.createHmac('sha256', secret).update(`${p1}.${p2}`).digest('base64url');
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  try {
    const body = JSON.parse(Buffer.from(p2, 'base64url').toString('utf8'));
    if (!body || typeof body.exp !== 'number' || body.exp * 1000 <= Date.now()) return null;
    return body;
  } catch {
    return null;
  }
}

export const PASSWORD_ITERATIONS = 210000;

// PBKDF2-HMAC-SHA256 with a per-user random salt. The legacy scrypt path is not
// used because OpenSSL builds in some Node.js releases fail scrypt allocation.
export function hashPassword(password, salt = crypto.randomBytes(16).toString('hex')) {
  const hash = crypto
    .pbkdf2Sync(password, salt, PASSWORD_ITERATIONS, 64, 'sha256')
    .toString('hex');
  return { hash, salt };
}

export function verifyPassword(password, salt, expectedHex) {
  try {
    const actual = crypto.pbkdf2Sync(password, salt, PASSWORD_ITERATIONS, 64, 'sha256');
    const expected = Buffer.from(expectedHex, 'hex');
    return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
  } catch {
    return false;
  }
}

export class RateLimiter {
  constructor(windowMs = 60000) {
    this.windowMs = windowMs;
    this.buckets = new Map();
  }

  consume(key, limit) {
    const t = Date.now();
    let bucket = this.buckets.get(key);
    if (!bucket || bucket.resetAt <= t) {
      bucket = { count: 0, resetAt: t + this.windowMs };
      this.buckets.set(key, bucket);
    }
    bucket.count += 1;
    if (this.buckets.size > 20000) this.prune(t);
    return {
      allowed: bucket.count <= limit,
      remaining: Math.max(0, limit - bucket.count),
      resetAt: bucket.resetAt,
    };
  }

  prune(t) {
    for (const [key, bucket] of this.buckets) {
      if (bucket.resetAt <= t) this.buckets.delete(key);
    }
  }
}

export function requireString(value, name, { min = 1, max = 1000, trim = true } = {}) {
  if (typeof value !== 'string') {
    throw new HttpError(400, 'VALIDATION_ERROR', `${name} must be a string`);
  }
  const v = trim ? value.trim() : value;
  if (v.length < min || v.length > max) {
    throw new HttpError(400, 'VALIDATION_ERROR', `${name} must be between ${min} and ${max} characters`);
  }
  return v;
}

export function optionalString(value, name, opts = {}) {
  if (value === undefined || value === null) return undefined;
  return requireString(value, name, opts);
}

export function validateEmail(email) {
  if (typeof email !== 'string') throw new HttpError(400, 'VALIDATION_ERROR', 'email is required');
  const e = email.trim().toLowerCase();
  if (e.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(e)) {
    throw new HttpError(400, 'VALIDATION_ERROR', 'Email address is not valid');
  }
  return e;
}

export function validateUsername(username) {
  if (typeof username !== 'string') throw new HttpError(400, 'VALIDATION_ERROR', 'username is required');
  const u = username.trim().toLowerCase();
  if (!/^[a-z][a-z0-9_]{2,31}$/.test(u)) {
    throw new HttpError(400, 'VALIDATION_ERROR', 'Username must be 3-32 characters: a-z, 0-9, underscore; start with a letter');
  }
  return u;
}

export function validatePassword(password) {
  if (typeof password !== 'string') throw new HttpError(400, 'VALIDATION_ERROR', 'password is required');
  if (password.length < 8 || password.length > 128) {
    throw new HttpError(400, 'VALIDATION_ERROR', 'Password must be between 8 and 128 characters');
  }
  if (!/[A-Za-z]/.test(password) || !/[0-9]/.test(password)) {
    throw new HttpError(400, 'VALIDATION_ERROR', 'Password must contain at least one letter and one digit');
  }
  return password;
}

export function parseJsonField(value) {
  if (value === null || value === undefined) return null;
  try {
    return JSON.parse(value);
  } catch {
    return null;
  }
}

export function clampInt(value, fallback, min, max) {
  const n = Number.parseInt(value, 10);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}
