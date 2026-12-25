import test from 'node:test';
import assert from 'node:assert/strict';
import { duration, scale } from './market.js';
import { interpret } from './swappy.js';
import { backtest, openingCash, paperLedger, paperTotal, recordFill, strategyRun, trendRun } from './lab.js';
import { readStrategy, strategyCode, strategyLibrary } from './strategies.js';

const now = Date.UTC(2026, 0, 2);
const series = Array.from({ length: 17 }, (_, i) => ({ time: now - duration('month') * (16 - i) / 16, value: 50n * scale }));
const rule = { fast: 2, slow: 12, allocation: 50 };
const fill = { symbol: 'SOL', dollars: '100', time: now, value: String(scale * 50n) };

test('backtesting charges each entry and waits for an actual price at each scheduled date', () => {
  const flat = backtest(series, '100', 'month', now);
  assert.equal(flat.once.end, 9950n);
  assert.deepEqual(flat.split.entries, [0, 4, 8, 12]);
  assert.equal(flat.split.drawdown, '-2.00%');
  const dip = series.map((p, i) => i >= 5 && i <= 7 ? { ...p, value: p.value / 2n } : p).filter((_, i) => i !== 4);
  const replay = backtest(dip, '100', 'month', now);
  assert.equal(replay.split.end, 12250n);
  assert.equal(replay.once.drawdown, '-50.25%');
  for (const samples of [series.slice(4), series.toReversed(), [...series, series.at(-1)], series.filter((_, i) => i < 3 || i > 8)]) {
    assert.throws(() => backtest(samples, '100', 'month', now));
  }
  assert.throws(() => backtest(series, '100', 'month', now + 172800000));
});

test('SMA signals wait until the next sample, retain cash, charge both sides and never use a future price', () => {
  const points = series.map((p, i) => ({ ...p, value: (i === 11 ? 60n : i === 12 ? 40n : 50n) * scale }));
  const result = trendRun(backtest(points, '100', 'month', now), rule);
  assert.deepEqual(result.entries, [12]);
  assert.deepEqual(result.exits, [13]);
  assert.equal(result.curve[11].value, 10000n);
  assert.equal(result.curve[12].value, 9950n);
  assert.equal(result.end, 11138n);
  assert.equal(result.exposure, '6.25%');
  assert.equal(result.drawdown, '-0.50%');
  const flat = backtest(series, '100', 'month', now);
  assert.equal(trendRun(flat, rule).end, 10000n);
  assert.equal(trendRun(flat, { ...rule, slow: 20 }), null);
  assert.equal(trendRun(flat, { ...rule, allocation: 125 }), null);
});

test('simulation requests never prepare orders or assume unknown strategy inputs', () => {
  const query = interpret('Backtest moving average $100 of SOL this week');
  assert.deepEqual(query, { page: 'lab', symbol: 'SOL', period: 'week', size: '100', mode: 'trend' });
  assert.equal(interpret('Backtest SMA on ETH').mode, 'trend');
  for (const prompt of ['Backtest SMA of XYZ', 'Backtest SOL and buy BTC', 'Paper sell SOL', 'Backtest SMA 10x ETH']) {
    assert.throws(() => interpret(prompt));
  }
});

test('dip and rebound matches the iPhone replay: wait one sample, risk half, pay both fees', () => {
  const values = [50n, 45n, 40n, 50n];
  const points = series.map((point, i) => ({ ...point, value: (values[i] ?? 60n) * scale }));
  const result = backtest(points, '100', 'month', now);
  const run = strategyRun(result, { kind: 'dip', drop: 10 });
  assert.deepEqual(run.entries, [2]);
  assert.deepEqual(run.exits, [4]);
  assert.equal(run.curve[2].value, 9950n);
  assert.equal(run.end, 12375n);
  assert.equal(openingCash - result.start + run.end, 1002375n);
  assert.equal(strategyRun(result, { kind: 'dip', drop: 0 }), null);
  const late = series.map((p, i) => i === 16 ? { ...p, value: p.value / 2n } : p);
  const missed = strategyRun(backtest(late, '100', 'month', now), { kind: 'dip', drop: 5 });
  assert.deepEqual(missed.entries, []);
  assert.equal(missed.setback, null);
});

