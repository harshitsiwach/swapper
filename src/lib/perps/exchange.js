import { signL1Action } from '@nktkas/hyperliquid/signing';
import { recoverTypedDataAddress } from 'viem';
import { withTimeout } from '../payment.js';
import { checkAccount, checkEntry, checkOrder, loadAccount, owner, supported } from './account.js';
import {
  checkedBook, decimal, ensure, info, loadBook, loadMarkets, networks, positive, reprice, ticket, units,
} from './market.js';

const reviews = new WeakMap();
const expired = 'Review expired or interrupted. Check the account and start a new review.';
const interrupted = 'Submission uncertain. Check the original action and your position. Do not resend.';
const storageError = 'Cannot verify trading history. Check browser storage and Hyperliquid before continuing.';
const keyFor = (network, user) => `swapper-perps-${network}-${owner(user)}-v1`;

// Hyperliquid orderStatus: unknown statuses must not unlock a second order.
const terminalOrderStatuses = new Set([
  'filled', 'canceled', 'rejected', 'scheduledCancel', 'internalCancel', 'marginCanceled',
  'vaultWithdrawalCanceled', 'openInterestCapCanceled', 'selfTradeCanceled', 'reduceOnlyCanceled',
  'siblingFilledCanceled', 'delistedCanceled', 'liquidatedCanceled', 'outcomeSettledCanceled',
  'tickRejected', 'minTradeNtlRejected', 'perpMarginRejected', 'reduceOnlyRejected', 'badAloPxRejected',
  'iocCancelRejected', 'badTriggerPxRejected', 'marketOrderNoLiquidityRejected',
  'positionIncreaseAtOpenInterestCapRejected', 'positionFlipAtOpenInterestCapRejected',
  'tooAggressiveAtOpenInterestCapRejected', 'openInterestIncreaseRejected', 'insufficientSpotBalanceRejected',
  'oracleRejected', 'perpMaxPositionRejected', 'tooManyOpenOrdersRejected',
]);

// Mainnet is a host release decision, never a query, preference or strategy
// setting. Even an installed shell needs fresh permission before dispatch.
export async function liveAvailable() {
  if (location.protocol !== 'https:') return false;
  try {
    const response = await fetch('/perps-release', {
      cache: 'no-store', redirect: 'error', credentials: 'omit', signal: AbortSignal.timeout(5000),
    });
    return response.ok && (await response.json()).origin === location.origin;
  } catch { return false; }
}

async function permitted(network) {
  ensure(network === 'testnet' || (network === 'mainnet' && await liveAvailable()),
    'Live trading is locked on this site.');
  ensure(navigator.locks && window.isSecureContext && window.top === window,
    'Use a secure, standalone browser tab with Web Locks.');
}

// Only an action identifier and its public review terms are persisted.
// Signatures, session credentials and broadcast payloads never enter storage.
export function lastAction(network, address) {
  try {
    const raw = localStorage.getItem(keyFor(network, address));
    if (raw === null) return null;
    const record = JSON.parse(raw);
    ensure(record.user === owner(address) && record.network === network && supported.includes(record.coin) &&
      typeof record.id === 'string' && /^0x[a-f0-9]{32}$/.test(record.id) && Number.isSafeInteger(record.expires) &&
      Number.isInteger(record.leverage) && record.leverage > 0 && record.leverage <= 100 &&
      ['order', 'updateLeverage'].includes(record.type) && typeof record.pending === 'boolean' &&
      typeof record.message === 'string' && record.message.length < 400);
    if (record.type === 'order') ensure(positive(record.price) && positive(record.size) &&
      typeof record.buy === 'boolean' && typeof record.closing === 'boolean');
    return record;
  } catch { throw new Error(storageError); }
}

function write(record) {
  try {
    const raw = JSON.stringify(record);
    localStorage.setItem(keyFor(record.network, record.user), raw);
    ensure(JSON.stringify(lastAction(record.network, record.user)) === raw);
  } catch { throw new Error(storageError); }
}

function unchanged(network, user, expected) {
  ensure(JSON.stringify(lastAction(network, user)) === expected, 'Another tab changed trading history. Refresh the account.');
}

async function snapshot(network, user, coin) {
  const [account, markets, book] = await Promise.all([
    loadAccount(network, user, coin), loadMarkets(network), loadBook(network, coin),
  ]);
  const row = markets.rows.get(coin);
  checkedBook(row, book, Date.now());
  checkAccount(account, row, Date.now());
  return { account, row, book };
}

function currentWallet(wallet, user, valid) {
  ensure(!document.hidden && navigator.onLine && valid() && owner(wallet.address) === user && wallet.privy, expired);
  ensure(wallet.privy.provider() === wallet.provider, expired);
}

