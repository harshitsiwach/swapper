import { parseAssetId } from './assets.js';
import { paymentBlock, transactionId } from './orders.js';

// Keep the dispatch marker independent of order history. A stale poll or a
// second tab writing its order list must not erase an interrupted payment.
const key = id => `swapper-payment-${id.toLowerCase()}-v1`;
const consumed = new WeakSet();

export function paymentState(id) {
  try { return localStorage.getItem(key(id)); }
  catch { return 'unavailable'; }
}

const invoiceFields = ['localId', 'orderId', 'quoteId', 'vaultId', 'createdAt', 'format', 'fromId', 'toId',
  'amountIn', 'depositAddress', 'depositDeadline', 'toAddress', 'refundAddress'];

const sameInvoice = (a, b) => !!a && !!b && invoiceFields.every(field => a[field] === b[field]);
const pending = marker => marker === 'pending' || marker === 'external-pending';

export function matchesPayment(order, review, now) {
  return sameInvoice(order, review?.order) && review.expires > now &&
    !paymentBlock(review.order, now) && !paymentBlock(order, now);
}

function saveMarker(id, mode) {
  try {
    localStorage.setItem(key(id), mode);
    if (paymentState(id) === mode) return;
  } catch { /* Storage can be blocked or full. */ }
  throw new Error('Cannot save payment progress. Check browser storage. Nothing was requested.');
}

function claim(order, mode) {
  if (globalThis.document?.hidden || globalThis.navigator?.onLine === false ||
      paymentBlock(order, Date.now()) || paymentState(order.orderId) !== null) {
    throw new Error('This order is not available for payment. Check your wallet activity.');
  }
  saveMarker(order.orderId, mode);
}

function exclusive(id, action) {
  const locks = globalThis.navigator?.locks;
  // A synchronous throw can leave a Web Lock held on Node 24. Always return a promise.
  return locks ? locks.request(key(id), { ifAvailable: true }, async lock => {
    if (!lock) throw new Error('Another tab is handling this deposit.');
    return action();
  }) : action();
}

export async function chooseExternal(order) {
  await exclusive(order.orderId, () => {
    if (paymentState(order.orderId) !== 'external') claim(order, 'external');
    else if (paymentBlock(order, Date.now())) throw new Error('Check the status before continuing.');
  });
}

export async function markExternalSent(order) {
  await exclusive(order.orderId, () => {
    if (paymentState(order.orderId) !== 'external') throw new Error('Check this order before continuing.');
    saveMarker(order.orderId, 'external-pending');
  });
}

export async function beginDepositLookup(order, tx) {
  const source = parseAssetId(order.fromId)?.chain;
  if (!transactionId(source, tx) || order.trackingOnly || order.status !== 'awaiting_deposit' || order.payoutTx) {
    throw new Error('Check the order and sending network before looking up the transaction.');
  }
  await exclusive(order.orderId, () => {
    const marker = paymentState(order.orderId);
    const submitted = order.depositTx || order.submittedTx || transactionId(source, marker);
    if (submitted && source !== 'bitcoin' && transactionId(source, submitted) !== tx) {
      throw new Error('A different transaction is already linked to this order.');
    }
    // An interrupted lookup must stop another payment without displaying
    // an unverified transaction as a deposit observed by Rift.
    if (!submitted && !pending(marker)) {
      if (marker !== null && marker !== 'external') throw new Error('Cannot verify payment history. Check browser storage.');
      saveMarker(order.orderId, marker === 'external' ? 'external-pending' : 'pending');
    }
  });
}

// Only after the user has checked both wallet history and outstanding approvals.
export async function confirmUnsent(order, marker, refresh) {
  const id = order.orderId;
  await exclusive(id, async () => {
    if (!pending(marker) || marker !== paymentState(id) || order.trackingOnly || order.submittedTx ||
        order.depositTx || order.payoutTx || order.status !== 'awaiting_deposit') {
      throw new Error('Payment history changed. Check your wallet and Rift.');
    }
    const fresh = await refresh();
    if (globalThis.navigator?.onLine === false || !sameInvoice(order, fresh) || paymentBlock(fresh, Date.now()) || marker !== paymentState(id)) {
      throw new Error('Could not verify the same unpaid order. Keep checking your wallet and Rift.');
    }
    if (marker === 'external-pending') saveMarker(id, 'external');
    else localStorage.removeItem(key(id));
  });
}

export async function withTimeout(task, ms) {
  let timer;
  try {
    return await Promise.race([task, new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error('The request timed out.')), ms);
    })]);
  } finally { clearTimeout(timer); }
}

export async function submitPayment(order, review, latest = () => order, signal) {
  if (consumed.has(review) || !matchesPayment(order, review, Date.now())) throw new Error('Review the deposit again.');
  consumed.add(review);
  return exclusive(order.orderId, () => dispatch(order, review, latest, signal));
}

async function dispatch(order, review, latest, signal) {
  const id = order.orderId;
  const askWallet = async request => {
    // Account checks and acquiring the tab lock are asynchronous. A poll may
    // have found a deposit or a changed order since the last check.
    const current = latest();
    if (signal?.aborted || !matchesPayment(current, review, Date.now())) throw new Error('Review the deposit again.');
    claim(current, 'pending');
    try {
      return await withTimeout(request(), 120000);
    } catch (error) {
      // A refusal after handoff is not an unpaid-order check.
      if (error?.code === 4001 || error?.code === 5000) {
        throw new Error('Wallet declined the request. Check wallet history and pending approvals before rechecking this order.');
      }
      throw error;
    }
  };
  // Solana signs first and broadcasts separately. A signature does not
  // override an expired review, a wallet change or a newly detected deposit.
  const beforeBroadcast = () => {
    if (signal?.aborted || globalThis.document?.hidden || globalThis.navigator?.onLine === false ||
        !matchesPayment(latest(), review, Date.now()) || paymentState(id) !== 'pending') {
      throw new Error('The deposit changed or was interrupted while signing. Nothing was broadcast by Swapper.');
    }
  };
  const hash = transactionId(parseAssetId(order.fromId).chain, await review.submit(askWallet, beforeBroadcast));
  if (!hash) throw new Error('Cannot verify the wallet response.');
  try { localStorage.setItem(key(id), hash); } catch { /* The pending marker still blocks a second send. */ }
  return hash;
}
