import { radarMint, tokenPrograms } from './src/lib/radar.js';
import { knownExtensions, mintSupply, validShield } from './src/lib/shield.js';

// This is a public mint lookup, never a general-purpose RPC proxy.
async function read(method, params, signal, upstream) {
  const response = await upstream('https://api.mainnet-beta.solana.com', {
    method: 'POST', headers: { 'content-type': 'application/json' }, credentials: 'omit', redirect: 'error',
    signal, cache: 'no-store', body: JSON.stringify({ jsonrpc: '2.0', id: method, method, params }),
  });
  if (response.status === 429) throw new Error('Rate limited');
  if (response.status !== 200 || response.redirected) throw new Error('RPC unavailable');
  const chunks = [];
  let size = 0;
  for await (const chunk of response.body) {
    size += chunk.length;
    if (size > 64_000) throw new Error('Oversized reply');
    chunks.push(chunk);
  }
  const data = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)));
  if (data.jsonrpc !== '2.0' || data.id !== method || Object.hasOwn(data, 'error') || data.result == null) throw new Error('Bad RPC reply');
  return data.result;
}

function control(key) {
  if (key === null) return false;
  if (!radarMint(key)) throw new Error('Unknown authority');
  return true;
}

function mintData({ context, value }) {
  const slot = context?.slot, program = value?.owner, data = value?.data;
  const info = data?.parsed?.info;
  if (!Number.isSafeInteger(slot) || slot <= 0 || value?.executable !== false ||
      !tokenPrograms.has(program) || data?.program !== tokenPrograms.get(program) ||
      data.parsed?.type !== 'mint' || info?.isInitialized !== true ||
      !Number.isInteger(info.decimals) || info.decimals < 0 || info.decimals > 18 ||
      !mintSupply(info.supply) ||
      !Number.isSafeInteger(data.space) || data.space !== value.space ||
      (data.space !== 82 && (data.program !== 'spl-token-2022' || data.space < 166))) throw new Error('Not a mint');
  const names = new Set();
  const entries = info.extensions === undefined && data.space === 82 ? [] : info.extensions;
  if (!Array.isArray(entries) || entries.length > 64 || (entries.length === 0) !== (data.space === 82)) {
    throw new Error('Incomplete extensions');
  }
  for (const entry of entries) {
    const name = entry?.extension;
    if (typeof name !== 'string' || !name.trim() || names.has(name)) throw new Error('Invalid extension');
    names.add(name);
  }
  const extensions = new Set([...names].map(name => knownExtensions.has(name) ? name : 'unreviewed'));
  // No addresses, raw account bytes, extension metadata, names or links leave this relay.
  return { slot, program, decimals: info.decimals, supply: info.supply, extensions: [...extensions],
    canMint: control(info.mintAuthority), canFreeze: control(info.freezeAuthority) };
}

export async function mintCheck(req, res, upstream) {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  const mint = req.url.slice('/mint-check/'.length);
  if (!req.url.startsWith('/mint-check/') || !radarMint(mint)) return res.writeHead(404).end();
  if (req.method !== 'GET') return res.writeHead(405).end();
  const controller = new AbortController();
  res.on('close', () => controller.abort());
  const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(10_000)]);
  try {
    const account = await read('getAccountInfo', [mint, { commitment: 'finalized', encoding: 'jsonParsed' }], signal, upstream);
    const details = mintData(account);
    const time = await read('getBlockTime', [details.slot], signal, upstream);
    const result = { mint, ...details, at: time * 1000 };
    if (!Number.isSafeInteger(time) || !validShield(result, mint, Date.now())) throw new Error('Stale slot');
    res.end(JSON.stringify(result));
  } catch (error) {
    if (!res.destroyed) res.writeHead(error.message === 'Rate limited' ? 429 : 503).end();
  }
}
