import assert from 'node:assert/strict';
import test from 'node:test';
import { appendMidpoint, checkPrediction, isLive, marketLink, marketStatus, openAt, parseDepth, parseMarkets, predictionScenario, pricePick,
  recordPick, restorePicks, roundMinutes, roundSeries, settlePick, verifyPick } from './predictions.js';

const now = Date.UTC(2026, 4, 1, 11, 0, 0);
const date = offset => new Date(now + offset).toISOString();
const source = {
  slug: 'btc-updown-5m-test', conditionId: '0x' + 'a'.repeat(64), question: 'Bitcoin Up or Down?',
  active: true, closed: false, acceptingOrders: true, enableOrderBook: true, version: 'v2',
  eventStartTime: date(0), endDate: date(300000), startDate: date(-86400000),
  events: [{ startTime: date(0) }], tags: [{ slug: 'up-or-down' }, { id: '21', slug: 'crypto' }],
  outcomes: '["Up","Down"]', outcomePrices: '["0.5","0.5"]', positionIds: ['933333333333333333', '944444444444444444'],
  clobTokenIds: '["1","2"]', feesEnabled: true, feeSchedule: { exponent: '1', rate: '0.05' },
};
const [market] = parseMarkets([source], now);
test('round history excludes pre-open data and duplicate, stale, late and wrong-side ticks', () => {
  const book = parseDepth(market, 0, raw, now);
  const tick = { ...book, time: now + 1000 };
  const add = (next, at = now + 1000) => appendMidpoint(points, market, book.token, next, at);
  const points = appendMidpoint([], market, book.token, tick, now + 1000);
  assert.equal(points[0].price, 488000n);
  assert.equal(add(tick), points);
  assert.equal(add(book), points);
  for (const bad of [{ ask: null }, { bid: null }, { token: market.assets[1] }, { id: 'other' }]) {
    assert.equal(add({ ...tick, ...bad, time: now + 1500 }, now + 1500), points);
  }
  assert.equal(add({ ...tick, time: now + 2000 }, now + 7000), points);
  assert.equal(add({ ...tick, time: market.ends }, market.ends), points);
  const series = roundSeries(market, [{ time: now - 1 }, { time: now }, { time: tick.time }], points);
  assert.deepEqual(series.map(p => p.time), [now, now + 1000]);
});

test('the break-even and what-if read include fees and distinguish a sale from a stake', () => {
  const depth = parseDepth(market, 0, raw, now);
  const buy = pricePick(market, 0, 10, true, depth, now);
  const sell = pricePick(market, 0, 10, false, depth, now);
  assert.ok(predictionScenario(buy, 50).threshold > buy.price);
  assert.ok(predictionScenario(sell, 50).threshold < sell.price);
  assert.equal(predictionScenario(buy, 0).difference, -buy.amount);
  assert.equal(predictionScenario(sell, 100).difference, 10000000n - sell.amount);
  assert.throws(() => predictionScenario(buy, 101));
});
const raw = {
  market: market.id, asset_id: market.assets[0], timestamp: String(now), min_order_size: '5', tick_size: '0.001',
  bids: [{ price: '0.1', size: '100' }, { price: '0.471', size: '10' }],
  asks: [{ price: '0.75', size: '20' }, { price: '0.505', size: '10.000001' }],
};
const book = parseDepth(market, 0, raw, now);
const buy = pricePick(market, 0, 10, true, book, now);

test('rolling contracts use actual window, outcome identifiers and hard deadline, not listing dates', () => {
  assert.equal(roundMinutes(market), 5);
  assert.ok(isLive(market, now));
  assert.ok(!openAt(market, now + 300000));
  assert.deepEqual(market.assets, source.positionIds);
  assert.equal(marketLink(market), `https://polymarket.com/market/${source.slug}`);
  const [one] = parseMarkets([{ ...source, endDate: date(60000) }], now);
  assert.equal(roundMinutes(one), 1);
  assert.equal(parseMarkets([source], now - 1).length, 0);
  assert.equal(parseMarkets([source], now + 300000).length, 0);
  assert.equal(parseMarkets([{ ...source, events: [{ startTime: date(-60000) }] }], now).length, 0);
  const late = pricePick(market, 0, 10, true, { ...book, time: now + 299999 }, now + 299999);
  assert.throws(() => verifyPick(late, book, now + 300000), /expired/);
});

