import test from 'node:test';
import assert from 'node:assert/strict';
import { scale } from './market.js';
import { decimal, limitPrice, matchesClass, parseBook, parseCategories, parseMarkets, priceLabel, reprice, ticket, units } from './perps/market.js';
import { equity, fillPaper, liquidation, newBook, pnl, restoreBook, settle } from './perps/paper.js';
import { advancePilot, pausePilot, pilotNet, proposePilot, replayPilot, restorePilot, resumePilot, startPilot } from './perps/pilot.js';
import { interpret } from './swappy.js';

const now = Date.UTC(2026, 0, 1, 11, 59, 50);
const asset = { name: 'SOL', maxLeverage: 20, szDecimals: 2, marginTableId: 20 };
const context = { midPx: '100', markPx: '100', prevDayPx: '96', oraclePx: '100', funding: '0.0001', openInterest: '1000', dayNtlVlm: '1000000' };
const meta = { collateralToken: 0, universe: [{ ...asset, name: 'DEAD', isDelisted: true }, asset] };
const row = parseMarkets([meta, [null, context]], 'mainnet', now).get('SOL');
const level = (px, sz = '100') => ({ px, sz });
const l2 = { coin: 'SOL', time: now, levels: [[level('99.99')], [level('100.01', '1'), level('100.02')]] };
const book = parseBook(l2, 'SOL', 'mainnet', now);
const inputs = { side: 'long', leverage: 2, budget: '100' };
const order = ticket(row, book, inputs, now);
const plan = { coin: 'SOL', rule: { kind: 'dip', drop: 5 }, period: 'week', budget: '500', leverage: 2, loss: 10 };
const at = (price, t) => {
  const time = now + t * 1000, mark = BigInt(price) * scale;
  return [{ ...row, mark, oracle: mark, checked: time },
    { ...book, time, bids: [{ px: mark - scale / 100n, size: 100n * scale }],
      asks: [{ px: mark + scale / 100n, size: 100n * scale }] }, time];
};

test('perps resolve IDs before filtering and require fresh, matched market depth', () => {
  assert.equal(row.id, 1);
  assert.equal(interpret('Open Hyperliquid perps').page, 'perps');
  assert.deepEqual(interpret('Swappy Autopilot'), { page: 'autopilot' });
  assert.throws(() => interpret('autopilot long BTC 10x now'));
  assert.throws(() => parseMarkets([meta, [context]], 'mainnet', now));
  assert.throws(() => parseMarkets([{ ...meta, universe: [asset, asset] }, [context, context]], 'mainnet', now));
  assert.throws(() => parseBook(l2, 'BTC', 'mainnet', now));
  assert.throws(() => parseBook(l2, 'SOL', 'mainnet', now - 1));
  assert.throws(() => parseBook(l2, 'SOL', 'mainnet', now + 16000));
  assert.throws(() => ticket(row, { ...book, network: 'testnet' }, inputs, now));
  assert.throws(() => ticket({ ...row, oracle: 80n * scale }, book, inputs, now));
  assert.throws(() => ticket(row, { ...book, asks: book.asks.slice(0, 1) }, inputs, now), /depth/);
  for (const budget of ['1e2', '1.001', '1000.01', '10.00']) {
    assert.throws(() => ticket(row, book, { ...inputs, leverage: 1, budget }, now));
  }
});

test('builder markets keep their own identity, category and manual leverage, never wallet or pilot authority', () => {
  const labels = parseCategories([['xyz:TSLA', 'Stocks'], ['xyz:EUR', 'FX'], ['xyz:GOLD', 'Commodities'],
    ['xyz:OPENAI', 'PreIPO'], ['xyz:XYZ100', 'Indices'], ['ETH', 'Stocks'], ['xyz:kPEPE', 'memes']]);
  assert.deepEqual([...labels.values()], ['Stocks', 'FX', 'Commodities', 'Pre-IPO', 'Indices']);
  assert.ok(matchesClass('xyz:TSLA', 'Stocks', labels));
  assert.ok(!matchesClass('xyz:TSLA', 'Crypto', labels));
  assert.ok(matchesClass('ETH', 'Crypto', labels));
  assert.ok(matchesClass('kPEPE', 'Memes', labels));
  assert.ok(!matchesClass('xyz:kPEPE', 'Memes', labels));
  assert.ok(!matchesClass('KPEPE', 'Memes', labels));
  const coin = 'xyz:TSLA';
  const data = [{ collateralToken: 0, universe: [{ ...asset, name: coin }] }, [context]];
  assert.throws(() => parseMarkets(data, 'mainnet', now));
  assert.throws(() => parseMarkets(data, 'testnet', now, true));
  const stock = parseMarkets(data, 'mainnet', now, true).get(coin);
  assert.ok(stock.id < 0);
  const depth = { ...book, coin };
  assert.throws(() => ticket(stock, depth, inputs, now));
  assert.throws(() => ticket(row, book, { ...inputs, leverage: 19 }, now));
  assert.throws(() => proposePilot('SWAPPY1:xyz:TSLA:1W:100:DIP:5'));
  for (const leverage of [0, 1.5, 21, 101]) {
    assert.throws(() => ticket(stock, depth, { ...inputs, leverage }, now, true));
  }
  const short = ticket(stock, depth, { ...inputs, side: 'short', leverage: 19 }, now, true);
  assert.equal(short.buy, false);
  const newer = { ...depth, time: now + 1000 };
  for (const patch of [{ max: 10 }, { nextTier: 1000n * scale }, { id: -3 }, { decimals: 3 }]) {
    assert.throws(() => reprice(short, { ...stock, ...patch }, newer, now + 1000));
  }
  const fill = reprice(short, stock, newer, now + 1000);
  const opened = restoreBook(fillPaper(newBook(), fill, now + 1000));
  assert.equal(opened.positions[0].coin, coin);
  assert.equal(opened.positions[0].leverage, 19);
  const close = ticket({ ...stock, max: 10 }, newer, { side: 'short', leverage: 19, closeSize: short.size }, now + 1000, true);
  assert.equal(close.buy, true);
  assert.equal(fillPaper(opened, close, now + 1000).positions.length, 0);
});

