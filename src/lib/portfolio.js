import { decimalToBaseUnits } from './amount.js';
import { round, scale } from './market.js';

// Wallet amounts and USD prices have independent availability. Keep every
// missing observation visible instead of treating a failed read as zero.
export function portfolioSnapshot(holdings, rates, now, day) {
  const fresh = sample => sample?.checked <= now && now - sample.checked < 90000;
  const prices = fresh(rates) ? rates.values : null;
  const series = fresh(day) ? day.rows : [];
  const networks = new Map();
  const cents = value => round(value * 100n, scale * scale);
  let sum = 0n, complete = true;
  const rows = holdings.map(({ asset, amount }) => {
    const valid = typeof amount === 'string' && /^\d{1,78}(?:\.\d{1,77})?$/.test(amount);
    const units = valid && asset.decimals != null && (amount.split('.')[1]?.length ?? 0) <= asset.decimals
      ? decimalToBaseUnits(amount, asset.decimals) : null;
    const price = !asset.custom && prices?.[asset.ticker];
    const scaled = units !== null && asset.decimals <= 18 ? units * 10n ** BigInt(18 - asset.decimals) : null;
    const value = valid && /^0+(?:\.0+)?$/.test(amount) ? 0n : scaled !== null && price ? scaled * price : null;
    const prior = series.find(row => row.symbol === asset.ticker)?.first.value;
    const effect = value !== null && prior && scaled !== null ? cents(value) - cents(scaled * prior) : null;
    if (value === null) complete = false;
    else {
      sum += value;
      networks.set(asset.chain, (networks.get(asset.chain) ?? 0n) + value);
    }
    return { asset, amount: valid ? amount : null, cents: value === null ? null : cents(value), effect };
  });
  const breakdown = complete ? [...networks].sort((a, b) => a[1] === b[1] ? 0 : a[1] > b[1] ? -1 : 1)
    .map(([chain, value]) => ({ chain, cents: cents(value) })) : [];
  return { rows, total: complete ? cents(sum) : null, breakdown };
}