test('only venue-confirmed in-play games can outlast the scheduled start; unsafe or closed markets are skipped', () => {
  const fixture = { ...source, version: 'v1', tags: [{ slug: 'sports', id: '1' }], endDate: date(-1),
    events: [{ live: true, ended: false }], icon: 'https://untrusted.example/icon.png' };
  const rows = parseMarkets([fixture, fixture, ...[{ closed: true }, { acceptingOrders: false }, { tradingEligible: false },
    { slug: '../redirect' }, { outcomes: '["Yes", "Yes"]' }, { clobTokenIds: '["1","1"]' }, { version: 'v3' },
    { events: [{ live: true, ended: true }] }].map(p => ({ ...fixture, conditionId: '0x' + 'b'.repeat(64), ...p }))], now);
  assert.equal(rows.length, 1);
  assert.ok(rows[0].game);
  assert.equal(rows[0].icon, null);
  assert.deepEqual(rows[0].assets, ['1', '2']);
});

test('malformed, stale, future, crossed or mismatched depth never prices the selected side', () => {
  for (const timestamp of [String(now + 1), String(now - 15000), [String(now)], `+${now}`, `${now}.0`, `0${now}`]) {
    assert.throws(() => parseDepth(market, 0, { ...raw, timestamp }, now));
  }
  for (const patch of [{ market: 'other' }, { asset_id: market.assets[1] }, { bids: [{ price: '0.51', size: '100' }] }]) {
    assert.throws(() => parseDepth(market, 0, { ...raw, ...patch }, now));
  }
  assert.throws(() => pricePick(market, 1, 10, true, book, now));
  assert.throws(() => pricePick(market, 0, 25, true, book, now), /Not enough/);
  assert.throws(() => verifyPick(buy, { ...book, ask: { ...book.ask, price: 506000n } }, now + 1), /changed/);
  assert.throws(() => verifyPick(buy, { ...book, time: now + 15000 }, now + 15000), /expired/);
});

test('paper entries and exits require both sides at review and confirmation', () => {
  const bidOnly = parseDepth(market, 0, { ...raw, asks: [] }, now);
  const askOnly = parseDepth(market, 0, { ...raw, bids: [] }, now);
  const sale = pricePick(market, 0, 10, false, book, now);
  for (const review of [buy, sale]) {
    for (const [depth, message] of [[bidOnly, /No sellers/], [askOnly, /No buyers/]]) {
      assert.throws(() => pricePick(market, 0, 10, review.buying, depth, now), message);
      assert.throws(() => verifyPick(review, depth, now), message);
    }
  }
  const thin = parseDepth(market, 0, { ...raw, bids: [{ price: '0.471', size: '1' }] }, now);
  assert.throws(() => verifyPick(sale, thin, now), /sell all shares/);
});

test('paper positions retain exact shares, best ask and taker fee, then use the bid on exit', () => {
  assert.equal(buy.price, 505000n);
  assert.equal(buy.fee, 124990n);
  assert.equal(buy.amount, 5174990n);
  const positions = recordPick([], buy, now);
  const saved = restorePicks(JSON.parse(JSON.stringify(positions)));
  assert.equal(saved[0].entryPrice, '505000');
  assert.equal(saved[0].entryFee, '124990');
  assert.throws(() => recordPick(saved, buy, now));
  assert.throws(() => restorePicks([{ ...saved[0], cost: '-1' }]));
  assert.throws(() => restorePicks([{ ...saved[0], entryFee: '124991' }]));
  assert.throws(() => restorePicks([{ ...saved[0], cost: '5174991' }]));
  const sell = pricePick(market, 0, 10, false, book, now);
  assert.equal(sell.price, 471000n);
  assert.equal(recordPick(saved, sell, now)[0].returned, '4585420');
  assert.throws(() => recordPick([], sell, now));
});

test('price near 100% is not settlement; only the matching closed venue market and winner count', async () => {
  const result = { condition_id: market.id, question: market.question, version: 'v2', market_slug: market.slug,
    closed: true, accepting_orders: false, tokens: [
      { token_id: market.assets[1], outcome: 'Down', price: '0', winner: false },
      { token_id: market.assets[0], outcome: 'Up', price: '1', winner: true },
    ] };
  assert.throws(() => marketStatus(market, { ...result, question: 'Wrong?' }));
  assert.throws(() => marketStatus(market, { ...result, tokens: result.tokens.toReversed().map(t => ({ ...t, outcome: 'Down' })) }));
  assert.equal(marketStatus(market, { ...result, closed: false }).winner, undefined);
  const held = recordPick([], buy, now);
  const settled = settlePick(held, held[0], marketStatus(market, result).winner);
  assert.equal(settled[0].returned, '10000000');
  assert.throws(() => settlePick(settled, settled[0], 0));
  await assert.rejects(checkPrediction({ ...market, id: '../invalid' }));
});
