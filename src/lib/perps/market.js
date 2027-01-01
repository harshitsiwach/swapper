import { baseUnitsToDecimalString, decimalToBaseUnits } from '../amount.js';
import { chartWindows, money, round, scale } from '../market.js';

export const networks = {
  mainnet: 'https://api.hyperliquid.xyz',
  testnet: 'https://api.hyperliquid-testnet.xyz',
};
export const intervals = Object.fromEntries(Object.values(chartWindows).map(({ interval, step }) => [interval, step]));
export const freshness = 15000;
export const leverages = [1, 2, 3, 5];
export const feeRate = 45n * scale / 100000n;
export const decimal = n => baseUnitsToDecimalString(n, 18);
export const abs = n => n < 0n ? -n : n;
export const ceil = (n, d) => (n + d - 1n) / d;
export const usd = n => (n < 0n ? '-' : '') + money(round(abs(n) * 100n, scale));
export const signedUSD = n => (n > 0n ? '+' : '') + usd(n);
export const validCoin = coin => typeof coin === 'string' && /^[A-Za-z0-9]{1,16}$/.test(coin);
export const xyzCoin = coin => typeof coin === 'string' && /^xyz:[A-Za-z0-9]{1,16}$/.test(coin);
export const recent = (time, now, ttl = freshness) =>
  Number.isSafeInteger(time) && time <= now + 1500 && now - time < ttl;

export const marketClasses = ['All', 'Crypto', 'Stocks', 'FX', 'Memes', 'Pre-IPO', 'Indices', 'Commodities'];
const categoryNames = new Map([
  ['stock', 'Stocks'], ['stocks', 'Stocks'], ['indices', 'Indices'], ['preipo', 'Pre-IPO'],
  ['commodities', 'Commodities'], ['fx', 'FX'], ['forex', 'FX'], ['crypto', 'Crypto'],
]);
// A discovery filter on listed contracts only. A Solana ticker cannot identify a perp.
const memeContracts = new Set(['DOGE', 'kPEPE', 'kSHIB', 'kBONK', 'WIF', 'kFLOKI', 'BOME', 'POPCAT',
  'TURBO', 'BRETT', 'kNEIRO', 'GOAT', 'MOODENG', 'PURR', 'PENGU', 'FARTCOIN', 'TRUMP', 'MELANIA', 'USELESS']);

export function parseCategories(pairs) {
  ensure(Array.isArray(pairs) && pairs.length <= 5000);
  const labels = new Map();
  for (const pair of pairs) {
    if (!Array.isArray(pair) || pair.length !== 2 || !xyzCoin(pair[0]) || typeof pair[1] !== 'string') continue;
    const label = categoryNames.get(pair[1].toLowerCase());
    if (label) labels.set(pair[0], label);
  }
  return labels;
}

export function matchesClass(coin, category, labels) {
  if (category === 'All') return true;
  if (category === 'Memes') return memeContracts.has(coin);
  return xyzCoin(coin) ? labels?.get(coin) === category : category === 'Crypto' && validCoin(coin);
}

export function ensure(valid, message = 'Incomplete Hyperliquid data. Refresh and try again.') {
  if (!valid) throw new Error(message);
}

export function units(raw) {
  ensure(typeof raw === 'string' && /^-?\d{1,24}(?:\.\d{1,18})?$/.test(raw));
  return raw.startsWith('-') ? -decimalToBaseUnits(raw.slice(1), 18) : decimalToBaseUnits(raw, 18);
}

export function positive(raw) {
  const n = units(raw);
  ensure(n > 0n);
  return n;
}

// HyperCore returns decimal strings. Only sizes of arrays, timestamps and
// drawing coordinates use Number. Never round an order to a display price.
export function priceLabel(n) {
  if (abs(n) >= 1000n * scale) return usd(n);
  const step = 10n ** BigInt(Math.max(0, String(abs(n)).length - 6));
  const [whole, fraction = ''] = decimal(round(abs(n), step) * step).split('.');
  return `$${whole}.${fraction.padEnd(2, '0')}`;
}

export function fundingLabel(rate) {
  return `${rate > 0n ? '+' : ''}${decimal(rate * 100n)}%`;
}

export async function info(network, query) {
  ensure(Object.hasOwn(networks, network));
  const response = await fetch(`${networks[network]}/info`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(query),
    cache: 'no-store', credentials: 'omit', redirect: 'error', referrerPolicy: 'no-referrer',
    signal: AbortSignal.timeout(8000),
  });
  ensure(response.ok, response.status === 429 ? 'Hyperliquid is busy. Wait a minute, then retry.' :
    'Cannot reach Hyperliquid. Check your connection and retry.');
  return response.json();
}

