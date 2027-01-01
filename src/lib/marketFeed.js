import { scale } from './market.js';
import { ensure, info, positive } from './perps/market.js';

export const feedCoins = ['BTC', 'ETH', 'SOL', 'HYPE'];
export const tradeLifetime = 60000;

// Keep only public execution facts. A fill does not reveal opening/closing
// intent, portfolio performance or whether either party uses Swapper.
export function publicTrades(coin, rows, now) {
  ensure(feedCoins.includes(coin) && Array.isArray(rows) && rows.length <= 100);
  const trades = new Map();
  for (const row of rows) {
    if (row?.coin !== coin || !['A', 'B'].includes(row.side) ||
        !Number.isSafeInteger(row.tid) || row.tid < 0 || !Number.isSafeInteger(row.time) ||
        row.time > now || now - row.time >= tradeLifetime) continue;
    const id = `${coin}:${row.time}:${row.tid}`;
    if (trades.has(id)) continue;
    try {
      const price = positive(row.px), size = positive(row.sz);
      trades.set(id, { id, time: row.time, buy: row.side === 'B', size, price, notional: size * price / scale });
    } catch { /* Skip a malformed print, never substitute a zero. */ }
  }
  return [...trades.values()].sort((a, b) => b.time - a.time);
}

export async function recentTrades(coin) {
  ensure(feedCoins.includes(coin));
  const rows = await info('mainnet', { type: 'recentTrades', coin });
  const checked = Date.now();
  return { checked, trades: publicTrades(coin, rows, checked) };
}
