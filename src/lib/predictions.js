import { baseUnitsToDecimalString, decimalToBaseUnits } from './amount.js';
import { decimalJSON, marketText, round } from './market.js';

const gamma = 'https://gamma-api.polymarket.com/markets';
const clob = 'https://clob.polymarket.com';
const history = 'https://data-api.polymarket.com/v2/prices-history';
// Gamma tag IDs, not keyword matches against the question.
const topics = { Crypto: '21', Sports: '1', Politics: '2', Finance: '120', Economy: '100328', Tech: '1401', Culture: '596', Weather: '84' };
export const categories = ['All', 'Live', '5 min', '1 min', ...Object.keys(topics)];
export const shareSizes = [5, 10, 25, 50, 100];
export const picksKey = 'swapper-predictions-v1';
export const dollar = 1_000_000n;
const minute = 60_000;
const lifetime = 15_000;
const condition = /^0x[0-9a-f]{64}$/;
const slug = /^[a-z0-9][a-z0-9-]{0,229}$/;
const asset = /^[1-9]\d{0,77}$/;
const artwork = /^https:\/\/polymarket-upload\.s3\.us-east-2\.amazonaws\.com\/[a-zA-Z0-9._%+()-]{1,220}\.(?:png|jpe?g|webp)$/i;
const clean = (value, max) => typeof value === 'string' && value.trim() && value.length <= max &&
  !/[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(value);

function check(ok, message = 'Could not verify this market. Refresh and try again.') {
  if (!ok) throw new Error(message);
}

function micro(value) {
  check(typeof value === 'string' && /^\d{1,12}(?:\.\d{1,6})?$/.test(value));
  return decimalToBaseUnits(value, 6);
}

export const dollars = value => `${value < 0n ? '-' : ''}$${baseUnitsToDecimalString(value < 0n ? -value : value, 6)}`;
export const odds = value => `${baseUnitsToDecimalString(value, 4)}%`;
export const cents = value => value == null ? '--' : `${baseUnitsToDecimalString(value, 4)}c`;
export const sharesLabel = value => `${baseUnitsToDecimalString(value, 6)} shares`;
export const movement = value => `${value > 0n ? '+' : ''}${baseUnitsToDecimalString(value, 4)} pts`;
export const marketLink = market => {
  check(typeof market.slug === 'string' && slug.test(market.slug));
  return `https://polymarket.com/market/${market.slug}`;
};

function pair(values) {
  const list = typeof values === 'string' ? JSON.parse(values) : values;
  check(Array.isArray(list) && list.length === 2);
  return list;
}

function validate(m) {
  check(typeof m.id === 'string' && condition.test(m.id) && typeof m.slug === 'string' && slug.test(m.slug) && clean(m.question, 320) &&
    (m.context === '' || clean(m.context, 180)) && typeof m.restricted === 'boolean' && (m.source === null || clean(m.source, 320)) &&
    Array.isArray(m.names) && Array.isArray(m.assets) &&
    ['v1', 'v2'].includes(m.version) && pair(m.assets).every(t => typeof t === 'string' && asset.test(t)) &&
    m.assets[0] !== m.assets[1] && pair(m.names).every(n => clean(n, 72)) && m.names[0] !== m.names[1] &&
    Number.isSafeInteger(m.ends) && m.ends > 0 && m.ends < 253402300800000 && Number.isSafeInteger(m.start) && m.start >= 0 && m.start < m.ends &&
    typeof m.game === 'boolean' && (!m.start || !m.game) &&
    (m.rate === null || typeof m.rate === 'string' && /^\d{1,5}$/.test(m.rate) && BigInt(m.rate) <= 10000n));
  return m;
}

// Sports can have a scheduled start in endDate. Only the venue's in-play flag
// overrides it. A crypto round instead has a hard cut-off, even mid-swipe.
export const openAt = (m, now) => now >= m.start && (m.game || now < m.ends);
export const roundMinutes = m => m.start ? (m.ends - m.start) / minute : 0;
export const isLive = (m, now) => openAt(m, now) && (m.game || [1, 5].includes(roundMinutes(m)));
const statistic = raw => typeof raw === 'string' && /^\d{1,16}(?:\.\d{1,18})?$/.test(raw) ? decimalToBaseUnits(raw, 18) : null;

export function parseMarkets(rows, now) {
  check(Array.isArray(rows) && rows.length <= 64);
  const unique = new Map();
  for (const row of rows) {
    try {
      const event = row.events?.[0];
      if (row.active !== true || row.closed !== false || row.archived || row.acceptingOrders !== true ||
          row.enableOrderBook !== true || row.tradingEligible === false || event?.ended || event?.closed) continue;
      const tags = row.tags?.map(t => t.slug) ?? [];
      const names = pair(row.outcomes);
      const timed = tags.includes('crypto') && tags.includes('up-or-down');
      const start = timed ? Date.parse(row.eventStartTime ?? event?.startTime) : 0;
      if (timed) {
        check(start > 0 && names.includes('Up') && names.includes('Down'));
        if (event?.startTime) check(start === Date.parse(event.startTime));
      }
      const assets = pair(row.version === 'v2' ? row.positionIds : row.clobTokenIds);
      const prices = pair(row.outcomePrices).map(micro);
      check(prices.every(p => p >= 0n && p <= dollar) && prices[0] + prices[1] === dollar);
      const schedule = row.feeSchedule;
      const rate = row.feesEnabled === false ? '0' : row.feesEnabled === true && schedule?.exponent === '1' &&
        /^0(?:\.\d{1,4})?$/.test(schedule.rate) ? decimalToBaseUnits(schedule.rate, 4).toString() : null;
      const context = tags.includes('sports') && clean(event?.title, 180) && !row.question.includes(event.title) ? event.title : '';
      const m = validate({
        id: row.conditionId, slug: row.slug, question: row.question, version: row.version, names, assets, rate,
        context, restricted: row.restricted === true, source: clean(row.resolutionSource, 320) ? row.resolutionSource : null,
        start, ends: Date.parse(row.endDate), game: tags.includes('sports') && event?.live === true && event.ended === false,
      });
      if (!openAt(m, now) || unique.has(m.id)) continue;
      const delta = row.oneDayPriceChange;
      const change = typeof delta === 'string' && /^-?(?:1|0(?:\.\d{1,6})?)$/.test(delta) ?
        micro(delta.replace(/^-/, '')) * (delta.startsWith('-') ? -1n : 1n) : null;
      const topic = Object.keys(topics).find(key => row.tags?.some(t => t.id === topics[key])) ?? 'Other';
      unique.set(m.id, { ...m, topic, prices, change, volume: statistic(row.volume24hr), liquidity: statistic(row.liquidity),
        icon: typeof row.icon === 'string' && artwork.test(row.icon) ? row.icon : null,
        rules: typeof row.description === 'string' ? row.description.slice(0, 6000) : '' });
    } catch { /* One malformed or unsupported market cannot replace the other contracts. */ }
  }
  return [...unique.values()];
}

export async function loadPredictions(category, quick = false) {
  const checked = Date.now();
  const at = Math.floor(checked / 15000) * 15000;
  const params = new URLSearchParams({ active: 'true', closed: 'false', include_tag: 'true',
    order: 'volume24hr', ascending: 'false', limit: '32', start_date_max: new Date(at).toISOString() });
  const tag = quick ? topics.Crypto : category === 'Live' ? topics.Sports : topics[category];
  if (tag) params.set('tag_id', tag);
  if (quick) {
    params.set('end_date_min', new Date(at).toISOString());
    params.set('end_date_max', new Date(at + (category === '1 min' ? 1 : 5) * minute).toISOString());
  }
  const rows = parseMarkets(decimalJSON(await marketText(`${gamma}?${params}`)), Date.now());
  return { checked, rows: quick ? rows.filter(m => [1, 5].includes(roundMinutes(m))) : rows };
}

export const historyRanges = { '1H': 60, '1D': 300, '1W': 1800 };
export async function predictionHistory(token, range) {
  check(asset.test(token) && Object.hasOwn(historyRanges, range));
  const checked = Date.now();
  const step = historyRanges[range];
  const raw = await marketText(`${history}?token_id=${token}&interval=${range.toLowerCase()}&bucket_seconds=${step}`);
  const { data } = decimalJSON(raw);
  check(Array.isArray(data) && data.length <= 600);
  const points = [];
  const now = Date.now();
  for (const entry of data) {
    const time = Number(entry.timestamp) * 1000, price = micro(entry.price);
    check(Number.isSafeInteger(time) && time > (points.at(-1)?.time ?? 0) && time <= now && price <= dollar);
    points.push({ time, price });
  }
  check(points.length >= 2);
  return { checked, points };
}

function identity(m) {
  const { id, slug, question, context, version, names, assets, rate, start, ends, game, source, restricted } = m;
  return { id, slug, question, context, version, names, assets, rate, start, ends, game, source, restricted };
}

export function marketStatus(m, result) {
  check(result.condition_id === m.id && result.market_slug === m.slug && result.version === m.version &&
    result.question === m.question && Array.isArray(result.tokens) && result.tokens.length === 2);
  const tokens = m.assets.map((id, i) => result.tokens.find(t => t.token_id === id && t.outcome === m.names[i]));
  check(tokens.every(t => t && typeof t.winner === 'boolean'));
  if (result.closed === true && result.accepting_orders === false && tokens.filter(t => t.winner).length === 1) {
    return { winner: tokens.findIndex(t => t.winner), open: false };
  }
  return { open: result.active === true && result.closed === false && result.archived === false &&
    result.enable_order_book === true && result.accepting_orders === true && !tokens.some(t => t.winner) };
}

export async function checkPrediction(m) {
  validate(m);
  return marketStatus(m, decimalJSON(await marketText(`${clob}/markets/${m.id}`)));
}

// The CLOB verifies identity and order acceptance but not the current fee
// schedule or whether a game is still in play. Never extend an old listing.
async function currentListing(m) {
  const params = new URLSearchParams({ condition_ids: m.id, include_tag: 'true', limit: '1',
    start_date_max: new Date(Math.floor(Date.now() / 5000) * 5000).toISOString() });
  const raw = decimalJSON(await marketText(`${gamma}?${params}`));
  const current = parseMarkets(raw, Date.now())[0];
  check(current && JSON.stringify(identity(current)) === JSON.stringify(identity(m)),
    'Market terms changed or trading paused. Reopen the market.');
  return current;
}

// Only on an explicit handoff request. Do not proxy, persist or expose the response's IP or location.
export async function venueAccess(m) {
  const checked = Date.now();
  check(openAt(validate(m), checked), 'This market has ended.');
  const [status, region] = await Promise.all([checkPrediction(m), marketText('https://polymarket.com/api/geoblock'), currentListing(m)]);
  const { blocked } = JSON.parse(region);
  check(typeof blocked === 'boolean');
  return { checked, available: !blocked && status.open && openAt(m, Date.now()) };
}

export function parseDepth(m, side, raw, now) {
  const time = Number(raw.timestamp);
  check(raw.market === m.id && raw.asset_id === m.assets[side] &&
    Number.isSafeInteger(time) && time > 0 && String(time) === raw.timestamp &&
    time <= now && now - time < lifetime, 'No fresh order book. Try another market or refresh.');
  const tick = micro(raw.tick_size), minimum = micro(raw.min_order_size);
  check(tick > 0n && minimum > 0n);
  function best(rows, asks) {
    check(Array.isArray(rows) && rows.length <= 2000);
    let top = null;
    for (const row of rows) {
      const price = micro(row.price), size = micro(row.size);
      check(price > 0n && price < dollar && price % tick === 0n && size > 0n);
      if (!top || (asks ? price < top.price : price > top.price)) top = { price, size };
    }
    return top;
  }
  const ask = best(raw.asks, true), bid = best(raw.bids, false);
  check(!ask || !bid || bid.price < ask.price);
  return { id: m.id, token: raw.asset_id, time, ask, bid, minimum };
}

export async function predictionDepth(m, side) {
  validate(m);
  check(side === 0 || side === 1);
  const checked = Date.now();
  const [status, text, clock, listing] = await Promise.all([checkPrediction(m), marketText(`${clob}/book?token_id=${m.assets[side]}`),
    marketText(`${clob}/time`), currentListing(m)]);
  const now = Date.now(), venue = Number(clock) * 1000;
  check(Number.isSafeInteger(venue) && venue >= now - 5000 && venue <= now + 1000, 'Check your clock and refresh.');
  check(status.open && openAt(m, now) && openAt(m, venue), 'This market is not accepting orders.');
  return { ...parseDepth(m, side, decimalJSON(text), now), checked, listing };
}

// A lightweight tick is for plotting only. It has no market-status, fee or
// venue-clock validation and must never replace predictionDepth for a trade.
export async function roundTick(m, side) {
  const checked = Date.now();
  check([1, 5].includes(roundMinutes(m)) && openAt(m, checked) && [0, 1].includes(side));
  const raw = await marketText(`${clob}/book?token_id=${m.assets[side]}`);
  return { checked, book: parseDepth(m, side, decimalJSON(raw), Date.now()) };
}

export function appendMidpoint(points, m, token, book, now) {
  if (!book?.bid || !book.ask || book.id !== m.id || book.token !== token || !m.assets.includes(token) ||
      ![1, 5].includes(roundMinutes(m)) || !openAt(m, now) || !openAt(m, book.time) ||
      now < book.time || now - book.time >= 5000 || book.time <= (points.at(-1)?.time ?? 0)) return points;
  return [...points.slice(-359), { time: book.time, price: round(book.bid.price + book.ask.price, 2n), midpoint: true }];
}

export function roundSeries(m, history, ticks) {
  const cutoff = ticks[0]?.time ?? m.ends;
  return [...history.filter(p => p.time >= m.start && p.time < cutoff), ...ticks];
}

export function predictionScenario(pick, chance) {
  check(Number.isInteger(chance) && chance >= 0 && chance <= 100 && shareSizes.includes(pick.shares));
  const count = BigInt(pick.shares);
  // For an exit, compare holding to resolution against taking the net bid now.
  return { threshold: (pick.amount + count - 1n) / count,
    difference: count * BigInt(chance) * dollar / 100n - pick.amount };
}

// Polymarket's estimated taker fee rounds to five decimal places.
function takerFee(quantity, price, rate) {
  return round(quantity * price * (dollar - price) * BigInt(rate), dollar * 100000n) * 10n;
}

// Reserve whole shares at one displayed level. Never extrapolate liquidity.
export function pricePick(m, side, shares, buying, depth, now) {
  check(shareSizes.includes(shares) && [0, 1].includes(side) && m.assets[side] === depth.token && depth.id === m.id);
  check(m.rate !== null, 'Unverified fee schedule. Choose another market.');
  const expires = Math.min(depth.time + lifetime, m.game ? Infinity : m.ends);
  check(openAt(m, now) && now >= depth.time && now < expires, 'Review expired. Check the price again.');
  check(depth.ask, 'No sellers for this outcome. Refresh when both bids and asks are available.');
  check(depth.bid, 'No buyers for this outcome. Refresh when both bids and asks are available.');
  const level = buying ? depth.ask : depth.bid;
  const quantity = BigInt(shares);
  check(depth.minimum <= quantity * dollar, `Minimum ${sharesLabel(depth.minimum)}. ` +
    (buying ? 'Choose a larger size.' : 'This position is too small to sell.'));
  check(level.size >= quantity * dollar, buying ? 'Not enough shares at the best price. Try a smaller size or refresh.' :
    'Not enough bids at the best price to sell all shares. Refresh or wait for a result.');
  const price = level.price;
  const fee = takerFee(quantity, price, m.rate);
  return { market: identity(m), side, shares, buying, price, fee, minimum: depth.minimum, time: depth.time, expires,
    amount: price * quantity + (buying ? fee : -fee) };
}

export function verifyPick(review, depth, now) {
  const { market, side, shares, buying } = review;
  check(now < review.expires && now >= review.time, 'Review expired. Check the price again.');
  const next = pricePick(market, side, shares, buying, depth, now);
  check(next.time >= review.time && next.price === review.price, 'The price changed. Review the new price.');
  check(next.minimum === review.minimum && next.amount === review.amount, 'The terms changed. Review the new price.');
}

export function restorePicks(rows) {
  check(Array.isArray(rows) && rows.length <= 48);
  const active = new Set(), entries = new Set();
  for (const row of rows) {
    const m = validate(row.market);
    const key = `${m.id}:${row.opened}`;
    check(!entries.has(key));
    entries.add(key);
    check(typeof row.cost === 'string' && shareSizes.includes(row.shares) && [0, 1].includes(row.side) && Number.isSafeInteger(row.opened) &&
      row.opened > 0 && row.opened < 253402300800000 && openAt(m, row.opened) &&
      /^[1-9]\d{0,9}$/.test(row.cost) && BigInt(row.cost) <= BigInt(row.shares) * dollar);
    if (row.entryPrice != null || row.entryFee != null) {
      check(m.rate !== null && typeof row.entryPrice === 'string' && /^[1-9]\d{0,5}$/.test(row.entryPrice));
      const price = BigInt(row.entryPrice), quantity = BigInt(row.shares);
      const fee = takerFee(quantity, price, m.rate);
      check(row.entryFee === String(fee) && row.cost === String(price * quantity + fee));
    }
    if (row.result == null) {
      check(!active.has(m.id) && row.returned == null);
      active.add(m.id);
    } else {
      check(['Won', 'Lost', 'Sold'].includes(row.result) && typeof row.returned === 'string' && /^\d{1,10}$/.test(row.returned) &&
        BigInt(row.returned) <= BigInt(row.shares) * dollar &&
        (row.result !== 'Won' || BigInt(row.returned) === BigInt(row.shares) * dollar) &&
        (row.result !== 'Lost' || BigInt(row.returned) === 0n));
    }
  }
  check(active.size <= 24, 'You have 24 open predictions. Check a result first.');
  check(rows.length - active.size <= 24);
  return rows;
}

export function recordPick(rows, review, now) {
  const { market, side, shares, buying, amount } = review;
  check(now >= review.time && now < review.expires);
  if (buying) return restorePicks([{ market, side, shares, cost: String(amount), opened: now,
    entryPrice: String(review.price), entryFee: String(review.fee) }, ...rows]);
  const held = rows.find(p => !p.result && p.market.id === market.id);
  check(held && held.market.assets[held.side] === market.assets[side] && held.shares === shares);
  return closePick(rows, held, 'Sold', amount);
}

export function settlePick(rows, held, winner) {
  check([0, 1].includes(winner));
  const won = winner === held.side;
  return closePick(rows, held, won ? 'Won' : 'Lost', won ? BigInt(held.shares) * dollar : 0n);
}

function closePick(rows, held, result, returned) {
  check(rows.includes(held) && !held.result);
  return restorePicks([...rows.filter(p => p !== held && !p.result),
    { ...held, result, returned: String(returned) }, ...rows.filter(p => p.result).slice(0, 23)]);
}