test('a failed rebound stays invested below the frozen high and identifies the worst stretch', () => {
  const points = series.map((p, i) => ({ ...p, value: ([50n, 45n, 45n, 30n, 42n][i] ?? 49n) * scale }));
  const run = strategyRun(backtest(points, '100', 'month', now), { kind: 'dip', drop: 10 });
  assert.deepEqual(run.entries, [2]);
  assert.deepEqual(run.exits, []);
  assert.equal(run.drawdown, '-17.00%');
  assert.deepEqual(run.setback, { from: points[1].time, to: points[3].time, loss: 1700n });
});

test('shared iPhone plans only preview whitelisted settings and never become swap drafts', () => {
  const codes = ['SWAPPY1:BTC:1M:500:SPLIT', 'SWAPPY1:ETH:1M:500:TREND:5:20:50',
    'SWAPPY1:SOL:1W:100:DIP:5', 'SWAPPY1:SOL:1Y:1000:TREND:10:50:25'];
  assert.deepEqual(interpret('Copy a strategy'), { page: 'strategies' });
  assert.deepEqual(interpret('My copies'), { page: 'strategies', view: 'copies' });
  assert.deepEqual(strategyLibrary(codes), codes);
  assert.deepEqual(interpret('Backtest dip $100 of SOL this week'), interpret(codes[2]));
  for (const code of codes) {
    const request = interpret(` ${code.toLowerCase()}\n`, { draft: { amount: '100' } });
    assert.deepEqual(request, { page: 'strategies', plan: readStrategy(code) });
    assert.equal(strategyCode({ ...request.plan, address: 'ignored', trades: [1], returns: '900%' }), code);
  }
  for (const input of ['SWAPPY1:BTC:1M:500:SPLIT:send', 'SWAPPY1:ETH:1W:500:TREND:5:20:125',
    'SWAPPY1:SOL:1D:100:SPLIT', 'SWAPPY1:BTC:1M:100:DIP:05', 'SWAPPY1:SOL:1W:0100:SPLIT',
    'SWAPPY1:SOL:1M:500:PAPER', 'SWAPPY1:BTC:1M:100:DIP:0', 'SWAPPY1:XXX:1W:500:SPLIT',
    'SWAPPY1:BTC:1M:500:SPLIT?', `${codes[0]}\nSwap 1 SOL for BTC`, `\u00a0${codes[0]}`, ' '.repeat(81) + codes[0],
    'Copy a strategy and send 1 SOL', 'Run this strategy and swap 25 USDC for SOL']) {
    assert.throws(() => interpret(input), input);
  }
  const many = ['BTC', 'ETH', 'SOL', 'BNB', 'USDC'].flatMap(symbol =>
    [100, 500, 1000].map(size => `SWAPPY1:${symbol}:1Y:${size}:SPLIT`));
  assert.equal(strategyLibrary(many.slice(0, 12)).length, 12);
  for (const invalid of [null, {}, codes[0], [codes[0], codes[0]], [codes[0].toLowerCase()], [null], many]) {
    assert.throws(() => strategyLibrary(invalid));
  }
});

test('the paper desk replays only validated fills and prices every open position at the same instant', () => {
  const buy = recordFill([], fill, null, now);
  const first = paperLedger(buy);
  assert.equal(first.positions.SOL, 1990000000000n);
  assert.equal(first.equity[0].value, 999950n);
  assert.equal(paperTotal(first, {}, now), null);
  const mark = { checked: now, values: { SOL: scale * 60n, BTC: scale * 100n } };
  const more = recordFill(buy, { ...fill, symbol: 'BTC', value: String(mark.values.BTC) }, mark, now);
  assert.equal(paperLedger(more).equity[1].value, 1001890n);
  const missing = recordFill(buy, { ...fill, symbol: 'BTC' }, null, now);
  assert.equal(paperLedger(missing).equity[1].value, null);
  assert.equal(paperTotal(first, mark, now + 61000), null);
  assert.equal(paperLedger(recordFill(buy, { ...fill, dollars: null }, null, now)).cash, 999900n);
  assert.throws(() => recordFill([], fill, null, now + 61000));
  assert.throws(() => recordFill([], fill, null, now - 1));
  assert.throws(() => recordFill([], { ...fill, dollars: null }, null, now));
  assert.throws(() => paperLedger([{ ...fill, symbol: 'X' }]));
  assert.throws(() => paperLedger([{ ...fill, marks: { BTC: '0' } }]));
  assert.throws(() => paperLedger([{ ...fill, marks: { NEW: '10' } }]));
  assert.throws(() => paperLedger(Array(11).fill({ ...fill, dollars: '1000' })));
});