// Build an immutable, single-use review from the venue. A serialized object
// (including a paper fill) cannot be used as a signing capability.
export async function prepareAction(network, wallet, coin, input, valid) {
  await permitted(network);
  const user = owner(wallet.address);
  currentWallet(wallet, user, valid);
  const last = lastAction(network, user);
  ensure(!last?.pending, interrupted);
  const expected = JSON.stringify(last);
  const { account, row, book } = await snapshot(network, user, coin);
  const { kind, side, budget, leverage } = input;
  ensure(['open', 'close', 'leverage'].includes(kind));
  const closing = kind === 'close';
  const position = account.position;
  let quote;
  if (kind === 'leverage') {
    checkEntry(account, row, leverage);
    ensure(account.leverage.type !== 'isolated' || account.leverage.value !== leverage, 'Already set. Refresh the account.');
  } else {
    if (closing) ensure(position, 'The position is no longer open.');
    const params = closing ? { side: position.side, closeSize: position.size, leverage: position.leverage.value } :
      { side, budget, leverage };
    quote = ticket(row, book, { ...params, rate: account.rate }, Date.now());
    checkOrder(account, row, quote);
    Object.freeze(quote);
  }
  currentWallet(wallet, user, valid);
  unchanged(network, user, expected);
  const review = Object.freeze({
    network, user, coin, kind, quote, leverage: quote?.leverage ?? leverage, mark: row.mark, funding: row.funding,
    current: `${account.leverage.value}x ${account.leverage.type}`, spent: account.spent,
    expires: Math.min(row.checked, book.time, account.checked, account.time) + 15000,
  });
  reviews.set(review, { wallet, valid, expected, row, position });
  return review;
}

function actionFor(review, id, asset) {
  if (review.kind === 'leverage') return { type: 'updateLeverage', asset, isCross: false, leverage: review.leverage };
  const q = review.quote;
  // Wire order is significant for HyperCore's MessagePack action hash.
  const order = { a: asset, b: q.buy, p: decimal(q.limit), s: decimal(q.size), r: q.closing, t: { limit: { tif: 'Ioc' } }, c: id };
  return { type: 'order', orders: [order], grouping: 'na' };
}

async function sign({ wallet, user, network, action, nonce, expiresAfter, check }) {
  const signer = {
    address: user,
    async signTypedData(typed) {
      check();
      ensure(typed.message.source === (network === 'testnet' ? 'b' : 'a'), expired);
      const hex = await wallet.privy.signPerps(typed, check);
      ensure(/^0x[0-9a-fA-F]{130}$/.test(hex) &&
        owner(await recoverTypedDataAddress({ ...typed, signature: hex })) === user,
      'The signature did not match this Privy account.');
      return hex;
    },
  };
  try {
    return await withTimeout(signL1Action({
      wallet: signer, isTestnet: network === 'testnet', action, nonce, expiresAfter,
    }), expiresAfter - Date.now());
  } catch (error) {
    const cause = error.cause ?? error;
    const code = cause.code ?? cause.errorCode;
    const reason = code === 'policy_violation' ? 'Privy policy blocked this action. Check wallet permissions.' :
      code === 'request_expired' || Date.now() >= expiresAfter ? 'Wallet approval expired. Review a fresh price.' :
      code === 'insufficient_funds' ? 'Privy reported insufficient funds. Check the selected account.' :
      code === 429 || cause.status === 429 ? 'Privy is busy. Wait a minute before reviewing again.' :
      code === 4001 || code === 'user_rejected' ? 'Privy signature declined.' :
      'Could not verify the Privy signature. Check the account and review again.';
    throw new Error(`${reason} Nothing was submitted.`);
  }
}

function rejection(reason) {
  if (/margin|insufficient/i.test(reason)) return 'Insufficient trading margin. Check your account and reduce the order size.';
  if (/expire|stale/i.test(reason)) return 'Hyperliquid rejected an expired action. Review a fresh price.';
  if (/rate limit|too many requests/i.test(reason)) return 'Hyperliquid is busy. Wait a minute, then check the account.';
  return 'Hyperliquid rejected the action or could not fill it. Check your position before a new review.';
}

function receipt(data, record) {
  if (data?.status === 'err' && typeof data.response === 'string' && data.response.trim()) return rejection(data.response);
  ensure(data?.status === 'ok');
  const response = data.response;
  if (record.type === 'updateLeverage') {
    ensure(response?.type === 'default');
    return `Requested ${record.leverage}x isolated for ${record.coin}. Verify the setting before placing a separate order.`;
  }
  const results = response?.data?.statuses;
  ensure(response?.type === 'order' && Array.isArray(results) && results.length === 1);
  const [result] = results;
  // An IOC can have one outcome. Conflicting results must stay pending for reconciliation.
  ensure(result && typeof result === 'object' && Object.keys(result).length === 1);
  if (typeof result.error === 'string' && result.error.trim()) return rejection(result.error);
  const fill = result.filled;
  const filled = positive(fill?.totalSz), price = positive(fill.avgPx), size = positive(record.size);
  ensure(Number.isSafeInteger(fill.oid) && fill.oid >= 0 && (fill.cloid === undefined || fill.cloid === record.id) &&
    filled <= size && (record.buy ? price <= units(record.price) : price >= units(record.price)));
  return `${filled < size ? 'Partial fill' : 'Filled'}: ${decimal(filled)} ${record.coin} at $${decimal(price)}. Order ${fill.oid}.` +
    (filled < size ? ' Remainder canceled. Check the remaining position.' : '');
}

