import { HttpError } from './util.js';

/**
 * Sends a transactional email. With NOVA_EMAIL_MODE=console (default) the
 * message is written to the server log. With NOVA_EMAIL_MODE=resend and a
 * NOVA_RESEND_API_KEY, it uses the Resend HTTP API (free tier).
 */
export async function sendEmail(services, { to, subject, text }) {
  const { config } = services;
  if (config.emailMode === 'resend' && config.resendApiKey) {
    let response;
    try {
      response = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: {
          authorization: `Bearer ${config.resendApiKey}`,
          'content-type': 'application/json',
        },
        body: JSON.stringify({ from: config.emailFrom, to: [to], subject, text }),
      });
    } catch {
      throw new HttpError(502, 'EMAIL_SEND_FAILED', 'Email provider is not reachable');
    }
    if (!response.ok) {
      throw new HttpError(502, 'EMAIL_SEND_FAILED', 'Email provider rejected the request');
    }
    return { mode: 'resend' };
  }
  if (!config.isProd) {
    console.log(`[email:console] to=${to} subject="${subject}" body="${text}"`);
  }
  return { mode: 'console' };
}
