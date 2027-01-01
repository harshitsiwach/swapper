import { scale } from '../market.js';
import { ceil, decimal, ensure, feeRate, positive, priceLabel, recent, signedUSD, units, usd, validCoin, xyzCoin } from './market.js';

export const paperKey = 'swapper-perps-paper-v1';
export const newBook = (cash = '10000') => ({ cash, positions: [], log: [] });
const timestamp = t => Number.isSafeInteger(t) && t >= 0 && t < 8640000000000000;
const hour = 3600000;
const direction = p => p.side === 'long' ? 1n : -1n;
const collateral = p => units(p.margin) + units(p.funding);

export function restoreBook(book) {
  ensure(units(book.cash) >= 0n && Array.isArray(book.positions) && book.positions.length <= 16 &&
    new Set(book.positions.map(p => p.coin)).size === book.positions.length &&
    Array.isArray(book.log) && book.log.length <= 80);
  for (const p of book.positions) {
    ensure((validCoin(p.coin) || xyzCoin(p.coin)) && ['long', 'short'].includes(p.side) &&
      Number.isInteger(p.leverage) && p.leverage > 0 &&
      Number.isInteger(p.max) && p.max >= p.leverage && p.max <= 100 &&
      timestamp(p.opened) && timestamp(p.last) && p.last >= p.opened &&
      positive(p.size) && positive(p.entry) && positive(p.margin) && collateral(p) > 0n && units(p.fees) >= 0n);
  }
  ensure(book.log.every(item => timestamp(item.time) && typeof item.text === 'string' && item.text.length <= 360));
  return book;
}

export function journal(book, time, text) {
  return { ...book, log: [{ time, text }, ...book.log].slice(0, 80) };
}

export const pnl = (p, mark) => direction(p) * (mark - units(p.entry)) * units(p.size) / scale;
export const positionValue = (p, mark) => {
  const remaining = collateral(p) + pnl(p, mark);
  return remaining > 0n ? remaining : 0n;
};

// Estimate isolated maintenance at half the initial requirement at the
// venue's first-tier maximum, not half the user's selected leverage.
export function liquidation(p) {
  const m = 2n * BigInt(p.max), sign = direction(p), size = units(p.size);
  const price = (units(p.entry) * size - sign * collateral(p) * scale) * m / ((m - sign) * size);
  return price > 0n ? price : 0n;
}

export function equity(book, rows, now) {
  let value = units(book.cash);
  for (const p of book.positions) {
    const row = rows?.get(p.coin);
    if (row?.network !== 'mainnet' || !recent(row.checked, now)) return null;
    value += positionValue(p, row.mark);
  }
  return value;
}

function remove(book, position, amount) {
  return { ...book, cash: decimal(units(book.cash) + amount), positions: book.positions.filter(p => p !== position) };
}

// Called only for observed mainnet paper marks. A gap in observations never
// becomes a series of invented hourly funding payments or historical fills.
export function settle(book, rows, now, includeFunding = true) {
  let next = book;
  for (const p of book.positions) {
    const row = rows?.get(p.coin);
    if (row?.network !== 'mainnet' || !recent(row.checked, now) || row.checked <= p.last) continue;
    let funding = units(p.funding);
    if (includeFunding && Math.floor(row.checked / hour) > Math.floor(p.last / hour)) {
      if (row.checked - p.last <= 30000) {
        const payment = -direction(p) * units(p.size) * row.oracle * row.funding / (scale * scale);
        funding += payment;
        next = journal(next, row.checked, `${p.coin} estimated hourly funding ${signedUSD(payment)}.`);
      } else {
        next = journal(next, row.checked, `${p.coin} funding skipped across a gap. No prices were backfilled.`);
      }
    }
    const updated = { ...p, funding: decimal(funding), last: row.checked, max: Math.max(p.leverage, row.max) };
    const remaining = collateral(updated) + pnl(updated, row.mark);
    const maintenance = ceil(units(p.size) * row.mark, 2n * BigInt(row.max) * scale);
    if (remaining <= maintenance || collateral(updated) <= 0n) {
      next = journal(remove(next, p, 0n), row.checked,
        `${p.coin} ${p.side} liquidated at mark ${priceLabel(row.mark)}. Lost ${usd(units(p.margin))} isolated margin.`);
    } else {
      next = { ...next, positions: next.positions.map(item => item === p ? updated : item) };
    }
  }
  return next;
}

export function fillPaper(book, quote, now, installment = false) {
  const { coin, side, size, price, margin, fee, leverage, max, closing } = quote;
  ensure(quote.network === 'mainnet' && quote.rate === feeRate && recent(quote.time, now) && quote.expires > now,
    'Paper price expired. Review again with fresh prices.');
  const current = book.positions.find(p => p.coin === coin);
  if (closing) {
    ensure(current?.side === side && units(current.size) === size && current.leverage === leverage,
      'The paper position changed. Check it before closing.');
    const proceeds = collateral(current) + pnl(current, price) - fee;
    const returned = proceeds > 0n ? proceeds : 0n;
    const net = returned - units(current.margin) - units(current.fees);
    return journal(remove(book, current, returned), now,
      `Closed ${coin} ${side} at ${priceLabel(price)}. Net ${signedUSD(net)} including fees and observed funding.`);
  }
  ensure(!current || (installment && current.side === side && current.leverage === leverage),
    'Close the existing position first.');
  ensure(current || book.positions.length < 16, 'Close a paper position to make space.');
  ensure(margin + fee <= units(book.cash), 'Not enough free paper cash for margin and fees.');
  const held = current ? units(current.size) : 0n;
  const total = held + size;
  const entry = current ? (units(current.entry) * held + price * size) / total : price;
  const position = {
    coin, side, leverage, max, opened: current?.opened ?? now, last: now, size: decimal(total), entry: decimal(entry),
    margin: decimal(margin + units(current?.margin ?? '0')), funding: current?.funding ?? '0',
    fees: decimal(fee + units(current?.fees ?? '0')),
  };
  return journal({
    ...book, cash: decimal(units(book.cash) - margin - fee),
    positions: [position, ...book.positions.filter(p => p !== current)],
  }, now, `${current ? 'Added' : 'Opened'} ${decimal(size)} ${coin} ${side} at ${priceLabel(price)}. ${leverage}x isolated, ${usd(fee)} fee.`);
}
