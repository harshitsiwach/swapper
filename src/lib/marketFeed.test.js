import assert from 'node:assert/strict';
import test from 'node:test';
import { publicTrades, tradeLifetime } from './marketFeed.js';
import { units } from './perps/market.js';

test('public prints are recent, exact, unique, in market and stripped of counterparties', () => {
  const now = 1798824600000;
  const row = { coin: 'BTC', side: 'A', tid: 123, px: '50300.1', sz: '0.00009', time: now - 1,
    users: ['buyer', 'seller'], hash: 'private-to-this-response' };
  const rejected = [{ time: now + 1 }, { time: now - tradeLifetime }, { coin: 'XYZ' }, { side: 'LONG' },
    { sz: '0' }, { px: '-5' }, { px: 50300.1 }, { time: true }, { tid: '123' }, { tid: 1e18 }];
  const rows = [row, ...rejected.map((bad, i) => ({ ...row, tid: i, ...bad })), null, row,
    { ...row, time: now, side: 'B' }];
  const trades = publicTrades('BTC', rows, now);
  assert.equal(trades.length, 2);
  assert.equal(trades[0].buy, true);
  assert.deepEqual(trades[1], { id: `BTC:${row.time}:123`, time: row.time, buy: false,
    price: units('50300.1'), size: units('0.00009'), notional: units('4.527009') });
  assert.throws(() => publicTrades('XYZ', rows, now));
  assert.throws(() => publicTrades('BTC', { error: true }, now));
});
