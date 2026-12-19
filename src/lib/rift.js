// Rift Router API client.
// Base URL: VITE_RIFT_API_URL if set, otherwise "/rift" (Vite dev/preview proxy
// to https://api.rift.trade — see vite.config.js).
// Keyless Rift rate limit is 1 req/s, so requests are queued and spaced out
// when no API key is configured. Errors are `{ "error": "..." }` envelopes.

import { matchesQuote, matchesReview, validRecipients } from './orders.js';
export { isTerminalStatus, ORDER_STATUSES, TERMINAL_STATUSES } from './orders.js';

const BASE = (import.meta.env?.VITE_RIFT_API_URL ?? '/rift').replace(/\/$/, '');
const API_KEY = import.meta.env?.VITE_RIFT_API_KEY ?? '';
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

function enqueue(task, signal) {
  const run = async () => {
    signal?.throwIfAborted();
    const wait = Math.max(0, lastRequestAt + MIN_INTERVAL_MS - Date.now());
    if (wait > 0) await new Promise((r) => setTimeout(r, wait));
    signal?.throwIfAborted();
    lastRequestAt = Date.now();
    return task();
  };
  const result = queue.then(run, run);
  // Keep the chain alive regardless of individual failures.
  queue = result.then(() => undefined, () => undefined);
  return result;
}

async function request(path, { method = 'GET', body, signal, beforeSend } = {}) {
  const headers = { accept: 'application/json' };
  if (body !== undefined) headers['content-type'] = 'application/json';
  if (API_KEY) headers['x-api-key'] = API_KEY;

  let response;
  try {
    response = await enqueue(() => {
      beforeSend?.();
      return fetch(`${BASE}${path}`, {
        method,
        headers,
        cache: 'no-store',
        redirect: 'error',
        signal: typeof AbortSignal.any === 'function'
          ? AbortSignal.any([signal, AbortSignal.timeout(30000)].filter(Boolean)) : signal,
        body: body !== undefined ? JSON.stringify(body) : undefined,
      });
    }, signal);
  } catch (err) {
    if (err instanceof RiftError || signal?.aborted) throw err;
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

export async function createQuote(payload, signal) {
  const clean = Object.fromEntries(
    Object.entries(payload).filter(([, v]) => v !== undefined && v !== null && v !== ''),
  );
  clean.format = 'formatted';
  const result = await request('/quote', { method: 'POST', body: clean, signal });
  if (!matchesQuote(result, clean, Date.now())) {
    throw new RiftError(502, 'Rift returned a different, incomplete or expired quote. Request a fresh one.');
  }
  // The API does not echo quote_mode. Only the mode we requested counts.
  return { ...result, quote_mode: clean.quote_mode };
}

export async function createOrder(quote, reviewedId, { to_address, refund_address }, stillReviewed = () => true) {
  const body = { quote_id: reviewedId, to_address, refund_address };
  if (quote?.quote_mode !== 'optimal' || quote.id !== reviewedId || !validRecipients(quote, body)) {
    throw new RiftError(400, 'Review the optimal quote and check both addresses before creating an order.');
  }
  // The shared rate-limit queue may outlive a quote that was valid at the tap.
  const beforeSend = () => {
    if (!stillReviewed() || !matchesQuote(quote, quote, Date.now())) throw new RiftError(410, 'Review expired.');
  };
  const order = await request('/order', { method: 'POST', body, beforeSend });
  if (!matchesReview(order, quote, body)) {
    throw new RiftError(502, 'The order does not match your review. Do not deposit. Check with Rift support.');
  }
  return order;
}

export function getOrder(id, signal) {
  return request(`/order/${encodeURIComponent(id)}`, { signal });
}

export function findOrdersByDeposit(depositTx, signal) {
  return request(`/order?deposit_tx=${encodeURIComponent(depositTx)}`, { signal });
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
    case 502:
      return { title: 'Could not verify Rift response', message: raw, retryable: true };
    case 503:
      return { title: 'Rift is busy', message: raw, retryable: true };
    default:
      return { title: 'Something broke', message: raw, retryable: status >= 500 };
  }
}