test('IOC collar rounds inward for significant digits, lot precision and integer exceptions', () => {
  assert.equal(priceLabel(units('58.963')), '$58.963');
  assert.equal(priceLabel(units('58.964')), '$58.964');
  for (const [mark, decimals, buy, sell] of [
    ['123456', 5, '124073', '122839'], ['123.4567', 2, '124.07', '122.84'],
    ['0.123456', 1, '0.12407', '0.12284'], ['65.4321', 5, '65.7', '65.2'],
  ]) {
    const market = { mark: units(mark), decimals };
    assert.equal(decimal(limitPrice(market, true)), buy);
    assert.equal(decimal(limitPrice(market, false)), sell);
  }
  assert.equal(decimal(order.size), '1.99');
  assert.equal(decimal(order.notional), '199.0298');
  assert.equal(decimal(order.fee), '0.08956341');
});

test('paper execution uses subsequent depth without repricing past the reviewed limit', () => {
  const depth = { ...book, time: now + 1000, asks: [{ px: units('100.4'), size: units('4') }] };
  const fill = reprice(order, row, depth, now + 1200);
  assert.equal(fill.price, units('100.4'));
  assert.equal(fill.size, order.size);
  assert.equal(fill.limit, order.limit);
  assert.throws(() => reprice(order, { ...row, id: 99 }, depth, now + 1200));
  assert.throws(() => reprice(order, { ...row, nextTier: units('150') }, depth, now + 1200));
  assert.throws(() => reprice(order, ...at(102, 1)));
  assert.throws(() => reprice(order, { ...row, mark: units('100.4') },
    { ...depth, asks: [{ px: units('100.51'), size: units('4') }] }, now + 1200), /depth/);
});

test('strategy codes preview only the shared settings and cannot carry wallet or execution flags', () => {
  assert.deepEqual(proposePilot('SWAPPY1:SOL:1W:500:TREND:5:20:50'), {
    ...plan, rule: { kind: 'trend', fast: 5, slow: 20, allocation: 50 }, leverage: 1, target: 0,
  });
  const code = 'SWAPPY1:SOL:1W:100:DIP:5';
  assert.deepEqual(proposePilot(code), { ...plan, budget: '100', leverage: 1, target: 0 });
  for (const extra of [':LIVE', ':3x', ' sign now', '\nstart', ':0x123']) {
    assert.throws(() => proposePilot(code + extra));
  }
});

test('plain English only proposes complete bounded rules and historical runs cannot trade the trigger candle', () => {
  const text = 'Watch SOL with a $500 practice budget. Buy after a 5% dip, sell when it recovers, and pause if I lose $50.';
  const proposed = proposePilot(text);
  assert.deepEqual(proposed, { ...plan, period: 'day', leverage: 1, target: 0 });
  for (const invalid of [text + ' sign a trade', text.replace('$50.', '$1000.'), text.replace('5%', '0%'),
    text.replace('practice budget', 'live budget'), 'Watch SOL with $500 at 20x. Follow the trend. Stop if I lose $50.']) {
    assert.throws(() => proposePilot(invalid));
  }
  const candles = Array.from({ length: 97 }, (_, i) => ({
    time: now - (97 - i) * 900000, close: units(['100', '94', '90', '100', '110'][i] ?? '110'),
  }));
  const result = replayPilot(proposed, row, { checked: now, candles });
  assert.equal(result.entries, 1);
  assert.ok(result.end > units('553') && result.end < units('556'));
  assert.throws(() => replayPilot(proposed, row, { checked: now, candles: candles.filter((_, i) => i !== 3) }));
  assert.equal(startPilot(proposed, row, book, now).book.cash, '500');
});

test('take profit closes with costs and stops a paper run rather than repeatedly re-entering', () => {
  let p = startPilot({ ...plan, target: 10 }, row, book, now);
  for (const [price, time] of [[94, 5], [90, 10], [102, 15]]) p = advancePilot(p, ...at(price, time));
  assert.equal(p.status, 'finished');
  assert.equal(p.book.positions.length, 0);
  assert.match(p.reason, /Profit target/);
  assert.equal(p.score.wins, 1);
  assert.equal(p.score.closed, 1);
  assert.equal(pilotNet(p), units(p.book.cash) - units(plan.budget));
  assert.throws(() => restorePilot({ ...p, score: { ...p.score, wins: 2 } }));
});

