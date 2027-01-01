import { decimalToBaseUnits } from './amount.js';
import { getAssetById } from './assets.js';
import { cleanLabel, feedExpiry, headlineLifetime, parseHeadlines } from './headlines.js';

export { articleURL } from './headlines.js';
export const markets = ['bitcoin.btc', 'ethereum.eth', 'solana.sol', 'bsc.bnb', 'ethereum.usdc', 'ethereum.usdt']
  .map(id => getAssetById(id));
export const symbols = markets.map(m => m.ticker);
export function marketName(word) {
  const aliases = { bitcoin: 'BTC', ether: 'ETH', ethereum: 'ETH', solana: 'SOL', tether: 'USDT' };
  const name = aliases[word.toLowerCase()] || word.toUpperCase();
  return symbols.includes(name) ? name : null;
}

export const periods = { day: '1D', week: '1W', month: '1M', year: '1Y' };
export const chartWindows = {
  '1H': { interval: '1m', step: 60000, count: 60, jupiter: '1_MINUTE' },
  '1D': { interval: '15m', step: 900000, count: 96, jupiter: '15_MINUTE' },
  '1W': { interval: '1h', step: 3600000, count: 168, jupiter: '1_HOUR' },
  '1M': { interval: '4h', step: 14400000, count: 180, jupiter: '4_HOUR' },
  '1Y': { interval: '1d', step: 86400000, count: 365, jupiter: '1_DAY' },
};
export const duration = period => ({ day: 1, week: 7, month: 30, year: 365 })[period] * 86_400_000;
export const scale = 10n ** 18n;
export const round = (n, d) => (n + d / 2n) / d;
export const sources = {
  prices: ['Coinbase', 'https://www.coinbase.com/explore'],
  sentiment: ['Alternative.me', 'https://alternative.me/crypto/fear-and-greed-index/'],
  trending: ['Data provided by CoinGecko', 'https://www.coingecko.com/en/api'],
  volume: ['Data provided by CoinGecko', 'https://www.coingecko.com/en/api'],
  tvl: ['DefiLlama', 'https://defillama.com/chains'],
  news: ['CoinDesk and Decrypt'],
};
const coins = { bitcoin: 'BTC', ethereum: 'ETH', solana: 'SOL', binancecoin: 'BNB', 'usd-coin': 'USDC', tether: 'USDT' };
const networks = ['Ethereum', 'Solana', 'BSC', 'Base', 'Arbitrum', 'Bitcoin'];
export const urls = {
  rates: 'https://api.coinbase.com/v2/exchange-rates?currency=USD',
  sentiment: 'https://api.alternative.me/fng/?limit=2',
  trending: 'https://api.coingecko.com/api/v3/search/trending',
  volume: `https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&ids=${Object.keys(coins).join(',')}`,
  tvl: 'https://api.llama.fi/v2/chains',
};
export const historyURL = (symbol, period) => `https://api.coinbase.com/v2/prices/${symbol}-USD/historic?period=${period}`;
const cache = new Map();
const pending = new Map();

export const clock = ms => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
export const stamp = ms => new Date(ms).toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });

// Financial quantities stay integers. Only timestamps, ranks and screen coordinates use Number.
export function money(cents) {
  const n = cents < 0n ? -cents : cents;
  return `${cents < 0n ? '-' : ''}$${(n / 100n).toLocaleString('en-US')}.${String(n % 100n).padStart(2, '0')}`;
}

export function price(value) {
  if (value >= 10n * scale) return money(round(value * 100n, scale));
  const tiny = round(value, 10n ** 10n);
  if (!tiny && value) return '<$0.00000001';
  return `$${tiny / 100000000n}.${String(tiny % 100000000n).padStart(8, '0').replace(/(?<=\d\d)0+$/, '')}`;
}

export function compact(value) {
  for (const [n, unit] of [[12, 'T'], [9, 'B'], [6, 'M'], [3, 'K'], [0, '']]) {
    const divisor = 10n ** BigInt(n) * scale;
    if (value >= divisor || n === 0) return money(round(value * 100n, divisor)) + unit;
  }
}

export function percent(n, d, signed = false) {
  const bps = round((n < 0n ? -n : n) * 10000n, d);
  const sign = n < 0n ? '-' : n > 0n && signed ? '+' : '';
  return sign + (n && !bps ? '<0.01%' : `${bps / 100n}.${String(bps % 100n).padStart(2, '0')}%`);
}

function check(ok) {
  if (!ok) throw new Error('Incomplete or stale public data');
}
function amount(raw) {
  check(typeof raw === 'string' && /^\d{1,16}(?:\.\d{1,18})?$/.test(raw));
  const value = decimalToBaseUnits(raw, 18);
  check(value > 0n);
  return value;
}

