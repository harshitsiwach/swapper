import test from 'node:test';
import assert from 'node:assert/strict';
import { duration, scale } from './market.js';
import { forwardReport, newTrack, restoreTracks, updateTrack, winLabel } from './performance.js';
import { interpret } from './swappy.js';

const since = Date.UTC(2026, 0, 12);
const code = 'SWAPPY1:SOL:1W:100:DIP:10';
const point = (slot, price) => ({ time: since + slot * 1800000, value: BigInt(price) * scale });
const copy = newTrack(code, since);
const history = [point(-1, 400), point(0, 50), point(1, 45), point(2, 40), point(3, 50), point(4, 60), point(5, 70)];

test('copy performance ignores earlier history, futures, stale spots and repeated refreshes', () => {
  const signal = updateTrack(copy, history, null, history[2].time);
  assert.equal(signal.samples.length, 2);
  assert.match(forwardReport(signal).decision, /next sample/);
  const spot = point(1.5, 20);
  const marked = updateTrack(signal, [], spot, spot.time);
  assert.deepEqual(forwardReport(marked).run.entries, []);
  assert.equal(updateTrack(marked, [], spot, spot.time), marked);
  assert.equal(updateTrack(copy, [], spot, spot.time + 60001), copy);
  const held = forwardReport(updateTrack(marked, history, null, history[4].time));
  assert.equal(held.realized, 0n);
  assert.equal(held.net, 1188n);
  assert.equal(winLabel(held.wins, held.run.exits.length), 'No exits');
  const final = updateTrack(marked, history, history[6], history[5].time);
  assert.equal(updateTrack(final, history, null, history[5].time), final);
  const report = forwardReport(restoreTracks(JSON.parse(JSON.stringify([final])))[0]);
  assert.deepEqual(report.run.entries, [2]);
  assert.deepEqual(report.run.exits, [4]);
  assert.equal(report.run.end, 12375n);
  assert.equal(report.once.end, 11940n);
  assert.equal(report.run.drawdown, '-0.50%');
  assert.equal(report.realized, 2375n);
  assert.equal(report.wins, 1);
  assert.equal(winLabel(report.wins, report.run.exits.length), '1/1 (100%)');
});

test('only net-positive exits win, and gaps reset a pending signal without creating a fill', () => {
  const loss = [50, 45, 50, 50].map((v, i) => point(i, v));
  const report = forwardReport(updateTrack(copy, loss, null, loss.at(-1).time));
  assert.deepEqual(report.run.exits, [3]);
  assert.equal(report.realized, -100n);
  assert.equal(report.wins, 0);
  const missing = [point(0, 50), point(1, 45), point(5, 32)];
  const interrupted = forwardReport(updateTrack(copy, missing, null, missing.at(-1).time));
  assert.deepEqual(interrupted.run.entries, []);
  assert.deepEqual(interrupted.gaps, [2]);
});

test('four-buy schedules skip missed quarters, stop at expiry and never imply closed wins', () => {
  const split = newTrack('SWAPPY1:BTC:1W:500:SPLIT', since);
  const prices = [point(0, 50), point(168, 40), point(252, 100), point(337, 200)];
  const track = updateTrack(split, prices, prices.at(-1), since + duration('week') * 2);
  const report = forwardReport(track);
  assert.deepEqual(report.run.entries, [0, 1, 2]);
  assert.equal(report.points.length, 3);
  assert.equal(report.realized, 0n);
  assert.equal(report.wins, 0);
});

test('moving averages use only the previous decision samples, not the latest mark', () => {
  const trend = newTrack('SWAPPY1:ETH:1W:100:TREND:2:12:50', since);
  const prices = Array.from({ length: 14 }, (_, i) => point(i, i === 11 ? 60 : i === 12 ? 40 : 50));
  const report = forwardReport(updateTrack(trend, prices, null, prices.at(-1).time));
  assert.deepEqual(report.run.entries, [12]);
  assert.deepEqual(report.run.exits, [13]);
  assert.equal(report.realized, 1138n);
});

test('legacy copies have no invented start; mixed invalid prices and dates block restore', () => {
  assert.deepEqual(interpret('Agent dashboard'), { page: 'agents' });
  assert.throws(() => interpret('Agent dashboard and sign an order'));
  const [older] = restoreTracks([code]);
  assert.equal(older.since, null);
  assert.equal(updateTrack(older, history, null, history[5].time), older);
  assert.equal(forwardReport(older), null);
  const sample = { value: '12345', time: since };
  for (const rows of [[copy, copy], [{ ...copy, since: -1 }], [{ ...copy, samples: [sample, sample] }],
    [{ ...copy, samples: [{ ...sample, value: '0' }] }], [{ ...copy, mark: sample }],
    [{ ...copy, samples: [{ ...sample, time: since - 1 }] }], [code + ':LIVE']]) {
    assert.throws(() => restoreTracks(rows));
  }
});
