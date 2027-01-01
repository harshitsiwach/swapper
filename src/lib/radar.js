import { base58 } from '@scure/base';
import { baseUnitsToDecimalString, decimalToBaseUnits } from './amount.js';
import { getAssetById } from './assets.js';
import { cleanLabel } from './headlines.js';
import { chartWindows, decimalJSON, marketText, percent, price, round, scale } from './market.js';

const usd = getAssetById('solana.usdc');
export function jupiterLink(mint, buy) {
  if (!radarMint(mint) || !usd?.address) throw new Error('Invalid mint.');
  return `https://jup.ag/swap/${buy ? `${usd.address}-${mint}` : `${mint}-${usd.address}`}`;
}
export const tokenPrograms = new Map([
  ['TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA', 'spl-token'],
  ['TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb', 'spl-token-2022'],
]);
const host = 'https://api.jup.ag';
// Never turn a token's arbitrary metadata URL into a browser request.
const artwork = /^https:\/\/static\.datapi\.jup\.ag\/token-icons\/[a-f0-9]{64}\.webp$/;
export const radarKey = 'swapper-radar-v1';
export const exitSizes = ['10', '25', '100'];
export const maxSaved = 12;
export const rateError = 'Jupiter is rate limiting requests. Wait a minute before retrying.';
export const exitLifetime = 30_000;
export const shortMint = mint => `${mint.slice(0, 5)}...${mint.slice(-5)}`;
const day = 86_400_000;

export function radarMint(mint) {
  if (typeof mint !== 'string' || mint.length < 32 || mint.length > 44 || mint === usd.address) return false;
  try {
    const bytes = base58.decode(mint);
    return bytes.length === 32 && bytes.some(Boolean) && base58.encode(bytes) === mint;
  } catch { return false; }
}

export function radarPins(value) {
  if (!Array.isArray(value) || value.length > maxSaved || new Set(value).size !== value.length || !value.every(radarMint)) {
    throw new Error('Check your saved mints.');
  }
  return value;
}

export function radarQuery(text) {
  const value = text.trim();
  if (radarMint(value)) return value;
  // Multiword names are opt-in; never forward a pasted instruction as a search.
  if (/^name:/i.test(value)) {
    const name = value.slice(5).trim();
    return name.length <= 31 && /^[a-zA-Z0-9._-]+(?: [a-zA-Z0-9._-]+){0,3}$/.test(name) ? `name:${name}` : null;
  }
  return /^\$?[a-zA-Z][a-zA-Z0-9._-]{0,11}$/.test(value) ? value.replace(/^\$/, '').toUpperCase() : null;
}

function endpoint(tab, query) {
  if (tab === 'recent') return '/tokens/v2/recent?limit=30';
  if (tab === 'trending') return '/tokens/v2/toptrending/1h?limit=60';
  if (tab === 'older' || tab === 'graduated') return '/tokens/v2/toptraded/24h?limit=100';
  if (tab === 'saved' && radarPins(query).length) return `/tokens/v2/search?query=${query.join(',')}`;
  if (tab === 'search' && query && radarQuery(query) === query) {
    return `/tokens/v2/search?query=${encodeURIComponent(query.replace(/^name:/, ''))}`;
  }
  throw new Error('Select a feed or enter one ticker or mint.');
}

// decimalJSON preserves the source digits, including scientific notation.
// Round references to 18 places. Never use display values as quote inputs.
function fixed(text, signed = false) {
  if (typeof text !== 'string') return null;
  const m = /^(-?)(\d{1,18})(?:\.(\d{1,36}))?(?:e([+-]?\d{1,2}))?$/i.exec(text);
  if (!m || (m[1] && !signed)) return null;
  const fraction = m[3] ?? '';
  const digits = BigInt(m[2] + fraction);
  const shift = 18n + BigInt(m[4] || 0) - BigInt(fraction.length);
  const value = shift < 0n ? round(digits, 10n ** -shift) : digits * 10n ** shift;
  if (value >= scale * scale || (digits && !value)) return null;
  return m[1] ? -value : value;
}

const count = text => typeof text === 'string' && /^(0|[1-9]\d{0,11})$/.test(text) ? Number(text) : null;
const authority = (key, disabled) => key || disabled === false ? 'Active' : disabled === true ? 'Disabled' : 'Unknown';
const sourceTime = (text, now) => {
  if (typeof text !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,9})?Z$/.test(text)) return null;
  const at = Date.parse(text.replace(/(\.\d{3})\d+Z$/, '$1Z'));
  return at > 0 && at <= now && new Date(at).toISOString().startsWith(text.slice(0, 19)) ? at : null;
};

