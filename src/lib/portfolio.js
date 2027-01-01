import { decimalToBaseUnits } from './amount.js';
import { round, scale } from './market.js';
import { units } from './perps/market.js';
import { equity, positionValue } from './perps/paper.js';

const usdCents = value => value < 0n ? -round(-value * 100n, scale) : round(value * 100n, scale);

// The manual desk debits fees immediately. Only the return on open
// collateral is unrealized. Do not parse the bounded text journal for P&L.
export function paperSnapshot(book, markets, now) {
  const cash = units(book.cash);
  const collateral = book.positions.reduce((sum, p) => sum + units(p.margin) + units(p.funding), 0n);
  const current = book.positions.every(p => markets?.get(p.coin)?.checked <= now);
  const value = current ? equity(book, markets, now) : null;
  const paidIn = cash + collateral;
  const available = usdCents(cash);
  const positions = book.positions.map(p => {
    const row = markets?.get(p.coin);
    const fresh = row?.network === 'mainnet' && row.checked <= now && now - row.checked < 15000;
    return { ...p, cents: fresh ? usdCents(positionValue(p, row.mark)) : null };
  });
  return { available, positions, total: value == null ? null : usdCents(value),
    realized: usdCents(paidIn - 10000n * scale), unrealized: value == null ? null : usdCents(value - paidIn),
    breakdown: value == null ? [] : [{ label: 'Free cash', cents: available }, { label: 'Positions', cents: usdCents(value - cash) }] };
}

export function mainnetSnapshot(account, now) {
  const valid = time => time <= now && now - time < 15000;
  if (account?.network !== 'mainnet' || !valid(account.checked) || !valid(account.time)) return null;
  return { equity: usdCents(account.equity), realized: account.realized == null ? null : usdCents(account.realized),
    unrealized: usdCents(account.positions.reduce((sum, p) => sum + p.pnl, 0n)) };
}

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
