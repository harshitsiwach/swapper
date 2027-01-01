import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { extname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { build } from 'vite';
import { apiRoutes } from '../../server.js';

const types = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css',
  '.woff2': 'font/woff2', '.png': 'image/png', '.svg': 'image/svg+xml', '.txt': 'text/plain; charset=utf-8',
};
const policy = [
  "default-src 'none'", "base-uri 'none'", "frame-ancestors 'none'", "form-action 'none'",
  "script-src 'self'", "style-src 'self' 'unsafe-inline'", "font-src 'self'", "img-src 'self' data: https://static.datapi.jup.ag/token-icons/",
  "connect-src 'self' https://api.jup.ag/tokens/v2/ https://api.jup.ag/swap/v2/order https://datapi.jup.ag/v2/charts/ " +
    'https://api.coinbase.com/v2/ https://api.alternative.me/fng/ https://api.coingecko.com/api/v3/coins/markets https://api.llama.fi/v2/chains',
].join('; ');

export async function createBetaServer(upstream = fetch) {
  // A separate entry and origin, not a client-side switch in the trading app.
  const assets = new URL('../../public/', import.meta.url);
  const { output } = await build({
    root: fileURLToPath(new URL('.', import.meta.url)), publicDir: fileURLToPath(assets),
    configFile: false, envDir: false, logLevel: 'error', build: { write: false },
  });
  const files = new Map();
  for (const file of output) {
    if (file.type === 'chunk' && file.moduleIds.some(id =>
      /\/src\/(?:(?:App|Swapper)\.jsx|lib\/(?:rift\.js|wallets\/)|components\/(?:perps\/|PrivySession\.jsx))|\/node_modules\/@(?:privy-io|walletconnect|reown|nktkas)\//.test(id))) {
      throw new Error('The practice tour cannot include trading or wallet modules.');
    }
    files.set('/' + file.fileName, file.code ?? file.source);
  }
  for (const name of ['appearance.js', 'favicon.svg', 'swappyhello.png', 'swappyready.png', 'swappy_notices.txt']) {
    files.set('/' + name, await readFile(new URL(name, assets)));
  }
  return createServer((req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Content-Security-Policy', policy);
    res.setHeader('Referrer-Policy', 'no-referrer');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    if (req.method !== 'GET') return res.writeHead(405, { Allow: 'GET' }).end();
    if (req.url.startsWith('/mint-check/') || req.url.startsWith('/market-news/')) {
      return apiRoutes(req, res, () => res.writeHead(503).end(), upstream);
    }
    const path = req.url === '/' ? '/index.html' : req.url;
    const type = types[extname(path)];
    if (!type || !files.has(path)) return res.writeHead(404).end();
    res.writeHead(200, { 'Content-Type': type }).end(files.get(path));
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const server = await createBetaServer();
  server.listen(4180, '127.0.0.1', () => console.log('Swapper practice tour: http://127.0.0.1:4180/'));
}
