// Rift Router API client.
// The default /rift relay adds credentials on the server only. Stay within
// the keyless 1 req/s limit even when the relay has a higher allowance.

import { routeEstimates } from './comparison.js';
import { matchesQuote, matchesReview, validRecipients } from './orders.js';
export { isTerminalStatus, ORDER_STATUSES, TERMINAL_STATUSES } from './orders.js';

const BASE = (import.meta.env?.VITE_RIFT_API_URL ?? '/rift').replace(/\/$/, '');
const MIN_INTERVAL_MS = 1050;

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

  let response, text;
  try {
    await enqueue(async () => {
      if (globalThis.navigator?.onLine === false) throw new RiftError(0, 'Reconnect before checking Rift.');
      beforeSend?.();
      // Bound the body read as well as the connection, including on older mobile browsers.
      const controller = new AbortController();
      const abort = () => controller.abort();
      const timer = setTimeout(abort, 30000);
      signal?.addEventListener('abort', abort, { once: true });
      try {
        response = await fetch(`${BASE}${path}`, {
          method, headers, cache: 'no-store', redirect: 'error', credentials: 'omit', signal: controller.signal,
          body: body !== undefined ? JSON.stringify(body) : undefined,
        });
        text = await response.text();
      } finally {
        clearTimeout(timer);
        signal?.removeEventListener('abort', abort);
      }
    }, signal);
  } catch (err) {
    if (err instanceof RiftError || signal?.aborted) throw err;
    throw new RiftError(0, 'Check your connection and try again.');
  }

  let json = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }

  if (!response.ok) {
    const message = typeof json?.error === 'string' && json.error.trim() ?
      json.error : `Rift could not complete this request (${response.status}).`;
    throw new RiftError(response.status, message, json);
  }
  if (path === '/health' && text.trim() === 'ok') return 'ok';
  return json;
}

export function getHealth() {
  return request('/health');
}

export async function createQuote(payload, signal) {
  const clean = Object.fromEntries(
    Object.entries(payload).filter(([, v]) => v !== undefined && v !== null && v !== ''),
  );
  clean.format = 'formatted';
  if (clean.quote_mode === 'optimal') clean.include_candidates = true;
  else delete clean.include_candidates;
  const result = await request('/quote', { method: 'POST', body: clean, signal });
  const now = Date.now();
  if (!matchesQuote(result, clean, now)) {
    throw new RiftError(502, 'Rift returned a different, incomplete or expired quote. Request a fresh one.');
  }
  // The API does not echo quote_mode. Only the mode we requested counts.
  const { quote_candidates, ...quote } = result;
  quote.quote_mode = clean.quote_mode;
  quote.estimates = routeEstimates(quote, quote_candidates, now);
  return quote;
}

export async function createOrder(quote, reviewedId, { to_address, refund_address }, stillReviewed = () => true) {
  const body = { quote_id: reviewedId, to_address, refund_address };
  if (quote?.quote_mode !== 'optimal' || quote.id !== reviewedId || !validRecipients(quote, body)) {
    throw new RiftError(400, 'Review the optimal quote and check both addresses before creating an order.');
  }
  // The shared rate-limit queue may outlive a quote that was valid at the tap.
  const beforeSend = () => {
    if (!stillReviewed()) throw new RiftError(412, 'Review interrupted. No order was requested. Check your wallet and review a fresh quote.');
    if (!matchesQuote(quote, quote, Date.now())) throw new RiftError(410, 'Review expired.');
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
      return { title: 'Service unavailable', message: 'Swapper could not reach Rift with this configuration. Contact support.', retryable: false };
    case 403:
      return { title: 'Address screened out', message: 'One of the addresses failed sanctions screening and cannot be used for this order.', retryable: false };
    case 404:
      return { title: 'Order not found', message: 'No order with that id exists.', retryable: false };
    case 409:
      return { title: 'Quote already used', message: 'This quote is already bound to an order with different addresses. Get a fresh quote.', retryable: true };
    case 410:
      return { title: 'Quote expired', message: 'Quotes live for 10 minutes. Hit re-quote and we will grab a fresh one.', retryable: true };
    case 412:
      return { title: 'Review interrupted', message: raw, retryable: true };
    case 422:
      return { title: 'No route found', message: raw, retryable: false };
    case 429:
      return { title: 'Too many requests', message: 'Wait a moment and try again.', retryable: true };
    case 502:
      return { title: 'Could not verify Rift response', message: raw, retryable: true };
    case 503:
      return { title: 'Rift is busy', message: raw, retryable: true };
    default:
      return { title: 'Request failed', message: raw, retryable: status >= 500 };
  }
}
