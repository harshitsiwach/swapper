import { createServer } from 'node:http';
import { fileURLToPath, pathToFileURL } from 'node:url';
import sirv from 'sirv';
import { invites } from './invites.js';
import { marketNews } from './market-news.js';
import { mintCheck } from './mint-check.js';
import { requestBody } from './request-body.js';
import { isValidAmountString } from './src/lib/amount.js';
import { launchPaths, siteHeaders } from './src/lib/routes.js';

const dist = fileURLToPath(new URL('./dist/', import.meta.url));
const uuid = /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i;
const address = /^[a-z0-9]{26,100}$/i;
const postFields = {
  '/quote': ['from', 'to', 'amount_in', 'format', 'quote_mode', 'integrator_id', 'include_candidates'],
  '/order': ['quote_id', 'to_address', 'refund_address'],
};

function validRead(path) {
  return path === '/health' || (path.startsWith('/order/') && uuid.test(path.slice('/order/'.length))) ||
    /^\/order\?deposit_tx=[a-zA-Z0-9]{64,88}$/.test(path);
}

function validPost(path, data) {
  if (!data || typeof data !== 'object' || Array.isArray(data) ||
      Object.entries(data).some(([key, value]) => !postFields[path].includes(key) ||
        (key === 'include_candidates' ? data.quote_mode !== 'optimal' || value !== true : typeof value !== 'string'))) return false;
  if (path === '/order') {
    return uuid.test(data.quote_id) && address.test(data.to_address) &&
      (data.refund_address === undefined || address.test(data.refund_address));
  }
  return [data.from, data.to].every(id => id?.length <= 128 && /^[\w-]+\.[\w.-]+$/.test(id)) &&
    isValidAmountString(data.amount_in) && data.amount_in.length <= 100 && data.amount_in.trim() === data.amount_in &&
    (data.format === undefined || data.format === 'formatted') &&
    (data.quote_mode === undefined || ['fast', 'optimal'].includes(data.quote_mode)) &&
    (data.integrator_id === undefined || data.integrator_id === 'swapper');
}

async function relay(req, res, upstream) {
  const path = req.url.slice('/rift'.length);
  const method = req.method;
  const fail = (status, error) => res.writeHead(status).end(JSON.stringify({ error }));
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  const headers = { accept: 'application/json' };
  let body;
  if (method === 'POST' && Object.hasOwn(postFields, path)) {
    if (req.headers['content-type']?.split(';')[0] !== 'application/json') return fail(415, 'Expected JSON.');
    const bytes = await requestBody(req, 4096);
    if (!bytes) return fail(413, 'Request too large.');
    try {
      const data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
      if (!validPost(path, data)) return fail(400, 'Unexpected swap fields.');
      body = JSON.stringify(data);
    } catch { return fail(400, 'Invalid JSON.'); }
    headers['content-type'] = 'application/json';
  } else if (method !== 'GET' || !validRead(path)) {
    return fail(404, 'Unknown Rift request.');
  }

  // No cookies, browser credentials, arbitrary upstream URLs or automatic retries.
  if (process.env.RIFT_API_KEY) headers['x-api-key'] = process.env.RIFT_API_KEY;
  const controller = new AbortController();
  res.on('close', () => controller.abort());
  try {
    const response = await upstream(`https://api.rift.trade${path}`, {
      method, headers, body, credentials: 'omit', redirect: 'error',
      signal: AbortSignal.any([controller.signal, AbortSignal.timeout(26000)]),
    });
    const text = await response.text();
    if (path === '/health' && response.ok) res.setHeader('Content-Type', 'text/plain; charset=utf-8');
    res.writeHead(response.status).end(text);
  } catch {
    if (!res.destroyed) fail(503, 'Rift is unavailable. Check your connection and try again.');
  }
}

// Use the same narrow relay in Vite, preview and the production server.
export function apiRoutes(req, res, next, upstream = fetch, inviteOptions) {
  if (!/^\/(?:rift|market-news|mint-check|invites)(?:[/?]|$)/.test(req.url)) return next();
  const { origin, host } = req.headers;
  if (req.headers['sec-fetch-site'] === 'cross-site' ||
      (origin !== undefined && origin !== `https://${host}` && origin !== `http://${host}`)) {
    return res.writeHead(403, { 'Cache-Control': 'no-store', 'Content-Type': 'application/json' })
      .end(JSON.stringify({ error: 'Use the Swapper site.' }));
  }
  const handler = req.url.startsWith('/invites') ? invites(req, res, inviteOptions) :
    req.url.startsWith('/rift') ? relay(req, res, upstream) :
    req.url.startsWith('/mint-check') ? mintCheck(req, res, upstream) : marketNews(req, res, next, upstream);
  return handler.catch(next);
}

// Vite and the isolated practice tour never expose this release check.
export function productionRoutes(req, res, next, { upstream, inviteOptions, allowRelease = true } = {}) {
  if (req.url !== '/perps-release') return apiRoutes(req, res, next, upstream, inviteOptions);
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'GET' && req.method !== 'HEAD') return res.writeHead(405).end();
  const origin = `https://${req.headers.host}`;
  const released = allowRelease && process.env.SWAPPER_PERPS_LIVE_ORIGIN === origin;
  res.writeHead(200, { 'Content-Type': 'application/json' });
  return res.end(JSON.stringify({ origin: released ? origin : null }));
}

export function createSwapperServer(upstream = fetch) {
  const assets = sirv(dist, {
    brotli: true,
    gzip: true,
    extensions: [],
    setHeaders(res, path) {
      res.setHeader('Cache-Control', path.startsWith('/assets/') ? 'public, max-age=31536000, immutable' : 'no-cache');
    },
  });
  return createServer((req, res) => {
    for (const [key, value] of Object.entries(siteHeaders)) res.setHeader(key, value);
    return productionRoutes(req, res, error => {
      if (error) {
        if (!res.headersSent) res.writeHead(500);
        return res.end();
      }
      if (req.method !== 'GET' && req.method !== 'HEAD') return res.writeHead(405).end();
      if (launchPaths.includes(req.url.split('?')[0])) req.url = '/index.html';
      assets(req, res);
    }, { upstream });
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.PORT || 4173);
  createSwapperServer().listen(port, process.env.HOST || '127.0.0.1', () => {
    console.log(`Swapper is listening on port ${port}`);
  });
}
