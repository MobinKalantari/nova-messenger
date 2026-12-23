import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
export const BACKEND_ROOT = path.resolve(here, '..');

function loadDotEnv() {
  const envPath = path.join(BACKEND_ROOT, '.env');
  if (!fs.existsSync(envPath)) return;
  const text = fs.readFileSync(envPath, 'utf8');
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq === -1) continue;
    const key = line.slice(0, eq).trim();
    let value = line.slice(eq + 1).trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    }
    if (process.env[key] === undefined) process.env[key] = value;
  }
}
loadDotEnv();

const num = (name, fallback) => {
  const v = Number(process.env[name]);
  return Number.isFinite(v) ? v : fallback;
};
const bool = (name, fallback) => {
  const v = process.env[name];
  if (v === undefined) return fallback;
  return v === '1' || v.toLowerCase() === 'true';
};

export function loadConfig(overrides = {}) {
  const isProd = (process.env.NODE_ENV || 'development') === 'production';
  const jwtSecret = overrides.jwtSecret || process.env.NOVA_JWT_SECRET || '';
  const emailMode = process.env.NOVA_EMAIL_MODE || 'console';
  const resendApiKey = process.env.NOVA_RESEND_API_KEY || '';
  const emailConfigured = emailMode === 'resend' && !!resendApiKey;
  const config = {
    isProd,
    // Hosts such as Bot-Hosting.net assign the port in SERVER_PORT and forward
    // their HTTPS address to it. PORT still wins when it is set explicitly.
    port: overrides.port ?? num('PORT', num('SERVER_PORT', 8787)),
    host: overrides.host ?? process.env.HOST ?? '0.0.0.0',
    publicUrl: process.env.PUBLIC_URL || 'http://127.0.0.1:8787',
    jwtSecret: jwtSecret || 'dev-insecure-secret-change-me',
    accessTtlSeconds: num('NOVA_ACCESS_TTL_SECONDS', 900),
    refreshTtlSeconds: num('NOVA_REFRESH_TTL_SECONDS', 30 * 24 * 3600),
    dbPath: overrides.dbPath || path.resolve(BACKEND_ROOT, process.env.NOVA_DB_PATH || './data/nova.sqlite'),
    uploadDir: overrides.uploadDir || path.resolve(BACKEND_ROOT, process.env.NOVA_UPLOAD_DIR || './data/uploads'),
    maxUploadBytes: num('NOVA_MAX_UPLOAD_BYTES', 25 * 1024 * 1024),
    emailMode,
    resendApiKey,
    emailFrom: process.env.NOVA_EMAIL_FROM || 'NOVA Messenger <onboarding@example.com>',
    // Email verification is required only when real email delivery is configured.
    // Without an email provider, accounts are verified on registration so signup does not depend on an unavailable OTP channel.
    requireEmailVerification: overrides.requireEmailVerification ?? bool('NOVA_REQUIRE_EMAIL_VERIFICATION', emailConfigured),
    svixApiKey: process.env.SVIX_API_KEY || '',
    svixAppId: overrides.svixAppId || process.env.SVIX_APP_ID || 'nova-messenger',
    devCodes: overrides.devCodes ?? (bool('NOVA_DEV_CODES', !isProd) && !isProd),
    callRingTimeoutMs: overrides.callRingTimeoutMs ?? num('NOVA_CALL_RING_TIMEOUT_SECONDS', 45) * 1000,
    rateWindowMs: overrides.rateWindowMs ?? num('NOVA_RATE_WINDOW_SECONDS', 60) * 1000,
    rateAuthMax: overrides.rateAuthMax ?? num('NOVA_RATE_AUTH_MAX', 20),
    rateApiMax: overrides.rateApiMax ?? num('NOVA_RATE_API_MAX', 300),
    rateChannelPostMax: overrides.rateChannelPostMax ?? 30,
    queueRetentionDays: num('NOVA_QUEUE_RETENTION_DAYS', 30),
    stunUrls: (overrides.stunUrls || process.env.NOVA_STUN_URLS || 'stun:stun.l.google.com:19302,stun:stun1.l.google.com:19302')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean),
    turnUrl: overrides.turnUrl || process.env.NOVA_TURN_URL || '',
    turnUsername: process.env.NOVA_TURN_USERNAME || '',
    turnCredential: process.env.NOVA_TURN_CREDENTIAL || '',
    migrationsDir: overrides.migrationsDir || path.join(BACKEND_ROOT, 'migrations'),
  };
  return config;
}
