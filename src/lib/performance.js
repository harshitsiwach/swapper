import { simulate } from './lab.js';
import { duration, history, rates } from './market.js';
import { copyLimit, readStrategy, strategyLibrary } from './strategies.js';

const spacing = { week: 1800000, month: 7200000, year: 86400000 };
export const intervalLabels = { week: '30 min', month: '2 hours', year: '1 day' };
const timestamp = n => Number.isSafeInteger(n) && n > 0 && n < 8640000000000000;
const validPrice = s => typeof s === 'string' && /^[1-9]\d{0,33}$/.test(s);
export const newTrack = (code, since) => ({ code, since, samples: [], mark: null });

// Keep the timestamp, rule and its public observations in one atomic record.
// Pre-tracker installs stored just the codes and have no reliable start date.
export function restoreTracks(raw) {
  function invalid() { throw new Error('Cannot verify strategy records. Reopen My copies.'); }
  if (!Array.isArray(raw) || raw.length > copyLimit) invalid();
  const rows = raw.map(item => typeof item === 'string' ? newTrack(item, null) : item);
  strategyLibrary(rows.map(item => item.code));
  for (const { code, since, samples, mark } of rows) {
    const { period } = readStrategy(code);
    if (!Array.isArray(samples) || samples.length > 400) invalid();
    if (since === null) {
      if (samples.length || mark !== null) invalid();
      continue;
    }
    const end = since + duration(period);
    const valid = p => timestamp(p.time) && p.time >= since && p.time <= end && validPrice(p.value);
    if (!timestamp(since) || !timestamp(end) || samples.some((p, i) =>
      !valid(p) || (i > 0 && p.time - samples[i - 1].time < spacing[period])) ||
      (mark !== null && (!samples.length || !valid(mark) || mark.time <= samples.at(-1).time))) invalid();
  }
  return rows;
}

export function updateTrack(item, points, spot, now) {
  if (!item.since) return item;
  const { period } = readStrategy(item.code);
  const end = Math.min(now, item.since + duration(period));
  const samples = [...item.samples];
  let mark = item.mark;
  const eligible = p => timestamp(p.time) && p.time >= item.since && p.time <= end &&
    typeof p.value === 'bigint' && validPrice(String(p.value));
  for (const point of points) {
    if (!eligible(point) || (samples.length && point.time - samples.at(-1).time < spacing[period])) continue;
    samples.push({ time: point.time, value: String(point.value) });
  }
  // Only the opening spot may seed a decision. Subsequent refreshes mark
  // holdings but cannot produce extra signals or execute pending ones.
  if (spot && eligible(spot) && now - spot.time <= 60000) {
    const fresh = { time: spot.time, value: String(spot.value) };
    if (!samples.length) samples.push(fresh);
    else if (spot.time > (mark?.time ?? item.since)) mark = fresh;
  }
  if (mark && mark.time <= samples.at(-1).time) mark = null;
  return samples.length === item.samples.length && mark === item.mark ? item : { ...item, samples, mark };
}

export async function refreshTracks(tracks) {
  const checked = Date.now();
  const spot = rates(true).catch(() => null);
  let partial = false;
  const next = await Promise.all(tracks.map(async item => {
    if (!item.since) return item;
    const { symbol, period } = readStrategy(item.code);
    const ended = checked >= item.since + duration(period);
    let points = [];
    if (checked - (item.samples.at(-1)?.time ?? item.since) >= spacing[period]) {
      try { points = (await history(symbol, period)).points; }
      catch { partial = true; }
    }
    const snapshot = await spot;
    const quote = snapshot?.values[symbol] && { time: snapshot.checked, value: snapshot.values[symbol] };
    if (!ended && !quote) partial = true;
    return updateTrack(item, points, quote, Date.now());
  }));
  return { checked, partial, next: next.some((item, i) => item !== tracks[i]) ? next : null };
}

export function forwardReport({ code, since, samples, mark }) {
  if (!samples.length) return null;
  const { period, size, rule } = readStrategy(code);
  const points = (mark ? [...samples, mark] : samples).map(p => ({ time: p.time, value: BigInt(p.value) }));
  const start = BigInt(size) * 100n;
  const once = simulate(points, start, i => i === 0 ? start : 0n);
  let high = points[0].value, slot = -1, window = 0;
  const gaps = [];
  function leading(i) {
    const sum = n => points.slice(i - n, i).reduce((total, p) => total + p.value, 0n);
    return sum(rule.fast) * BigInt(rule.slow) > sum(rule.slow) * BigInt(rule.fast);
  }
  const run = simulate(points, start, (i, time, cash, held) => {
    if (i >= samples.length) return 0n;
    const previous = points[i - 1];
    if (time - (previous?.time ?? since) > 2 * spacing[period]) {
      gaps.push(i);
      window = i;
      if (!held) high = points[i].value;
    }
    if (rule.kind === 'split') {
      const due = Math.min(3, Math.floor((time - since) * 4 / duration(period)));
      if (due <= slot) return 0n;
      slot = due;
      return start / 4n;
    }
    if (rule.kind === 'dip') {
      if (i === window) return 0n;
      if (held) {
        if (previous.value < high) return 0n;
        high = previous.value;
        return 'exit';
      }
      if (previous.value > high) high = previous.value;
      return previous.value * 100n <= high * BigInt(100 - rule.drop) ? cash / 2n : 0n;
    }
    if (i - window < rule.slow) return 0n;
    const above = leading(i);
    if (above === held) return 0n;
    return above ? cash * BigInt(rule.allocation) / 100n : 'exit';
  });
  const wins = run.exits.filter((sale, i) => run.curve[sale].value > (run.curve[run.entries[i] - 1]?.value ?? start)).length;
  const realized = (run.curve[run.exits.at(-1)]?.value ?? start) - start;
  const held = run.entries.length > run.exits.length;
  const count = samples.length - window;
  const last = points[samples.length - 1].value;
  let decision;
  if (rule.kind === 'split') decision = `Holding after ${run.entries.length} of 4 scheduled buys.`;
  else if (rule.kind === 'dip') {
    if (held) decision = last >= high ? 'Recovery signal. Paper exit at the next sample.' : 'Holding for a return to the pre-dip high.';
    else decision = last * 100n <= high * BigInt(100 - rule.drop) ? 'Dip signal. Paper buy at the next sample.' :
      `In cash. Watching for a ${rule.drop}% drop.`;
  } else if (count < rule.slow) decision = `Collecting prices: ${count} of ${rule.slow}.`;
  else if (leading(samples.length) !== held) decision = held ? 'Trend reversed. Paper exit at the next sample.' : 'Trend signal. Paper buy at the next sample.';
  else decision = held ? 'Holding while the fast average leads.' : 'In cash until the fast average leads.';
  return { start, points, run, once, net: run.end - start, realized, gaps, wins, decision };
}

export const winLabel = (wins, closed) => closed ? `${wins}/${closed} (${Math.round(wins * 100 / closed)}%)` : 'No exits';
