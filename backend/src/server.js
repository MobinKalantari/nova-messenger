import { createApp, VERSION } from './app.js';

const app = createApp();
const { config } = app;

if (config.isProd && !process.env.NOVA_JWT_SECRET) {
  console.error('NOVA_JWT_SECRET must be set in production. Refusing to start.');
  process.exit(1);
}
if (!process.env.NOVA_JWT_SECRET) {
  console.warn('[warn] NOVA_JWT_SECRET is not set. Using an insecure development secret.');
}

try {
  const { port, host } = await app.start();
  console.log(`NOVA Messenger backend v${VERSION} listening on http://${host}:${port}`);
  console.log(`WebSocket endpoint: ws://${host}:${port}/ws?token=<accessToken>`);
  if (config.emailMode === 'console') {
    console.log('[info] Email mode is "console": verification and reset codes are printed here (development only).');
  }
} catch (error) {
  console.error('Failed to start server:', error.message);
  process.exit(1);
}

let closing = false;
async function shutdown(signal) {
  if (closing) return;
  closing = true;
  console.log(`Received ${signal}, shutting down...`);
  try {
    await app.close();
  } finally {
    process.exit(0);
  }
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
