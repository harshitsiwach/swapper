import { drops, validTrend } from '../lab.js';
import { duration, percent, scale } from '../market.js';
import { readStrategy } from '../strategies.js';
import { ceil, checkedBook, decimal, ensure, intervals, positive, priceLabel, recent, ticket, units, validCoin } from './market.js';
import { equity, fillPaper, journal, newBook, positionValue, restoreBook, settle } from './paper.js';

export const pilotKey = 'swapper-perps-pilot-v1';
export const plans = { split: 'Steady buys', trend: 'Follow the trend', dip: 'Dip and rebound' };
export const horizons = { day: '1 day', week: '1 week', month: '1 month', year: '1 year' };
export const lossLimits = [5, 10, 20];
export const profitTargets = [0, 10, 25, 50];
export const replayIntervals = { day: '15m', week: '1h', month: '4h', year: '1d' };

function validate({ coin, rule, budget, period, loss, leverage, target = 0 }) {
  ensure(validCoin(coin) && ['100', '500', '1000'].includes(budget) && Object.hasOwn(horizons, period) &&
    lossLimits.includes(loss) && profitTargets.includes(target) && [1, 2, 3].includes(leverage) &&
    (rule.kind === 'split' || (rule.kind === 'dip' && drops.includes(rule.drop)) ||
      (rule.kind === 'trend' && validTrend(rule))), 'Choose supported paper settings.');
}

// Parse the entire sentence, never a prefix. This is a proposal, not a
// command, and cannot carry an address, live flag or executable expression.
export function proposePilot(text) {
  const invalid = 'Use the example format, $100, $500 or $1,000, a 3%, 5% or 10% dip and a loss of 5%, 10% or 20% of budget.';
  ensure(typeof text === 'string' && text.length <= 180, invalid);
  if (/^\s*SWAPPY1:/i.test(text)) {
    const { symbol, rule, size, period } = readStrategy(text);
    return { coin: symbol, rule, budget: size, period, leverage: 1, loss: 10, target: 0 };
  }
  ensure(!/[^\x20-\x7e]/.test(text), invalid);
  const prompt = text.trim().toLowerCase().replace(/\s+/g, ' ');
  const match = /^watch ([a-z0-9]{1,16}) with (?:a )?\$(100|500|1,?000)(?: practice budget)?(?: at ([123])x)?[.,] (?:buy (?:after )?a (3|5|10)% dip(?:, sell when it recovers)?|follow the trend|make four buys)[.,] (?:and )?(?:stop|pause) if i lose \$(\d{1,3})\.?$/.exec(prompt);
  ensure(match, invalid);
  const [, name, amount, leverage, drop, dollars] = match;
  const budget = amount.replace(',', '');
  const loss = lossLimits.find(n => BigInt(budget) * BigInt(n) === BigInt(dollars) * 100n);
  ensure(loss, invalid);
  const rule = drop ? { kind: 'dip', drop: Number(drop) } : prompt.includes('follow the trend') ?
    { kind: 'trend', fast: 5, slow: 20, allocation: 50 } : { kind: 'split' };
  return { coin: name.toUpperCase(), rule, budget, period: 'day', leverage: Number(leverage || 1), loss, target: 0 };
}

export function restorePilot(p) {
  validate(p);
  restoreBook(p.book);
  if (p.score !== undefined) {
    const { mark, wins, closed } = p.score;
    ensure(positive(mark) && Number.isSafeInteger(closed) && closed >= 0 && closed <= p.count &&
      Number.isSafeInteger(wins) && wins >= 0 && wins <= closed);
  }
  ensure(p.book.positions.length <= 1 && p.book.positions.every(row =>
    row.coin === p.coin && row.leverage === p.leverage && row.side === 'long') &&
    Array.isArray(p.samples) && p.samples.length <= 50 && p.samples.every(positive) && positive(p.high) &&
    Number.isSafeInteger(p.started) && p.started > 0 && p.started < 8640000000000000 - duration(p.period) &&
    Number.isSafeInteger(p.last) && p.last > 0 && p.last < 8640000000000000 && Number.isSafeInteger(p.count) && p.count > 0 &&
    (p.depthTime === undefined || Number.isSafeInteger(p.depthTime)) &&
    Number.isInteger(p.parts) && p.parts >= 0 && p.parts <= 4 &&
    [null, 'enter', 'exit'].includes(p.pending) && ['watching', 'paused', 'finished'].includes(p.status) &&
    (p.pending === null || (p.pending === 'exit') === !!p.book.positions.length) &&
    typeof p.reason === 'string' && p.reason.length <= 240);
  return p;
}