export function radarRows(raw, tab, query, checked) {
  const tokens = decimalJSON(raw);
  if (!Array.isArray(tokens) || tokens.length > 100) throw new Error('Invalid token list');
  const wanted = tab === 'saved' ? radarPins(query) : tab === 'search' && radarMint(query) ? [query] : null;
  const rows = new Map();
  for (const t of tokens) {
    if (!radarMint(t?.id) || rows.has(t.id) || !tokenPrograms.has(t.tokenProgram)) continue;
    const symbol = cleanLabel(t.symbol, 18);
    const decimals = count(t.decimals);
    if (!symbol || decimals == null || decimals > 18) continue;
    const launchpad = cleanLabel(t.launchpad, 32), name = cleanLabel(t.name, 64);
    if (wanted) {
      if (!wanted.includes(t.id)) continue;
    } else if (tab === 'search') {
      if (query.startsWith('name:') ? !name || name.toUpperCase() !== query.slice(5).toUpperCase() :
        symbol.replace(/^\$/, '').toUpperCase() !== query) continue;
    } else if (!launchpad && !(Array.isArray(t.tags) && t.tags.includes('meme'))) continue;
    const a = t.audit ?? {}, hour = t.stats1h ?? {};
    const holders = fixed(a.topHoldersPercentage), buys = fixed(hour.buyVolume), sells = fixed(hour.sellVolume);
    const score = fixed(t.organicScore), creator = fixed(a.devBalancePercentage);
    const updated = sourceTime(t.updatedAt, checked);
    const pool = sourceTime(t.firstPool?.createdAt, updated);
    // The first and graduation pools can differ. Never derive curve status from a launchpad.
    const poolId = id => id !== t.id && radarMint(id) ? id : null;
    const address = poolId(t.graduatedPool);
    const at = sourceTime(t.graduatedAt, updated);
    const graduated = launchpad && pool && at >= pool && address ? at : null;
    if (tab === 'older' && (!pool || checked - pool < 30 * day || staleToken({ updated }, checked))) continue;
    if (tab === 'graduated' && (!graduated || checked - graduated > 7 * day || staleToken({ updated }, checked))) continue;
    rows.set(t.id, {
      mint: t.id, program: t.tokenProgram, symbol, decimals, checked, name: name || symbol, launchpad: launchpad || null,
      icon: typeof t.icon === 'string' && artwork.test(t.icon) ? t.icon : null,
      pool, updated, graduated, created: sourceTime(t.createdAt, updated), cap: fixed(t.mcap),
      firstPoolId: pool ? poolId(t.firstPool.id) : null, graduatedPoolId: graduated ? address : null,
      creator: creator != null && creator <= 100n * scale ? creator : null,
      price: fixed(t.usdPrice), liquidity: fixed(t.liquidity), move: fixed(hour.priceChange, true),
      volume: buys != null && sells != null ? buys + sells : null, buys: count(hour.numBuys), sells: count(hour.numSells),
      holders: count(t.holderCount), concentration: holders != null && holders <= 100n * scale ? holders : null,
      mintControl: authority(t.mintAuthority, a.mintAuthorityDisabled),
      freezeControl: authority(t.freezeAuthority, a.freezeAuthorityDisabled),
      score: score != null && score <= 100n * scale ? score : null,
      // Jupiter documents the presence of isSus as the signal, not its value.
      flagged: Object.hasOwn(a, 'isSus'), verified: typeof t.isVerified === 'boolean' ? t.isVerified : null,
    });
  }
  if (wanted) return wanted.map(id => rows.get(id)).filter(Boolean);
  const result = [...rows.values()];
  return tab === 'graduated' ? result.sort((a, b) => b.graduated - a.graduated) : result;
}

export const staleToken = (row, now) => !row.updated || now < row.updated || now - row.updated >= 300_000;
// Keep mint identity, source times and any warning, never stale market or audit claims.
export function currentToken(row, now) {
  if (!staleToken(row, now)) return row;
  return { ...row, verified: null, pool: null, graduated: null, created: null, cap: null, creator: null,
    firstPoolId: null, graduatedPoolId: null,
    price: null, liquidity: null, move: null, volume: null,
    buys: null, sells: null, holders: null, concentration: null, score: null, mintControl: 'Unknown', freezeControl: 'Unknown' };
}
export const radarPercent = (value, signed = true) => value == null ? 'Unknown' : percent(value, 100n * scale, signed);

export function radarPrice(value) {
  if (value == null) return 'Unknown';
  if (value === 0n || value >= scale) return price(value);
  if (value < scale / 10n ** 12n) return '<$0.000000000001';
  // Four significant digits, even for tokens several zeros past the decimal.
  const divisor = 10n ** BigInt(value.toString().length - 4);
  return '$' + baseUnitsToDecimalString(round(value, divisor) * divisor, 18);
}