export function historyPoints(data, symbol, period, now) {
  const window = duration(period);
  check(data?.base === symbol && data.currency === 'USD' && Array.isArray(data.prices) && data.prices.length <= 1000);
  const points = new Map();
  for (const row of data.prices) {
    const time = Number(row.time) * 1000, value = amount(row.price);
    check(Number.isSafeInteger(time) && time <= now && (!points.has(time) || points.get(time) === value));
    if (time >= now - window) points.set(time, value);
  }
  const sorted = Array.from(points, ([time, value]) => ({ time, value })).sort((a, b) => a.time - b.time);
  check(sorted.length >= 2 && sorted.at(-1).time - sorted[0].time >= window * 0.9 && now - sorted.at(-1).time <= window / 20);
  return sorted;
}

export function reading(symbol, points, historyChecked = points.at(-1).time) {
  const first = points[0], last = points.at(-1);
  let high = first, low = first, dip = [0n, 1n];
  for (const point of points) {
    if (point.value > high.value) high = point;
    if (point.value < low.value) low = point;
    const loss = high.value - point.value;
    if (loss * dip[1] > dip[0] * high.value) dip = [loss, high.value];
  }
  return { symbol, points, historyChecked, first, last, high, low, dip, change: [last.value - first.value, first.value],
    range: [high.value - low.value, first.value] };
}

export const metric = (row, lens) => percent(...row[lens], lens === 'change');
export function summary(rows, expected, lens) {
  if (rows.length !== expected) return `${rows.length} of ${expected} markets available. No ranking until all prices are fresh.`;
  const best = rows.reduce((a, b) => b[lens][0] * a[lens][1] > a[lens][0] * b[lens][1] ? b : a);
  const result = metric(best, lens);
  const label = { change: 'change', dip: 'peak-to-trough drop', range: 'high-low range' }[lens];
  if (expected === 1) return `${best.symbol} ${label}: ${result}. Low ${price(best.low.value)}, high ${price(best.high.value)}.`;
  const ties = rows.filter(row => metric(row, lens) === result).length;
  const who = ties > 1 ? `${ties} markets share` : `${best.symbol} had`;
  const breadth = `${rows.filter(row => row.change[0] > 0n).length} of ${expected} rose.`;
  return `${who} the ${lens === 'change' ? 'highest return' : `largest ${label}`}: ${result}.` +
    (lens === 'change' ? ` ${breadth}` : '');
}

export async function marketText(url, signal) {
  const controller = new AbortController();
  const cancel = () => controller.abort();
  if (signal?.aborted) cancel();
  signal?.addEventListener('abort', cancel);
  const timer = setTimeout(() => controller.abort(), 12000);
  try {
    const response = await fetch(url, { signal: controller.signal, redirect: 'error', cache: 'no-store',
      credentials: 'omit', referrerPolicy: 'no-referrer' });
    if (response.status === 429) throw new Error('Rate limited');
    check(response.ok);
    const reader = response.body.getReader(), decoder = new TextDecoder('utf-8', { fatal: true });
    let result = '', bytes = 0;
    for (;;) {
      const { value, done } = await reader.read();
      if (done) return result + decoder.decode();
      bytes += value.byteLength;
      if (bytes > 512000) { controller.abort(); throw new Error('Feed is too large'); }
      result += decoder.decode(value, { stream: true });
    }
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort', cancel);
  }
}

// Quote unquoted number tokens before JSON parsing so volume and TVL never visit binary floats.
export const decimalJSON = raw => JSON.parse(raw.replace(/"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?/g,
  token => token.startsWith('"') ? token : `"${token}"`));

function shared(key, lifetime, load) {
  const cached = cache.get(key);
  const checked = Date.now();
  if (cached && checked >= cached.checked && checked - cached.checked < lifetime &&
      checked < (cached.validUntil ?? Infinity)) return Promise.resolve(cached);
  if (pending.has(key)) return pending.get(key);
  const task = load(checked).then(result => {
    const sample = { ...result, checked };
    if (!sample.partial) cache.set(key, sample);
    return sample;
  }).finally(() => pending.delete(key));
  pending.set(key, task);
  return task;
}

export function rates(fresh = false) {
  return shared('rates', fresh ? 0 : 20_000, async () => {
    const { data } = JSON.parse(await marketText(urls.rates));
    check(data.currency === 'USD' && amount(data.rates.USD) === scale);
    const values = {};
    for (const symbol of symbols) {
      try { values[symbol] = round(scale * scale, amount(data.rates[symbol])); } catch { /* leave the row unavailable */ }
    }
    return { values, partial: Object.keys(values).length !== symbols.length };
  });
}