// Count round trips, not installments or winning price ticks. Compute the
// result from cash returned after funding and fees, not the bounded journal.
function recordBook(p, book, row) {
  if (!p.score) return { ...p, book };
  const score = { ...p.score, mark: decimal(row.mark) };
  const held = p.book.positions[0];
  if (held && !book.positions.length) {
    score.closed++;
    if (units(book.cash) > units(p.book.cash) + units(held.margin) + units(held.fees)) score.wins++;
  }
  return { ...p, book, score };
}

export function pilotNet(p) {
  const held = p.book.positions[0];
  if (held && !p.score) return null;
  return units(p.book.cash) - units(p.budget) + (held ? positionValue(held, units(p.score.mark)) : 0n);
}

function decision(p, time, reason, changes = {}) {
  return { ...p, ...changes, reason, book: journal(p.book, time, reason) };
}

export function startPilot(plan, row, book, now) {
  validate(plan);
  checkedBook(row, book, now);
  ensure(row.network === 'mainnet' && plan.coin === row.coin && plan.leverage <= row.max);
  return decision({
    ...plan, book: newBook(plan.budget), started: now, last: row.checked, depthTime: book.time, status: 'watching',
    score: { mark: decimal(row.mark), closed: 0, wins: 0 },
    count: 1, high: decimal(row.mark), samples: [decimal(row.mark)], pending: null, parts: 0,
  }, now, `Started ${plans[plan.rule.kind]} on ${row.coin} at ${priceLabel(row.mark)}. Paper only.`);
}

export function pausePilot(p, now, reason = 'Paused. Any open position remains in the simulation.') {
  return decision(p, now, reason, { status: 'paused', pending: null });
}

export function resumePilot(p, row, book, now) {
  checkedBook(row, book, now);
  ensure(p.status !== 'finished' && row.network === 'mainnet' && row.coin === p.coin && row.checked >= p.last &&
    book.time >= (p.depthTime ?? 0) && p.leverage <= row.max);
  // Keep a held dip's recovery target, but never trigger on moves while away.
  const high = p.book.positions.length ? p.high : decimal(row.mark);
  const resumed = decision(p, now, 'Resumed with a new observation. Missed signals were not replayed.', {
    high, status: 'watching', samples: [decimal(row.mark)], pending: null,
  });
  // A stop applies to the first observed mark on return, not the next tick.
  return observe(resumed, row, book, now, true);
}

export function finishPilot(p, row, book, now, reason = 'Stopped by you.') {
  if (row?.coin === p.coin && row.checked > p.last) {
    p = { ...recordBook(p, settle(p.book, new Map([[row.coin, row]]), now), row), last: row.checked };
  }
  const position = p.book.positions[0];
  if (position) {
    ensure(row?.coin === p.coin);
    const close = ticket(row, book, { side: 'long', leverage: p.leverage, closeSize: units(position.size) }, now);
    p = recordBook(p, fillPaper(p.book, close, now), row);
  }
  return decision(p, now, reason, { status: 'finished', pending: null });
}

function signal(p, row) {
  const { rule, samples } = p;
  const held = !!p.book.positions.length;
  if (rule.kind === 'trend') {
    if (samples.length < rule.slow) return null;
    const sum = n => samples.slice(-n).reduce((total, item) => total + units(item), 0n);
    const above = sum(rule.fast) * BigInt(rule.slow) > sum(rule.slow) * BigInt(rule.fast);
    if (above !== held) return above ? 'enter' : 'exit';
  }
  if (rule.kind === 'dip') {
    if (held && row.mark >= units(p.high)) return 'exit';
    if (!held && row.mark * 100n <= units(p.high) * BigInt(100 - rule.drop)) return 'enter';
  }
  return null;
}

function enter(p, row, book, now) {
  const percent = p.rule.kind === 'split' ? 25 : p.rule.kind === 'trend' ? p.rule.allocation : 50;
  const cash = units(p.book.cash);
  const available = p.rule.kind === 'split' ? units(p.budget) : cash < units(p.budget) ? cash : units(p.budget);
  // Leave room for entry fees and round the budget down to whole cents.
  const budget = decimal((available * BigInt(percent) * 998n / 1000n / scale) * (scale / 100n));
  const order = ticket(row, book, { side: 'long', budget, leverage: p.leverage }, now);
  return fillPaper(p.book, order, now, p.rule.kind === 'split');
}

function observe(previous, row, book, now, includeFunding) {
  const rows = new Map([[row.coin, row]]);
  const value = settle(previous.book, rows, now, includeFunding);
  const p = { ...recordBook(previous, value, row), last: row.checked, depthTime: book.time, count: previous.count + 1 };
  if (previous.book.positions.length && !value.positions.length) {
    return decision(p, now, 'Liquidation ended this run.', { status: 'finished', pending: null });
  }
  const net = equity(p.book, rows, now) * 100n;
  const stop = net <= units(p.budget) * BigInt(100 - p.loss);
  const take = p.target && net >= units(p.budget) * BigInt(100 + p.target);
  try {
    if (stop || take || now >= p.started + duration(p.period)) {
      return finishPilot(p, row, book, now, stop ? 'Loss limit reached. Run stopped.' :
        take ? 'Profit target reached. Run stopped.' : 'Time limit reached. Run stopped.');
    }
    return p;
  } catch (error) {
    return pausePilot(p, now, `No paper exit. ${error.message}`);
  }
}

