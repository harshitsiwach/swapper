import { headlineLifetime } from './headlines.js';
import { articleURL, compact, duration, historyURL, intel, mentions, metric, periods, price, publishers, pulse, sources, urls } from './market.js';
import { symbols } from './swappy.js';

const chains = { BTC: 'Bitcoin', ETH: 'Ethereum', SOL: 'Solana', BNB: 'BSC' };
const iso = time => new Date(time).toISOString();
const fresh = (time, now, limit) => time <= now && now - time < limit;
export const limits = 'Sampled USD references, not a forecast or a Rift quote. Headlines do not establish why a price moved. Public feeds may be cached for up to five minutes.';

export function comparisonFor({ symbol, period, benchmark = symbol === 'BTC' ? 'ETH' : 'BTC' }) {
  if (!symbols.includes(symbol) || !symbols.includes(benchmark) || symbol === benchmark || !Object.hasOwn(periods, period)) {
    throw new Error('Choose two different supported markets and one research window.');
  }
  return benchmark;
}

export async function research(query) {
  const { symbol, period } = query;
  const peer = comparisonFor(query);
  const sections = ['volume', 'sentiment', 'news'];
  if (chains[symbol]) sections.push('tvl');
  const [prices, ...feeds] = await Promise.allSettled([
    pulse([symbol, peer], period), ...sections.map(intel),
  ]);
  const inputs = Object.fromEntries(sections.map((key, i) => [key, feeds[i].value]));
  return buildReport(query, { ...inputs, prices: prices.value }, Date.now());
}

// Freeze one as-of snapshot. The screen and export use exactly the same facts;
// neither takes a prompt, saved board, balance or model-generated link.
export function buildReport(query, inputs, now) {
  const { symbol, period } = query;
  const facts = [], missing = [];
  const peer = comparisonFor(query), window = periods[period], chain = chains[symbol];
  const feed = name => fresh(inputs[name]?.checked, now, 300000) ? inputs[name] : null;
  const row = key => inputs.prices?.rows.find(r => r.symbol === key && r.last.time === inputs.prices.checked &&
    fresh(r.last.time, now, 90000) && fresh(r.historyChecked, now, 300000) && r.last.time - r.first.time >= duration(period) * 0.9 &&
    now - r.first.time <= duration(period) + 300000);
  const market = row(symbol), other = row(peer);
  if (market) {
    const recovery = market.change[0] >= 0n && market.dip[0] * 100n >= market.dip[1] ?
      ' The finish hides an earlier dip.' : '';
    facts.push({ title: `${symbol} over ${window}`, source: 'Coinbase', url: historyURL(symbol, period), checked: market.historyChecked,
      body: `${price(market.first.value)} to ${price(market.last.value)} (${metric(market, 'change')}). ` +
        `Low ${price(market.low.value)}, high ${price(market.high.value)}. Biggest peak-to-trough drop: ${metric(market, 'dip')}.${recovery}` });
    if (other) {
      facts.push({ title: `Against ${peer}`, source: 'Coinbase', url: historyURL(peer, period), checked: other.historyChecked,
        body: `${peer} changed ${metric(other, 'change')} over ${window}. Its largest dip was ${metric(other, 'dip')}. ` +
          'Returns compare endpoints; dips include the path in between.' });
    }
  } else missing.push(`Coinbase ${symbol}`);
  if (!other) missing.push(`Coinbase ${peer}`);

  const volume = feed('volume'), tvl = feed('tvl'), mood = feed('sentiment'), news = feed('news');
  const traded = volume?.values[symbol];
  if (traded > 0n) {
    facts.push({ title: 'Trading volume', source: 'CoinGecko', checked: volume.checked, url: urls.volume,
      body: `${compact(traded)} in ${symbol} over 24 hours. Reported turnover is not the liquidity available for a swap.` });
  } else missing.push(`CoinGecko ${symbol} volume`);
  if (chain) {
    const locked = tvl?.values[chain];
    if (locked > 0n) {
      facts.push({ title: 'Network context', source: 'DefiLlama', checked: tvl.checked, url: urls.tvl,
        body: `${chain === 'BSC' ? 'BNB Chain' : chain} has ${compact(locked)} locked in DeFi. This is network TVL, not ${symbol} market cap.` });
    } else missing.push(`DefiLlama ${chain} TVL`);
  }
  if (mood && fresh(mood.time, now, 129600000)) {
    facts.push({ title: 'Bitcoin sentiment', source: 'Alternative.me', url: sources.sentiment[1], checked: mood.checked, published: mood.time,
      body: `Fear & Greed: ${mood.score}/100 (${mood.label}). This daily index covers Bitcoin only.` });
  } else missing.push('Alternative.me');

  const articles = [];
  for (const publisher of publishers) {
    if (!news || news.missing.includes(publisher)) { missing.push(publisher); continue; }
    articles.push(...news.items.filter(story => story.source === publisher && articleURL(publisher, story.url) &&
      fresh(story.checked ?? news.checked, now, 300000) && fresh(story.time, now, headlineLifetime) &&
      mentions(story, [symbol])).slice(0, 2));
  }
  for (const story of articles.sort((a, b) => b.time - a.time)) {
    facts.push({ title: 'In the news', source: story.source, url: story.url, checked: story.checked ?? news.checked, published: story.time,
      body: story.title + (story.author ? ` / ${story.author}` : '') });
  }
  const note = news && !articles.length ? `No ${symbol} titles in the available feeds over the last 72 hours.` : '';
  return { symbol, period, benchmark: peer, market, facts, missing, note, checked: now, providers: new Set(facts.map(f => f.source)).size,
    canExport: !!market || traded > 0n || articles.length > 0 };
}

export function reportText({ symbol, period, benchmark, checked, providers, facts, missing, note, market }) {
  return [
    `SWAPPY RESEARCH / ${symbol} / ${periods[period]}`, `Comparison: ${benchmark}`,
    `Snapshot: ${iso(checked)} / ${providers} ${providers === 1 ? 'provider' : 'providers'} cited`, limits,
    ...(missing.length ? [`Unavailable: ${missing.join(', ')}`] : []), ...(note ? [note] : []), '',
    ...facts.map((f, i) => `${f.title} [${i + 1}]\n${f.body}\n`),
    'SOURCES',
    ...facts.map((f, i) => `[${i + 1}] ${f.source} / checked ${iso(f.checked)}` +
      (f.published ? ` / published ${iso(f.published)}` : '') + `\n${f.url}`),
    ...(market ? [`Coinbase USD rates / checked ${iso(market.last.time)}\n${urls.rates}`] : []), '',
  ].join('\n');
}
