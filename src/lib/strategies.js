import { drops, sizes, validTrend, windows } from './lab.js';
import { symbols } from './market.js';

export const strategyKey = 'swapper-strategies-v1';
export const copyLimit = 12;
export const starterRules = [
  { kind: 'split' },
  { kind: 'trend', fast: 5, slow: 20, allocation: 50 },
  { kind: 'dip', drop: 5 },
];

function invalid() {
  throw new Error('Invalid strategy. Paste just the SWAPPY1 code, without any extra instructions.');
}

// Shared with iPhone. Only bounded replay settings cross the clipboard, never
// a script, URL, balance, trade, or a claim about performance.
export function strategyCode({ symbol, size, period, rule }) {
  if (!symbols.includes(symbol) || typeof size !== 'string' || !Object.hasOwn(sizes, size) ||
      typeof period !== 'string' || !Object.hasOwn(windows, period)) invalid();
  const prefix = `SWAPPY1:${symbol}:${windows[period]}:${size}:`;
  if (rule?.kind === 'split') return prefix + 'SPLIT';
  if (rule?.kind === 'trend' && validTrend(rule)) return `${prefix}TREND:${rule.fast}:${rule.slow}:${rule.allocation}`;
  if (rule?.kind === 'dip' && drops.includes(rule.drop)) return `${prefix}DIP:${rule.drop}`;
  invalid();
}

export function readStrategy(raw) {
  if (typeof raw !== 'string' || raw.length > 80 || /[^\x00-\x7f]/.test(raw)) invalid();
  const code = raw.trim().toUpperCase();
  const [, symbol, window, size, type, first, slow, allocation] = code.split(':');
  const period = Object.keys(windows).find(key => windows[key] === window);
  const rule = { kind: type?.toLowerCase() };
  if (type === 'DIP') rule.drop = Number(first);
  if (type === 'TREND') Object.assign(rule, { fast: Number(first), slow: Number(slow), allocation: Number(allocation) });
  const plan = { symbol, size, period, rule };
  if (strategyCode(plan) !== code) invalid();
  return plan;
}

export function strategyLibrary(codes) {
  if (!Array.isArray(codes) || codes.length > copyLimit || new Set(codes).size !== codes.length ||
      codes.some(code => strategyCode(readStrategy(code)) !== code)) invalid();
  return codes;
}