export function history(symbol, period, fresh = false) {
  check(symbols.includes(symbol) && Object.hasOwn(periods, period));
  return shared(`${symbol}-${period}`, fresh ? 0 : 300_000, async now => {
    return { points: historyPoints(JSON.parse(await marketText(historyURL(symbol, period))).data, symbol, period, now) };
  });
}

export async function pulse(picks, period) {
  const [spot, ...series] = await Promise.allSettled([rates(), ...picks.map(s => history(s, period))]);
  const { checked, values } = spot.value ?? {};
  const rows = picks.flatMap((symbol, i) => {
    const points = series[i].value?.points;
    if (!values?.[symbol] || !points || checked < points.at(-1).time || Date.now() - checked > 90000) return [];
    return [reading(symbol, [...points.filter(p => p.time < checked), { time: checked, value: values[symbol] }],
      series[i].value.checked)];
  });
  return { rows, checked };
}

export const mentions = (story, picks) => story.title.split(/[^a-z0-9]+/i).some(w => picks.includes(marketName(w)));
export const publishers = ['CoinDesk', 'Decrypt'];

function headlines(source) {
  return shared(`news:${source}`, 300000, async checked => {
    const xml = await marketText(`/market-news/${source.toLowerCase()}`);
    const stories = parseHeadlines(source, xml, checked);
    return { stories, validUntil: feedExpiry(stories) };
  });
}

// Retrying one publisher must not evict or re-date the other one's articles.
async function news() {
  const results = await Promise.allSettled(publishers.map(headlines));
  const now = Date.now();
  const stories = results.flatMap(r => r.value?.stories ?? [])
    .filter(item => item.checked <= now && now - item.checked < 300000 && now - item.time < headlineLifetime);
  check(stories.length);
  const missing = publishers.filter(source => !stories.some(item => item.source === source));
  const items = stories.sort((a, b) => b.time - a.time)
    .filter((item, i, list) => i === list.findIndex(s => s.url === item.url || s.title.toLowerCase() === item.title.toLowerCase()));
  return { items, missing, partial: !!missing.length, checked: Math.min(...stories.map(item => item.checked)) };
}

export function parseIntel(section, data, now) {
  if (section === 'sentiment') {
    const [row, prior] = data.data;
    const score = Number(row.value), time = Number(row.timestamp) * 1000;
    check(/^\d{1,3}$/.test(row.value) && score <= 100 && time <= now && now - time <= 129600000 &&
      ['Extreme Fear', 'Fear', 'Neutral', 'Greed', 'Extreme Greed'].includes(row.value_classification));
    const previous = time - Number(prior?.timestamp) * 1000 === 86400000 &&
      /^\d{1,3}$/.test(prior.value) && Number(prior.value) <= 100 ? Number(prior.value) : null;
    return { score, time, previous, label: row.value_classification };
  }
  if (section === 'trending') {
    const items = data.coins.flatMap(({ item }) => {
      const name = cleanLabel(item.name, 52), symbol = cleanLabel(item.symbol, 14);
      return name && symbol && typeof item.id === 'string' && /^[a-z0-9_-]{1,100}$/.test(item.id) && /^[0-4]$/.test(item.score)
        ? [{ id: item.id, name, symbol, rank: Number(item.score) + 1 }] : [];
    }).sort((a, b) => a.rank - b.rank);
    check(items.length && new Set(items.map(item => item.rank)).size === items.length &&
      new Set(items.map(item => item.id)).size === items.length);
    return { items, partial: items.length < 5 };
  }
  const volume = section === 'volume';
  const keys = volume ? symbols : networks, values = {}, seen = new Set();
  for (const row of data) {
    const key = volume ? coins[row?.id] : row?.name;
    if (!keys.includes(key)) continue;
    const age = now - Date.parse(row.last_updated);
    if (volume && (row.symbol?.toUpperCase() !== key || !(age >= 0 && age <= 1800000))) continue;
    if (seen.has(key)) { delete values[key]; continue; }
    seen.add(key);
    try {
      const value = amount(volume ? row.total_volume : row.tvl);
      if (value <= 10n ** 15n * scale) values[key] = value;
    } catch { /* not zero */ }
  }
  check(Object.keys(values).length);
  return { values, keys, partial: Object.keys(values).length < keys.length };
}

export function intel(section) {
  if (section === 'news') return news();
  return shared(section, 300_000, async now => parseIntel(section, decimalJSON(await marketText(urls[section])), now));
}