test('isolated book accounts for both fees, funding direction, close and capped liquidation', () => {
  const opened = fillPaper(newBook(), order, now);
  const p = opened.positions[0];
  assert.throws(() => fillPaper(opened, order, now));
  assert.throws(() => fillPaper(newBook(), order, now + 15000));
  assert.throws(() => restoreBook({ ...opened, positions: [p, p] }));
  assert.equal(equity(opened, new Map(), now), null);
  assert.ok(liquidation(p) > 51n * scale && liquidation(p) < 52n * scale);
  assert.ok(pnl(p, 110n * scale) > 0n);
  const [higher, depth, time] = at(110, 15);
  const rows = new Map([['SOL', higher]]);
  const marked = settle(opened, rows, time);
  assert.equal(marked.positions[0].funding, '-0.02189');
  assert.deepEqual(settle(marked, rows, time), marked);
  const close = ticket(higher, depth, { ...inputs, closeSize: order.size }, time);
  const closed = fillPaper(marked, close, time);
  assert.equal(closed.positions.length, 0);
  assert.equal(units(closed.cash), 10000n * scale - order.fee - close.fee + pnl(p, close.price) - units('0.02189'));
  const short = fillPaper(newBook(), ticket(row, book, { ...inputs, side: 'short' }, now), now);
  assert.ok(pnl(short.positions[0], higher.mark) < 0n);
  assert.equal(settle(short, rows, time).positions[0].funding, '0.022');
  const wiped = settle(short, new Map([['SOL', at(190, 15)[0]]]), time);
  assert.equal(wiped.cash, short.cash);
  assert.equal(wiped.positions.length, 0);
  assert.match(wiped.log[0].text, /liquidated/);
});

test('Autopilot waits a sample after a dip, charges costs and stops on observed loss', () => {
  const start = startPilot(plan, row, book, now);
  const signal = advancePilot(start, ...at(95, 10));
  assert.equal(signal.pending, 'enter');
  assert.equal(signal.book.positions.length, 0);
  const stale = advancePilot(signal, ...at(90, 26));
  assert.equal(stale.status, 'paused');
  assert.equal(stale.pending, null);
  assert.equal(stale.book.positions.length, 0);
  const [next, depth, time] = at(94, 20);
  assert.equal(advancePilot(signal, next, { ...depth, time: signal.depthTime }, time), signal);
  const opened = advancePilot(signal, ...at(94, 20));
  assert.equal(opened.book.positions[0].entry, '94.01');
  assert.equal(pilotNet(opened), equity(opened.book, new Map([['SOL', next]]), time) - units(plan.budget));
  assert.deepEqual(restorePilot(JSON.parse(JSON.stringify(opened))), opened);
  assert.equal(advancePilot(opened, ...at(94, 20)), opened);
  const stopped = advancePilot(opened, ...at(81, 30));
  assert.equal(stopped.status, 'finished');
  assert.equal(stopped.book.positions.length, 0);
  assert.match(stopped.reason, /Loss limit/);
  assert.ok(units(stopped.book.cash) < 450n * scale);
  assert.equal(stopped.score.wins, 0);
  assert.equal(stopped.score.closed, 1);
  const paused = pausePilot(opened, now + 25000);
  const returned = resumePilot(paused, ...at(81, 300));
  assert.equal(returned.status, 'finished');
  assert.match(returned.reason, /Loss limit/);
  assert.equal(returned.book.positions.length, 0);
  const recovery = advancePilot(advancePilot(opened, ...at(100, 30)), ...at(101, 40));
  assert.ok(units(recovery.book.cash) > 500n * scale);
  assert.equal(recovery.score.wins, 1);
});

test('Autopilot never replays missed signals or trades during pause; installments are not repeated', () => {
  const signal = advancePilot(startPilot(plan, row, book, now), ...at(90, 10));
  const gap = advancePilot(signal, ...at(80, 90));
  assert.equal(gap.status, 'paused');
  assert.equal(advancePilot(gap, ...at(70, 100)), gap);
  const resumed = resumePilot(gap, ...at(80, 100));
  assert.equal(advancePilot(resumed, ...at(81, 110)).book.positions.length, 0);
  const start = startPilot({ ...plan, rule: { kind: 'split' }, period: 'day' }, row, book, now);
  const one = advancePilot(start, ...at(100, 10));
  assert.equal(one.parts, 1);
  const two = advancePilot(resumePilot(pausePilot(one, now + 20000), ...at(105, 50000)), ...at(105, 50010));
  assert.equal(two.parts, 3);
  assert.equal(two.book.log.filter(item => /isolated/.test(item.text)).length, 2);
  const finished = advancePilot(resumePilot(pausePilot(two, now + 50020000), ...at(101, 86400)), ...at(101, 86410));
  assert.equal(finished.status, 'finished');
  assert.equal(finished.book.positions.length, 0);
});
