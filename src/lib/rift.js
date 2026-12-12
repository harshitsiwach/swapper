// Rift Router API client.
// Base URL: VITE_RIFT_API_URL if set, otherwise "/rift" (Vite dev/preview proxy
// to https://api.rift.trade — see vite.config.js).
// Keyless Rift rate limit is 1 req/s, so requests are queued and spaced out
// when no API key is configured. Errors are `{ "error": "..." }` envelopes.

const BASE = (import.meta.env.VITE_RIFT_API_URL ?? '/rift').replace(/\/$/, '');
const API_KEY = import.meta.env.VITE_RIFT_API_KEY ?? '';
const MIN_INTERVAL_MS = API_KEY ? 200 : 1050;

export class RiftError extends Error {
  constructor(status, message, body = null) {
    super(message);
    this.name = 'RiftError';
    this.status = status;
    this.body = body;
  }
}

// --- simple request queue with spacing (rate-limit friendly) ---
let queue = Promise.resolve();
let lastRequestAt = 0;

function enqueue(task) {
  const run = async () => {
    const wait = Math.max(0, lastRequestAt + MIN_INTERVAL_MS - Date.now());
    if (wait > 0) await new Promise((r) => setTimeout(r, wait));
    lastRequestAt = Date.now();
    return task();
  };
  const result = queue.then(run, run);
  // Keep the chain alive regardless of individual failures.
  queue = result.then(() => undefined, () => undefined);
  return result;
}

async function request(path, { method = 'GET', body } = {}) {
  const headers = { accept: 'application/json' };
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (API_KEY) headers['x-api-key'] = API_KEY;

  let response;
  try {
    response = await enqueue(() =>
      fetch(`${BASE}${path}`, {
        method,
        headers,
        body: body !== undefined ? JSON.stringify(body) : undefined,
      }),
    );
  } catch (err) {
    throw new RiftError(0, `Could not reach the Rift API (${err.message}). Check your connection and try again.`);
  }

  const text = await response.text();
  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }

  if (!response.ok) {
    const message = json?.error ?? text?.slice(0, 200) ?? `Request failed (${response.status})`;
    throw new RiftError(response.status, message, json);
  }
  return json;
}

export function getHealth() {
  return request('/health').then((r) => r ?? 'ok').catch((e) => {
    // /health answers plain-text "ok"; tolerate a parsed/missing body.
    if (e instanceof RiftError && e.status === 0) throw e;
    return e?.body ?? 'ok';
  });
}

export function createQuote(payload) {
  const clean = Object.fromEntries(
    Object.entries(payload).filter(([, v]) => v !== undefined && v !== null && v !== ''),
  );
  return request('/quote', { method: 'POST', body: clean });
}

export function createOrder(payload) {
  return request('/order', { method: 'POST', body: payload });
}

export function getOrder(id) {
  return request(`/order/${encodeURIComponent(id)}`);
}

export function findOrdersByDeposit(depositTx) {
  return request(`/order?deposit_tx=${encodeURIComponent(depositTx)}`);
}

/** Human, game-UI-friendly copy for Rift error statuses. */
export function friendlyError(err) {
  const status = err?.status ?? 0;
  const raw = err?.message ?? 'Something went wrong';
  switch (status) {
    case 0:
      return { title: 'Cannot reach Rift', message: raw, retryable: true };
    case 400:
      return { title: 'Bad request', message: raw, retryable: false };
    case 401:
      return { title: 'Bad API key', message: 'The configured Rift API key was rejected. Quotes still work keyless — remove the key. ', retryable: false };
    case 403:
      return { title: 'Address screened out', message: 'One of the addresses failed sanctions screening and cannot be used for this order.', retryable: false };
    case 404:
      return { title: 'Order not found', message: 'No order with that id exists.', retryable: false };
    case 409:
      return { title: 'Quote already used', message: 'This quote is already bound to an order with different addresses. Get a fresh quote.', retryable: true };
    case 410:
      return { title: 'Quote expired', message: 'Quotes live for 10 minutes. Hit re-quote and we will grab a fresh one.', retryable: true };
    case 422:
      return { title: 'No route found', message: raw, retryable: false };
    case 429:
      return { title: 'Too fast!', message: 'Rate limited. Give it a second and try again.', retryable: true };
    case 503:
      return { title: 'Rift is busy', message: raw, retryable: true };
    default:
      return { title: 'Something broke', message: raw, retryable: status >= 500 };
  }
}

export const TERMINAL_STATUSES = ['delivered', 'refunded', 'expired', 'frozen', 'underfunded'];

export function isTerminalStatus(status) {
  return TERMINAL_STATUSES.includes(status);
}

export const ORDER_STATUSES = [
  'awaiting_deposit',
  'funded',
  'underfunded',
  'executing',
  'delivered',
  'refunded',
  'expired',
  'frozen',
];