// One decision per new quote, never a timer replay of a missed price.
export function advancePilot(previous, row, book, now, replayStep = 0) {
  if (previous.status !== 'watching') return previous;
  if (!row || row.coin !== previous.coin || row.network !== 'mainnet' || now < previous.last ||
      now - previous.last > (replayStep || 30000) || (!replayStep && previous.pending && !recent(previous.depthTime, now))) {
    return pausePilot(previous, now, 'Price gap. Resume to watch fresh prices; missed entries will not run.');
  }
  if (row.checked <= previous.last) return previous;
  try { checkedBook(row, book, now); }
  catch (error) { return pausePilot(previous, now, error.message); }
  if (book.time <= previous.depthTime) return previous;
  let p = observe(previous, row, book, now, !replayStep);
  if (p.status !== 'watching') return p;
  try {
    if (p.rule.kind === 'split') {
      const due = Math.floor((now - p.started) * 4 / duration(p.period)) + 1;
      if (due <= p.parts) return { ...p, reason: `Holding after slot ${p.parts} of 4. No buy due.` };
      if (due > p.parts + 1) p = decision(p, now, 'Skipped scheduled buys while away.');
      return { ...p, parts: due, book: enter(p, row, book, now), reason: `Scheduled buy ${due} of 4.` };
    }
    if (p.pending === 'enter') {
      p = { ...p, book: enter(p, row, book, now), reason: 'Opened on the observation after the signal.' };
    } else if (p.pending === 'exit') {
      const order = ticket(row, book, { side: 'long', leverage: p.leverage, closeSize: units(p.book.positions[0].size) }, now);
      p = { ...recordBook(p, fillPaper(p.book, order, now), row), high: decimal(row.mark), reason: 'Closed after the exit signal.' };
    }
  } catch (error) {
    return pausePilot(p, now, `No paper fill. ${error.message}`);
  }
  if (!p.book.positions.length && row.mark > units(p.high)) p.high = decimal(row.mark);
  p.samples = [...p.samples.slice(-49), decimal(row.mark)];
  p.pending = signal(p, row);
  if (p.pending) return decision(p, now, `${p.pending === 'enter' ? 'Entry' : 'Exit'} signal at ${priceLabel(row.mark)}. Waiting for the next price.`);
  if (previous.pending) return p;
  const held = p.book.positions.length > 0;
  const reason = p.rule.kind === 'dip' ? held ? 'Holding until recovery.' : `Waiting for a ${p.rule.drop}% dip.` :
    p.samples.length < p.rule.slow ? `Collecting ${p.rule.slow} samples before comparing averages.` :
    held ? 'Holding. Fast average is above slow.' : 'No entry. Fast average is not above slow.';
  return reason === p.reason ? p : decision(p, now, reason);
}

// Historical candles have no past book. Use an explicit 5 bp adverse fill,
// never today's depth, funding or a candle's future high/low.
export function replayPilot(plan, market, history) {
  validate(plan);
  const step = intervals[replayIntervals[plan.period]];
  const count = duration(plan.period) / step + 1;
  const closes = history.candles.filter(c => c.time + step <= history.checked).slice(-count);
  ensure(closes.length === count && history.checked - closes.at(-1).time < 2 * step &&
    closes.every((c, i) => !i || c.time === closes[i - 1].time + step), 'Not enough consecutive closed candles. Try a shorter run.');
  let pilot, peak = units(plan.budget), draw = 0n, entries = 0;
  for (const c of closes) {
    const time = c.time + step, mark = c.close, cost = ceil(mark, 2000n);
    const row = { ...market, checked: time, mark, oracle: mark, funding: 0n };
    const depth = units('5000') * scale / mark;
    const book = { time, coin: row.coin, network: row.network,
      bids: [{ px: mark - cost, size: depth }], asks: [{ px: mark + cost, size: depth }] };
    const before = units(pilot?.book.positions[0]?.size ?? '0');
    pilot = pilot ? advancePilot(pilot, row, book, time, step) : startPilot(plan, row, book, time);
    ensure(pilot.status !== 'paused', pilot.reason);
    if (units(pilot.book.positions[0]?.size ?? '0') > before) entries++;
    const current = equity(pilot.book, new Map([[row.coin, row]]), time);
    if (current > peak) peak = current;
    const loss = (peak - current) * scale / peak;
    if (loss > draw) draw = loss;
    if (pilot.status === 'finished') break;
  }
  return { entries, end: units(pilot.book.cash), drawdown: percent(draw, scale), reason: pilot.reason };
}