// Resolve the asset index before filtering. Builder indices are negative local
// identifiers, never asset IDs that can be sent to the exchange.
export function parseMarkets(data, network, checked, xyz = false) {
  const [meta, contexts] = data;
  ensure(Object.hasOwn(networks, network) && (!xyz || network === 'mainnet') && meta?.collateralToken === 0 &&
    Array.isArray(meta.universe) && meta.universe.length <= 2000 && Array.isArray(contexts) && meta.universe.length === contexts.length);
  const tables = new Map(meta.marginTables);
  ensure(!meta.marginTables || tables.size === meta.marginTables.length);
  const rows = new Map();
  const names = new Set();
  meta.universe.forEach(({ name: coin, szDecimals: decimals, maxLeverage: max, marginTableId, isDelisted }, id) => {
    if ((isDelisted !== undefined && isDelisted !== false) || !(xyz ? xyzCoin(coin) : validCoin(coin))) return;
    ensure(!names.has(coin));
    names.add(coin);
    const ctx = contexts[id];
    if (!ctx || !Number.isInteger(marginTableId) || !Number.isInteger(decimals) || decimals < 0 || decimals > 6 ||
        !Number.isInteger(max) || max < 1 || max > 100) return;
    try {
      positive(ctx.midPx);
      const tiers = tables.get(marginTableId)?.marginTiers;
      if (tables.has(marginTableId)) {
        if (!Array.isArray(tiers) || tiers[0]?.maxLeverage !== max || units(tiers[0].lowerBound) !== 0n) return;
      } else if (marginTableId !== max) return;
      const row = {
        network, checked, coin, id: xyz ? -id - 1 : id, decimals, max,
        nextTier: tiers?.length > 1 ? positive(tiers[1].lowerBound) : null,
        mark: positive(ctx.markPx), oracle: positive(ctx.oraclePx), previous: positive(ctx.prevDayPx),
        funding: units(ctx.funding), interest: units(ctx.openInterest), volume: units(ctx.dayNtlVlm),
      };
      if (row.volume >= 0n && row.interest >= 0n && abs(row.funding) <= scale) rows.set(coin, row);
    } catch { /* An instrument without a complete context is not tradable. */ }
  });
  ensure(rows.size);
  return rows;
}

export function parseBook(data, coin, network, now) {
  // Unlike the UI's periodic clock, the receipt time cannot lag a valid book.
  ensure(data?.coin === coin && data.time <= now && recent(data.time, now) && data.levels?.length === 2,
    'The order book is stale or unavailable. Check your clock and retry.');
  const [bids, asks] = data.levels.map((side, i) => {
    ensure(Array.isArray(side) && side.length && side.length <= 20);
    const orders = side.map(level => ({ px: positive(level.px), size: positive(level.sz) }));
    ensure(orders.every((level, n) => !n || (i ? level.px > orders[n - 1].px : level.px < orders[n - 1].px)));
    return orders;
  });
  ensure(bids[0].px < asks[0].px);
  return { coin, network, time: data.time, bids, asks };
}

export async function loadMarkets(network, paper = false) {
  ensure(!paper || network === 'mainnet');
  const checked = Date.now();
  const native = info(network, { type: 'metaAndAssetCtxs' }).then(data => parseMarkets(data, network, checked));
  if (!paper) return { rows: await native, checked };
  const builder = info(network, { type: 'metaAndAssetCtxs', dex: 'xyz' })
    .then(data => parseMarkets(data, network, checked, true));
  const [core, xyz] = await Promise.all([native.catch(() => []), builder.catch(() => [])]);
  const rows = new Map([...core, ...xyz]);
  ensure(rows.size);
  return { rows, checked };
}

export async function loadBook(network, coin, paper = false) {
  const checked = Date.now();
  ensure(validCoin(coin) || (paper && network === 'mainnet' && xyzCoin(coin)));
  const book = parseBook(await info(network, { type: 'l2Book', coin }), coin, network, Date.now());
  return { ...book, checked };
}

export async function loadCandles(network, coin, interval, count = 72) {
  ensure((validCoin(coin) || (network === 'mainnet' && xyzCoin(coin))) && Object.hasOwn(intervals, interval));
  const checked = Date.now(), step = intervals[interval];
  const req = { coin, interval, startTime: checked - step * count, endTime: checked };
  const rows = await info(network, { type: 'candleSnapshot', req });
  ensure(Array.isArray(rows) && rows.length >= 2 && rows.length <= count + 2);
  const candles = rows.map(({ s, i, t, o, h, l, c, v }, index) => {
    const open = positive(o), high = positive(h), low = positive(l), close = positive(c), volume = units(v);
    ensure(s === coin && i === interval && Number.isSafeInteger(t) && t >= req.startTime - step &&
      t <= checked && (!index || t > rows[index - 1].t) && volume >= 0n &&
      high >= open && high >= close && low <= open && low <= close);
    return { time: t, open, high, low, close, volume };
  });
  ensure(checked - candles.at(-1).time < step * 2);
  return { candles, checked };
}