async function broadcast(action, signature, nonce, record) {
  write(record);
  try {
    const response = await fetch(`${networks[record.network]}/exchange`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'omit', redirect: 'error',
      referrerPolicy: 'no-referrer', cache: 'no-store', signal: AbortSignal.timeout(10000),
      body: JSON.stringify({ action, signature, nonce, expiresAfter: record.expires }),
    });
    ensure(response.ok);
    const message = receipt(await response.json(), record);
    unchanged(record.network, record.user, JSON.stringify(record));
    write({ ...record, pending: false, message });
    return message;
  } catch { throw new Error(interrupted); }
}

function exclusive(network, user, work) {
  return navigator.locks.request(keyFor(network, user), { ifAvailable: true }, lock => {
    ensure(lock, 'Another tab is handling this account.');
    return work();
  });
}

export async function submitAction(review, { signal, onDispatch } = {}) {
  const session = reviews.get(review);
  ensure(session, expired);
  reviews.delete(review);
  const { wallet, valid, expected, row: original, position } = session;
  const { network, user, coin, quote, leverage } = review;
  await permitted(network);
  return exclusive(network, user, async () => {
    const nonce = Date.now(), expiresAfter = nonce + 45000;
    const check = () => {
      ensure(!signal?.aborted, 'Canceled before submission. No action sent.');
      currentWallet(wallet, user, valid);
      ensure(Date.now() >= nonce && Date.now() + 1000 < expiresAfter, expired);
      unchanged(network, user, expected);
    };
    check();
    ensure(nonce < review.expires, expired);
    const id = `0x${crypto.randomUUID().replaceAll('-', '')}`;
    const action = actionFor(review, id, original.id);
    const signature = await sign({ wallet, user, network, action, nonce, expiresAfter, check });
    check();
    // Never send after a network change, delayed approval, position change,
    // price jump, account switch or loss of the host's release permission.
    const { account, row, book } = await snapshot(network, user, coin);
    check();
    await Promise.all([withTimeout(wallet.privy.verifyEvm(), 5000), permitted(network)]);
    checkAccount(account, row, Date.now());
    checkedBook(row, book, Date.now());
    ensure(row.id === original.id && row.max === original.max && row.decimals === original.decimals && row.nextTier === original.nextTier &&
      `${account.leverage.value}x ${account.leverage.type}` === review.current, expired);
    if (quote) {
      const fresh = reprice({ ...quote, expires: expiresAfter }, row, book, Date.now());
      checkOrder(account, row, fresh);
      if (quote.closing) ensure(position.entry === account.position.entry, expired);
    } else checkEntry(account, row, leverage);
    check();
    onDispatch?.();
    return broadcast(action, signature, nonce, {
      id, network, user, coin, leverage, type: action.type, expires: expiresAfter, pending: true, message: interrupted,
      ...(quote && { price: decimal(quote.limit), size: decimal(quote.size), buy: quote.buy, closing: quote.closing }),
    });
  });
}

// Recovery is read-only. An HTTP timeout or "unknownOid" is not proof that
// the venue never received an order and must never trigger a retry.
export async function reconcile(record) {
  const { network, user, coin } = record;
  ensure((record.pending || record.type === 'order') && navigator.locks, interrupted);
  return exclusive(network, user, async () => {
    const expected = JSON.stringify(record);
    unchanged(network, user, expected);
    let message;
    if (record.type === 'updateLeverage') {
      const account = await loadAccount(network, user, coin);
      ensure(!account.unavailable && account.leverage.type === 'isolated' && account.leverage.value === record.leverage,
        'Isolated leverage is not confirmed. Check the setting on Hyperliquid.');
      message = `Verified ${record.leverage}x isolated on ${coin}. No order was placed.`;
    } else {
      const result = await info(network, { type: 'orderStatus', user, oid: record.id });
      const item = result?.order?.order, status = result?.order?.status;
      ensure(result?.status === 'order' && item?.cloid === record.id && item.coin === coin &&
        item.side === (record.buy ? 'B' : 'A') && item.reduceOnly === record.closing && item.tif === 'Ioc' &&
        units(item.origSz) === units(record.size) && units(item.limitPx) === units(record.price) &&
        terminalOrderStatuses.has(status),
      'No matching final order status yet. Check positions and orders directly on Hyperliquid.');
      message = `${coin} order: ${status}. Check the position for partial fills.`;
    }
    unchanged(network, user, expected);
    write({ ...record, pending: false, message });
    return message;
  });
}