// Jupiter keyless token and swap GETs share one 30 requests/minute bucket.
let queue = Promise.resolve(), nextRead = 0, blockedUntil = 0;
function read(path, signal) {
  const job = queue.then(async () => {
    signal.throwIfAborted();
    if (Date.now() < blockedUntil) throw new Error(rateError);
    const delay = nextRead - Date.now();
    if (delay > 0) await new Promise(resolve => setTimeout(resolve, Math.min(delay, 2100)));
    signal.throwIfAborted();
    nextRead = Date.now() + 2100;
    try { return await marketText(host + path, signal); }
    catch (error) {
      if (error.message !== 'Rate limited') throw error;
      blockedUntil = Date.now() + 60_000;
      throw new Error(rateError);
    }
  });
  queue = job.catch(() => {});
  return job;
}

export async function loadRadar(tab, query, signal) {
  const raw = await read(endpoint(tab, query), signal);
  const checked = Date.now();
  return { checked, rows: radarRows(raw, tab, query, checked) };
}

// Chart prices are display-only. A paper position always uses the exact Swap V2 quantity.
export function radarCandles(raw, range, checked) {
  const rows = decimalJSON(raw)?.candles;
  const { step, count } = chartWindows[range];
  const invalid = 'No recent candles for this range.';
  if (!Array.isArray(rows) || rows.length < 2 || rows.length > count) throw new Error(invalid);
  const candles = [];
  let previous = 0;
  for (const row of rows) {
    const time = countSeconds(row.time);
    const [open, high, low, close, volume] = [row.open, row.high, row.low, row.close, row.volume].map(v => fixed(v));
    if (!time || time <= previous || time > checked || volume == null ||
        ![open, high, low, close].every(value => value > 0n && value <= 1_000_000_000_000n * scale) ||
        high < open || high < close || low > open || low > close) throw new Error(invalid);
    previous = time;
    if (time >= checked - step * count) candles.push({ time, open, high, low, close, volume });
  }
  if (candles.length < 2 || checked - previous >= step * 2) throw new Error(invalid);
  return { checked, candles };
}

const countSeconds = seconds => count(seconds) * 1000;

export async function loadRadarCandles(mint, range) {
  if (!radarMint(mint) || !Object.hasOwn(chartWindows, range)) throw new Error('Invalid chart.');
  const { jupiter, count } = chartWindows[range];
  const checked = Date.now();
  const url = `https://datapi.jup.ag/v2/charts/${mint}?interval=${jupiter}&to=${checked}&candles=${count}&type=price&quote=usd`;
  return radarCandles(await marketText(url), range, checked);
}

export const validRadarUnits = value => typeof value === 'string' && /^[1-9]\d{0,19}$/.test(value) &&
  BigInt(value) <= 0xffffffffffffffffn;

function quote(raw, input, output, amount) {
  const q = JSON.parse(raw);
  if (q.inputMint !== input || q.outputMint !== output || q.inAmount !== amount ||
      q.mode !== 'ultra' || q.swapMode !== 'ExactIn' || q.transaction !== null || q.error != null || q.errorCode != null ||
      !validRadarUnits(q.outAmount) ||
      !['metis', 'jupiterz', 'dflow', 'okx'].includes(q.router)) throw new Error('Unverified quote');
  return { amount: q.outAmount, router: q.router };
}

async function leg(input, output, amount, signal, get) {
  signal.throwIfAborted();
  try {
    // Without a taker Jupiter returns a price only. No wallet or transaction endpoint.
    const path = `/swap/v2/order?inputMint=${input}&outputMint=${output}&amount=${amount}`;
    const raw = await get(path, signal);
    signal.throwIfAborted();
    return quote(raw, input, output, amount);
  } catch (error) {
    if (error.message === rateError || signal.aborted) throw error;
    const label = input === usd.address ? 'entry' : 'return';
    throw new Error(`No verified ${label} quote. The return is unknown, not zero.`);
  }
}

export async function exitPreview(mint, size, signal, get = read, clock = Date.now) {
  if (!radarMint(mint) || !exitSizes.includes(size)) throw new Error('Check the preview inputs.');
  const start = clock();
  const entry = await leg(usd.address, mint, String(decimalToBaseUnits(size, usd.decimals)), signal, get);
  const result = await quoteReturn(mint, size, entry.amount, signal, get, clock, start);
  return { ...result, routes: `${entry.router} / ${result.routes}` };
}

export async function quoteReturn(mint, size, tokenUnits, signal, get = read, clock = Date.now, start = clock()) {
  if (!radarMint(mint) || !exitSizes.includes(size) || !validRadarUnits(tokenUnits)) throw new Error('Invalid paper quantity.');
  const units = decimalToBaseUnits(size, usd.decimals);
  const back = await leg(mint, usd.address, tokenUnits, signal, get);
  const checked = clock();
  if (checked < start || checked - start >= exitLifetime) throw new Error('Preview expired. Check again.');
  const difference = BigInt(back.amount) - units;
  return {
    mint, size, checked, expires: start + exitLifetime, tokenUnits, routes: back.router,
    returned: baseUnitsToDecimalString(BigInt(back.amount), usd.decimals),
    difference: (difference > 0n ? '+' : '') + baseUnitsToDecimalString(difference, usd.decimals),
    change: percent(difference, units, true),
  };
}