export function checkedBook(market, book, now) {
  ensure(market && book && book.coin === market.coin && book.network === market.network &&
    recent(book.time, now) && recent(market.checked, now), 'Prices expired. Refresh the market before reviewing.');
  ensure(abs(market.mark - market.oracle) * 100n <= market.oracle * 3n,
    'Mark and oracle differ by more than 3%. Wait for prices to converge.');
  const bid = book.bids[0].px, ask = book.asks[0].px;
  ensure(bid * 1000n >= market.mark * 995n && ask * 1000n <= market.mark * 1005n,
    'The spread is too wide. Wait for a tighter market.');
}

// Stay inside the reviewed 0.50% collar. Five significant figures, at most
// 6 - szDecimals fractional digits. Integral prices are always permitted.
export function limitPrice({ mark, decimals }, buy) {
  const bound = buy ? mark * 1005n / 1000n : ceil(mark * 995n, 1000n);
  const places = Math.max(0, Math.min(6 - decimals, 5 + 18 - String(bound).length));
  const tick = scale / 10n ** BigInt(places);
  return (buy ? bound / tick : ceil(bound, tick)) * tick;
}

export function ticket(market, book, { side, budget, leverage, closeSize, rate = feeRate }, now, paper = false) {
  checkedBook(market, book, now);
  const { coin, decimals, mark, max, network } = market;
  const closing = closeSize !== undefined;
  ensure((validCoin(coin) || (paper && xyzCoin(coin))) && (!paper || (network === 'mainnet' && rate === feeRate)));
  ensure(['long', 'short'].includes(side) && Number.isInteger(leverage) && leverage > 0 && leverage <= 100 &&
    (leverage <= max || (paper && closing)), 'Check the current leverage limit.');
  const buy = (side === 'long') !== closing;
  const limit = limitPrice(market, buy);
  const lot = scale / 10n ** BigInt(decimals);
  const lev = BigInt(leverage);
  let size = closeSize;
  if (!closing) {
    ensure(paper || leverages.includes(leverage), 'Choose a supported leverage.');
    ensure(typeof budget === 'string' && /^\d{1,4}(?:\.\d{1,2})?$/.test(budget) &&
      units(budget) >= 10n * scale && units(budget) <= 1000n * scale, 'Use $10 to $1,000 of margin, up to two decimals.');
    // Reserve enough for a buy at the limit. A short can get price improvement
    // above the bid, so check its size against live buying power separately.
    const reference = buy ? limit : mark > book.bids[0].px ? mark : book.bids[0].px;
    size = units(budget) * lev * scale / reference / lot * lot;
    ensure(size * limit >= 10n * scale * scale && size * mark >= 10n * scale * scale,
      'Increase margin. Hyperliquid needs at least $10 after lot rounding.');
    ensure(!market.nextTier || size * limitPrice(market, true) < market.nextTier * scale,
      'This order reaches a higher margin tier. Reduce the size.');
  }
  ensure(size > 0n && size % lot === 0n && limit > 0n);
  const { price, notional } = sweep(book, buy, size, limit);
  return {
    coin, id: market.id, network, decimals, max, nextTier: market.nextTier, side, leverage, closing, buy, mark, price, limit, size,
    notional, margin: ceil(notional, lev), fee: ceil(notional * rate, scale), rate, time: book.time,
    expires: Math.min(market.checked, book.time) + freshness,
  };
}

function sweep(book, buy, size, limit) {
  let left = size, cost = 0n;
  for (const level of buy ? book.asks : book.bids) {
    if (!left || (buy ? level.px > limit : level.px < limit)) break;
    const fill = left < level.size ? left : level.size;
    cost += fill * level.px;
    left -= fill;
  }
  ensure(!left, 'Not enough depth within 0.50% of mark. Try a smaller size or wait.');
  return { price: buy ? ceil(cost, size) : cost / size, notional: ceil(cost, scale) };
}

// Recheck the original size and limit against a newer book. Never resize a
// reviewed order, chase the market, or loosen the user's price protection.
export function reprice(quote, row, book, now) {
  checkedBook(row, book, now);
  ensure(now < quote.expires && quote.network === row.network && quote.id === row.id &&
    quote.coin === row.coin && quote.decimals === row.decimals && quote.max === row.max && quote.nextTier === row.nextTier &&
    book.time >= quote.time && abs(row.mark - quote.mark) * 1000n <= quote.mark * 5n,
  'The market changed or the quote expired. Review a new price.');
  const current = limitPrice(row, quote.buy);
  const limit = (quote.buy ? current < quote.limit : current > quote.limit) ? current : quote.limit;
  const { price, notional } = sweep(book, quote.buy, quote.size, limit);
  return {
    ...quote, price, notional, mark: row.mark, time: book.time,
    margin: ceil(notional, BigInt(quote.leverage)), fee: ceil(notional * quote.rate, scale),
  };
}
