import { duration, money, percent, round } from './market.js';
import { symbols } from './swappy.js';

export const sizes = { 100: '$100', 500: '$500', 1000: '$1,000' };
export const windows = { week: '1W', month: '1M', year: '1Y' };
export const fastOptions = [2, 5, 10];
export const slowOptions = [12, 20, 50];
export const allocations = [25, 50, 100];
export const paperKey = 'swapper-paper-v1';
export const openingCash = 1000000n;
export const fee = 50n;
// 18 decimal price x 12 decimal simulated coins -> integer cents.
const unitsPerCent = 10n ** 28n;
const coins = (cents, price) => (cents - fee) * unitsPerCent / price;
const mark = (units, price) => round(units * price, unitsPerCent);
const validSize = v => typeof v === 'string' && Object.hasOwn(sizes, v);
export const change = (value, start) => percent(value - start, start, true);

function simulate(points, start, decision) {
  let cash = start, position = 0n, peak = start, worst = start, worstPeak = start, invested = 0;
  const entries = [], exits = [];
  const curve = points.map(({ time, value }, i) => {
    const ticket = decision(i, time, cash, !!position, entries.length);
    if (ticket === 'exit') {
      const proceeds = mark(position, value);
      if (proceeds > fee) {
        cash += proceeds - fee;
        position = 0n;
        exits.push(i);
      }
    } else if (ticket > fee && ticket <= cash) {
      const units = coins(ticket, value);
      if (units > 0n) {
        position += units;
        cash -= ticket;
        entries.push(i);
      }
    }
    if (position && i + 1 < points.length) invested += points[i + 1].time - time;
    const equity = cash + mark(position, value);
    if (equity > peak) peak = equity;
    if (equity * worstPeak < worst * peak) { worst = equity; worstPeak = peak; }
    return { time, value: equity };
  });
  const exposure = percent(BigInt(invested), BigInt(points.at(-1).time - points[0].time));
  return { curve, entries, exits, exposure, end: curve.at(-1).value, drawdown: change(worst, worstPeak) };
}

export function backtest(points, dollars, period, now) {
  const span = duration(period), first = points[0]?.time, last = points.at(-1)?.time;
  if (!validSize(dollars) || !Object.hasOwn(windows, period) || points.length < 9 || points.length > 1000 ||
      last > now || now - last > span / 20 + 300000 || now - first > span + 300000 || last - first < span * 0.9 ||
      points.some(({ time, value }, i) => !Number.isSafeInteger(time) || typeof value !== 'bigint' || value <= 0n ||
        (i > 0 && (time - points[i - 1].time < 1000 || time - points[i - 1].time > span / 8)))) {
    throw new Error('Not enough recent Coinbase samples for this window.');
  }
  const start = BigInt(dollars) * 100n;
  const plan = count => simulate(points, start, (_, time, cash, held, buys) =>
    buys < count && (time - first) * count >= span * buys ? start / BigInt(count) : 0n);
  return { points, start, once: plan(1), split: plan(4) };
}

export function trendRun({ points, start }, { fast, slow, allocation }) {
  if (!fastOptions.includes(fast) || !slowOptions.includes(slow) || !allocations.includes(allocation) ||
      points.length <= slow) return null;
  const sums = [0n];
  for (const p of points) sums.push(sums.at(-1) + p.value);
  return simulate(points, start, (i, time, cash, held) => {
    if (i < slow) return 0n;
    // sums[i] excludes the execution price. Compare the exact means without division.
    const above = (sums[i] - sums[i - fast]) * BigInt(slow) > (sums[i] - sums[i - slow]) * BigInt(fast);
    if (above === held) return 0n;
    return above ? cash * BigInt(allocation) / 100n : 'exit';
  });
}

export function lesson(result, other, trend) {
  const gap = result.once.end - other.end;
  const winner = gap > 0n ? 'Buying once' : trend ? 'The moving average' : 'Four buys';
  const lead = gap ? `${winner} ended ${money(gap > 0n ? gap : -gap)} ahead.` : 'The two plans finished even.';
  return `${lead} ${trend ? `The rule held the coin for ${other.exposure} of the period. Time in cash can miss rebounds.`
    : 'Splitting the budget delayed exposure and cost $1.50 more.'}`;
}

function validPrice(v) {
  return typeof v === 'string' && /^[1-9]\d{0,33}$/.test(v);
}

// Rebuild from the local simulated fills, never from a stored balance. A missing
// mark leaves a gap in history; it must not show as a loss or use today's price.
export function paperLedger(raw) {
  const invalid = () => { throw new Error('Cannot replay these paper trades. Check the price, size and virtual cash.'); };
  if (!Array.isArray(raw)) invalid();
  let cash = openingCash;
  const positions = {}, equity = [], fills = [];
  for (const { symbol, time, value, dollars, marks = {} } of raw) {
    if (!symbols.includes(symbol) || !Number.isSafeInteger(time) || time <= 0 || time < fills.at(-1)?.time ||
        !validPrice(value) || !marks || typeof marks !== 'object' || Array.isArray(marks) ||
        Object.entries(marks).some(([key, v]) => !symbols.includes(key) || !validPrice(v))) invalid();
    const price = BigInt(value);
    if (dollars === null) {
      const proceeds = mark(positions[symbol] || 0n, price);
      if (proceeds <= fee) invalid();
      cash += proceeds - fee;
      delete positions[symbol];
    } else {
      if (!validSize(dollars)) invalid();
      const cost = BigInt(dollars) * 100n;
      const bought = coins(cost, price);
      if (cash < cost || !bought) invalid();
      cash -= cost;
      positions[symbol] = (positions[symbol] || 0n) + bought;
    }
    const observed = {};
    let total = cash, complete = true;
    for (const [held, units] of Object.entries(positions)) {
      if (held === symbol) total += mark(units, price);
      else if (validPrice(marks[held])) {
        observed[held] = marks[held];
        total += mark(units, BigInt(marks[held]));
      } else complete = false;
    }
    equity.push({ time, value: complete ? total : null });
    fills.push({ symbol, time, value, dollars, marks: observed });
  }
  return { cash, positions, fills, equity };
}

export function recordFill(previous, fill, snapshot, now) {
  if (fill.time > now || now - fill.time > 60000) throw new Error('Price expired. Refresh and preview the paper trade again.');
  const marks = snapshot?.checked === fill.time
    ? Object.fromEntries(Object.entries(snapshot.values).map(([key, value]) => [key, String(value)])) : {};
  return paperLedger([...previous, { ...fill, marks }]).fills;
}

export function paperTotal(book, snapshot, now) {
  let total = book.cash;
  for (const [symbol, units] of Object.entries(book.positions)) {
    if (!snapshot?.values?.[symbol] || snapshot.checked > now || now - snapshot.checked > 60000) return null;
    total += mark(units, snapshot.values[symbol]);
  }
  return total;
}
