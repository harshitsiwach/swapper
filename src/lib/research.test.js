import test from 'node:test';
import assert from 'node:assert/strict';
import { reading, scale } from './market.js';
import { buildReport, reportText, research } from './research.js';
import { interpret } from './swappy.js';

const now = Date.UTC(2026, 0, 12, 10);
const query = { symbol: 'SOL', period: 'week' };
const series = (symbol, end) => reading(symbol, [100n, 80n, end].map((n, i) =>
  ({ time: now - (2 - i) * 302400000, value: n * scale })));
const prices = { rows: [series('SOL', 110n), series('BTC', 105n)], checked: now };
const article = { title: 'Solana market update', time: now - 60000, source: 'Decrypt', url: 'https://decrypt.co/1234/story' };
const inputs = {
  prices, volume: { values: { SOL: 1200000000n * scale }, checked: now },
  tvl: { values: { Solana: 8500000000n * scale }, checked: now },
  sentiment: { score: 35, label: 'Fear', time: now - 3600000, checked: now },
  news: { items: [article, { ...article, title: 'Unrelated news' }, { ...article, url: 'https://example.com/' }],
    missing: ['CoinDesk'], checked: now },
};

test('research requires one supported market or an explicit context and never becomes a draft', () => {
  const expected = { page: 'research', ...query };
  assert.deepEqual(interpret('Deep research on Solana this week'), expected);
  assert.deepEqual(interpret('Research it', { symbols: ['SOL'] }), expected);
  assert.equal(interpret('Show me a report on ETH this month').period, 'month');
  for (const text of ['Research XYZ', 'Research BTC and SOL', 'Research SOL and swap 1 SOL to BTC', 'Research it',
    'Research BTC over 5 years', 'Research report on SOL then send']) assert.throws(() => interpret(text));
});

test('the downloaded snapshot retains source, check time, drawdown, limits and coverage without unrelated headlines', () => {
  const report = buildReport(query, inputs, now);
  const text = reportText(report);
  assert.equal(report.providers, 5);
  assert.deepEqual(report.missing, ['CoinDesk']);
  assert.match(text, /\+10\.00%/);
  assert.match(text, /20\.00%/);
  assert.match(text, /BTC.*\+5\.00%/);
  assert.match(text, /2026-01-12T10:00/);
  assert.match(text, /Unavailable: CoinDesk/);
  assert.match(text, /Solana market update/);
  assert.doesNotMatch(text, /Unrelated|example\.com/);
  assert.match(text, /not a forecast/i);
  for (const [index, fact] of report.facts.entries()) {
    assert.ok(text.includes(`[${index + 1}] ${fact.source}`) && text.includes(fact.url));
  }
});

test('stale or absent sources cannot imply zero values, complete coverage or a benchmark', () => {
  const partial = buildReport(query, { prices: { rows: [prices.rows[0]], checked: now } }, now);
  assert.equal(partial.providers, 1);
  assert.equal(partial.facts.length, 1);
  assert.ok(partial.missing.includes('Coinbase BTC'));
  assert.doesNotMatch(reportText(partial), /Against BTC|\$0\.00/);
  assert.equal(buildReport(query, inputs, now + 301000).facts.length, 0);
  const stable = buildReport({ symbol: 'USDC', period: 'day' }, inputs, now);
  assert.ok(!stable.facts.some(f => f.source === 'DefiLlama'));
  assert.equal(stable.canExport, false);
});

test('the selected comparison and original history, rate and news check times follow the export', async () => {
  const historyChecked = now - 180000, checked = now - 120000;
  const report = buildReport({ ...query, benchmark: 'ETH' }, {
    ...inputs,
    prices: { rows: [{ ...prices.rows[0], historyChecked }, series('ETH', 90n)], checked: now },
    news: { ...inputs.news, items: [{ ...article, checked }] },
  }, now);
  const text = reportText(report);
  assert.match(text, /Against ETH.*\nETH changed -10.00%/);
  assert.doesNotMatch(text, /Against BTC|Coinbase BTC/);
  assert.ok(text.includes(`Coinbase / checked ${new Date(historyChecked).toISOString()}`));
  assert.ok(text.includes(`USD rates / checked ${new Date(now).toISOString()}`));
  assert.ok(text.includes(`Decrypt / checked ${new Date(checked).toISOString()}`));
  for (const benchmark of ['SOL', 'XYZ']) await assert.rejects(research({ ...query, benchmark }));
});
