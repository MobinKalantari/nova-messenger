import { HttpError } from './util.js';

export class Router {
  constructor(prefix = '') {
    this.prefix = prefix.replace(/\/$/, '');
    this.routes = [];
  }

  add(method, pattern, handler, opts = {}) {
    const keys = [];
    const fullPattern = this.prefix + pattern;
    const regex = new RegExp(
      '^' +
        fullPattern
          .split('/')
          .map((seg) => {
            if (seg.startsWith(':')) {
              keys.push(seg.slice(1));
              return '([^/]+)';
            }
            return seg.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
          })
          .join('/') +
        '/?$',
    );
    this.routes.push({ method, pattern: fullPattern, regex, keys, handler, opts });
    return this;
  }

  get(pattern, handler, opts) {
    return this.add('GET', pattern, handler, opts);
  }
  post(pattern, handler, opts) {
    return this.add('POST', pattern, handler, opts);
  }
  patch(pattern, handler, opts) {
    return this.add('PATCH', pattern, handler, opts);
  }
  put(pattern, handler, opts) {
    return this.add('PUT', pattern, handler, opts);
  }
  delete(pattern, handler, opts) {
    return this.add('DELETE', pattern, handler, opts);
  }

  match(method, pathname) {
    let pathMatched = false;
    for (const route of this.routes) {
      const m = route.regex.exec(pathname);
      if (!m) continue;
      pathMatched = true;
      if (route.method !== method) continue;
      const params = {};
      route.keys.forEach((key, index) => {
        params[key] = decodeURIComponent(m[index + 1]);
      });
      return { route, params };
    }
    return { pathMatched };
  }
}

export function readBody(req, maxBytes) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    let done = false;
    req.on('data', (chunk) => {
      if (done) return;
      size += chunk.length;
      if (size > maxBytes) {
        done = true;
        reject(new HttpError(413, 'PAYLOAD_TOO_LARGE', 'Request body is too large'));
        req.resume();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (done) return;
      done = true;
      resolve(Buffer.concat(chunks));
    });
    req.on('error', (error) => {
      if (done) return;
      done = true;
      reject(error);
    });
  });
}

export async function readJson(req, maxBytes = 1024 * 1024) {
  const buf = await readBody(req, maxBytes);
  if (!buf.length) return {};
  let parsed;
  try {
    parsed = JSON.parse(buf.toString('utf8'));
  } catch {
    throw new HttpError(400, 'INVALID_JSON', 'Request body must be valid JSON');
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new HttpError(400, 'INVALID_JSON', 'Request body must be a JSON object');
  }
  return parsed;
}

export function sendJson(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(body),
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
    'referrer-policy': 'no-referrer',
  });
  res.end(body);
}

export function sendError(res, error) {
  if (error instanceof HttpError) {
    sendJson(res, error.status, { error: { code: error.code, message: error.message, details: error.details } });
    return;
  }
  console.error('[error]', error);
  sendJson(res, 500, { error: { code: 'INTERNAL_ERROR', message: 'Internal server error' } });
}
