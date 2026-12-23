import { baseUnitsToDecimalString, decimalToBaseUnits } from './amount.js';
import { CHAIN_META } from './assets.js';
import { scale } from './market.js';
import { symbols, uniqueList } from './swappy.js';

export const feeChains = Object.keys(CHAIN_META).filter(id => CHAIN_META[id].type !== 'hyperliquid');
export const feeUnit = chain => chain === 'solana' ? 'micro-lamports/CU' : chain === 'bitcoin' ? 'sat/vB' : 'gwei';
export const feedFor = rule => rule.kind === 'gas' ? rule.chain : 'prices';

export function watchlist(items) {
  if (!uniqueList(items, symbols) || !items.length) throw new Error('Choose at least one supported market.');
  return items;
}

export function targetRule(input) {
  const { kind, chain, symbol, currency, direction, target } = input;
  const gas = kind === 'gas';
  if (gas ? !feeChains.includes(chain) || direction !== 'below' :
    kind !== 'price' || !symbols.includes(symbol) || symbol === currency ||
    !(currency === 'USD' || symbols.includes(currency)) || !['above', 'below'].includes(direction)) {
    throw new Error('Choose a market or network and direction.');
  }
  const precision = !gas ? 18 : feeUnit(chain) === 'gwei' ? 9 : 0;
  if (typeof target !== 'string' || !/^(?:\d{1,16}(?:\.\d+)?|\.\d+)$/.test(target) ||
      (target.split('.')[1]?.length ?? 0) > precision) {
    throw new Error(precision ? `Use a decimal with up to ${precision} places, without commas.` : 'Use a whole number.');
  }
  const units = decimalToBaseUnits(target, precision);
  if (!units && !(gas && chain === 'solana')) throw new Error('Enter a target greater than zero.');
  return { kind, ...(gas ? { chain } : { symbol, currency }), direction, target: baseUnitsToDecimalString(units, precision) };
}

export const ruleId = rule => `${rule.chain ?? `${rule.symbol}/${rule.currency}`}:${rule.direction}:${rule.target}`;

export function alertList(items) {
  if (!Array.isArray(items) || items.length > 24) throw new Error('Keep up to 24 alerts. Remove one to make room.');
  const seen = new Set();
  return items.map(item => {
    const rule = targetRule(item);
    const id = ruleId(rule);
    if (seen.has(id)) throw new Error('This alert is already on your list.');
    seen.add(id);
    const { created, hit = null } = item;
    if (!Number.isSafeInteger(created) || created < 1 ||
        (hit !== null && (!Number.isSafeInteger(hit) || hit < created))) throw new Error('Check saved alert times.');
    return { ...rule, created, hit, read: hit !== null && item.read === true };
  });
}

// Compare ratios before display rounding. An unavailable rate or an observation
// from before the alert was set cannot fire a notification.
export function observation(rule, data, now) {
  const sample = data?.[feedFor(rule)];
  if (!sample || sample.checked > now || now - sample.checked > 90000) return null;
  const gas = rule.kind === 'gas';
  const value = gas ? sample.value : sample.values[rule.symbol];
  const divisor = gas || rule.currency === 'USD' ? scale : sample.values[rule.currency];
  if (value == null || !divisor) return null;
  return { value, divisor, checked: sample.checked };
}

export function checkAlerts(rules, data, now) {
  return rules.map(rule => {
    if (rule.hit) return rule;
    const sample = observation(rule, data, now);
    if (!sample || sample.checked < rule.created) return rule;
    const difference = sample.value * scale - decimalToBaseUnits(rule.target, 18) * sample.divisor;
    return (rule.direction === 'above' ? difference >= 0n : difference <= 0n) ? { ...rule, hit: sample.checked } : rule;
  });
}
