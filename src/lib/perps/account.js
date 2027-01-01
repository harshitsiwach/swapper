import { getAddress, zeroAddress } from 'viem';
import { scale } from '../market.js';
import { abs, ceil, ensure, info, limitPrice, positive, recent, units, validCoin } from './market.js';

export const supported = ['BTC', 'ETH', 'SOL'];
export const maxNotional = 250n * scale;
export const lossBudget = 100n * scale;
const day = 86400000;

export function owner(address) {
  const user = getAddress(address).toLowerCase();
  ensure(user !== zeroAddress, 'Check your Privy Ethereum address.');
  return user;
}

function pair(raw) {
  ensure(Array.isArray(raw) && raw.length === 2);
  const values = raw.map(units);
  ensure(values.every(n => n >= 0n));
  return values;
}

function leverage(raw) {
  ensure(['isolated', 'cross'].includes(raw?.type) && Number.isInteger(raw.value) && raw.value > 0 && raw.value <= 100);
  return { type: raw.type, value: raw.value };
}

// Do not let positive trades or funding reset the rolling loss allowance.
// Refuse new exposure when a history response might have been truncated.
export function spentRisk(fills, funding, time) {
  const valid = list => Array.isArray(list) && list.length < 500 &&
    list.every(item => Number.isSafeInteger(item.time) && item.time >= time - day && item.time <= time);
  if (!valid(fills) || !valid(funding)) return null;
  let used = 0n;
  for (const fill of fills) {
    if (fill.feeToken !== 'USDC') return null;
    const pnl = units(fill.closedPnl), fee = units(fill.fee);
    if (pnl < 0n) used -= pnl;
    if (fee > 0n) used += fee;
  }
  for (const { delta } of funding) {
    if (delta?.type !== 'funding') return null;
    const payment = units(delta.usdc);
    if (payment < 0n) used -= payment;
  }
  return used;
}

// Net cash flows on the core USDC perp book, not the gross loss
// allowance used for risk checks. Never present a truncated result as P&L.
export function realizedDay(fills, funding, checked) {
  try {
    if (spentRisk(fills, funding, checked) == null || !fills.every(f => validCoin(f.coin)) ||
        !funding.every(f => validCoin(f.delta.coin))) return null;
    return fills.reduce((sum, fill) => sum + units(fill.closedPnl) - units(fill.fee), 0n) +
      funding.reduce((sum, { delta }) => sum + units(delta.usdc), 0n);
  } catch { return null; }
}

export async function loadAccount(network, address, coin) {
  const user = owner(address);
  ensure(validCoin(coin));
  const checked = Date.now();
  const read = (type, args) => info(network, { type, user, ...args });
  const range = { startTime: checked - day, endTime: checked };
  const [role, mode, state, asset, orders, fees, fills, funding] = await Promise.all([
    read('userRole'), read('userAbstraction'), read('clearinghouseState'), read('activeAssetData', { coin }),
    read('openOrders'), read('userFees'), read('userFillsByTime', range), read('userFunding', range),
  ]);
  if (role?.role === 'missing') return { checked, unavailable: `No Hyperliquid ${network} account for this address.` };
  if (role?.role !== 'user' || !['disabled', 'default'].includes(mode)) {
    return { checked, unavailable: 'Use an individual Standard account. Agents, subaccounts, unified and portfolio margin are not supported.' };
  }
  ensure(Array.isArray(orders) && Array.isArray(state?.assetPositions) && recent(state.time, Date.now()) &&
    asset?.coin === coin && owner(asset.user) === user);
  const positions = state.assetPositions.map(({ type, position: p }) => {
    ensure(type === 'oneWay' && validCoin(p.coin));
    const size = units(p.szi);
    ensure(size !== 0n);
    return {
      coin: p.coin, side: size > 0n ? 'long' : 'short', size: abs(size), leverage: leverage(p.leverage),
      entry: positive(p.entryPx), liquidation: p.liquidationPx === null ? null : positive(p.liquidationPx),
      pnl: units(p.unrealizedPnl), funding: units(p.cumFunding.sinceOpen), margin: units(p.marginUsed),
    };
  });
  const rate = units(fees.userCrossRate);
  ensure(rate >= 0n && rate <= scale / 100n && new Set(positions.map(p => p.coin)).size === positions.length);
  return {
    network, user, coin, checked, time: state.time, positions, openOrders: orders.length,
    position: positions.find(p => p.coin === coin), equity: units(state.marginSummary.accountValue),
    leverage: leverage(asset.leverage), available: pair(asset.availableToTrade), maxSize: pair(asset.maxTradeSzs),
    mark: positive(asset.markPx), rate, spent: spentRisk(fills, funding, checked),
    realized: realizedDay(fills, funding, checked),
  };
}

export function checkAccount(account, market, now) {
  ensure(!account.unavailable, account.unavailable);
  ensure(account.coin === market.coin && account.network === market.network &&
    recent(account.checked, now) && recent(account.time, now) && recent(market.checked, now) &&
    abs(account.mark - market.mark) * 1000n <= market.mark * 5n,
  'Market or account prices changed. Refresh and review again.');
  ensure(supported.includes(market.coin), 'Wallet trades are limited to BTC, ETH and SOL.');
}

export function checkEntry(account, row, multiple) {
  ensure([1, 2, 3].includes(multiple) && multiple <= row.max, 'Wallet trades allow up to 3x isolated leverage.');
  ensure(!account.positions.length && !account.openOrders, 'Close existing positions and cancel open orders on Hyperliquid first.');
  ensure(account.equity > 0n, 'Use an already-funded Hyperliquid account. Swapper does not move collateral.');
  ensure(account.spent !== null && account.spent < lossBudget, 'The 24h loss allowance is spent or cannot be verified.');
}

export function checkOrder(account, row, order) {
  ensure(order.rate === account.rate && order.coin === account.coin && order.network === account.network,
    'Fees or market changed. Review a new order.');
  ensure(account.leverage.type === 'isolated' && account.leverage.value === order.leverage,
    'Review the isolated leverage setting first.');
  if (order.closing) {
    const p = account.position;
    ensure(p?.side === order.side && p?.size === order.size && p.leverage.type === 'isolated' &&
      p.leverage.value === order.leverage, 'The position changed. Review a fresh close.');
    return;
  }
  checkEntry(account, row, order.leverage);
  const index = order.buy ? 0 : 1;
  const upper = limitPrice(row, true);
  const exposure = ceil(order.size * (order.buy && order.limit > upper ? order.limit : upper), scale);
  const reserve = ceil(exposure, BigInt(order.leverage)) + ceil(exposure * order.rate, scale);
  ensure(exposure <= maxNotional && order.notional <= maxNotional,
    'Reduce the margin or leverage. The position limit is $250, including the price buffer.');
  ensure(order.size <= account.maxSize[index] && reserve <= account.available[index] && reserve <= account.equity,
    'Insufficient trading capacity for margin, fees and the price buffer.');
  ensure(account.spent + reserve <= lossBudget,
    'Reduce margin to fit the $100 rolling loss allowance, including fees and the price buffer.');
}
