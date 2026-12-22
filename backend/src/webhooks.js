import { Svix } from 'svix';

/**
 * Creates the Svix client used for outbound webhooks. Returns null when
 * SVIX_API_KEY is not set, so local development works without an account.
 */
export function createSvixClient(apiKey) {
  if (!apiKey) return null;
  return new Svix(apiKey);
}

const ensuredApps = new Set();

async function ensureApplication(svix, appId) {
  if (ensuredApps.has(appId)) return;
  await svix.application.getOrCreate({ name: 'NOVA Messenger', uid: appId });
  ensuredApps.add(appId);
}

/**
 * Sends an outbound webhook event to customer endpoints through Svix.
 * Svix signs each delivery per the Standard Webhooks spec and handles
 * retries and delivery logs. Without SVIX_API_KEY the event is skipped.
 * Failures are logged and never break the request that emitted the event.
 */
export async function sendWebhook(services, { eventType, eventId, payload, channels }) {
  const { config, svix } = services;
  if (!svix) return { mode: 'disabled' };
  const appId = config.svixAppId;
  try {
    await ensureApplication(svix, appId);
    const message = await svix.message.create(appId, {
      eventType,
      eventId: eventId ? String(eventId).replace(/\./g, '') : undefined,
      payload: { event: eventType, data: payload },
      channels,
    });
    return { mode: 'svix', id: message.id };
  } catch (error) {
    console.error(`[webhook:svix] event=${eventType} failed: ${error.message}`);
    return { mode: 'svix', error: error.message };
  }
}
