import { base58 } from '@scure/base';
import { isValidDestination } from './addresses.js';
import { decimalToBaseUnits, isValidAmountString } from './amount.js';
import { chainTypeOf, getAssetById, parseAssetId, sameAssetId } from './assets.js';

export const TERMINAL_STATUSES = ['delivered', 'refunded', 'expired', 'frozen', 'underfunded'];
export const ORDER_STATUSES = ['awaiting_deposit', 'funded', 'executing', ...TERMINAL_STATUSES];
export const isTerminalStatus = status => TERMINAL_STATUSES.includes(status);

const validId = id => typeof id === 'string' && /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i.test(id) && /[1-9a-f]/i.test(id);
const validAmount = value => isValidAmountString(value) && value.length <= 100 && value === value.trim();
const zero = value => typeof value === 'string' && value.length <= 100 && /^0+(?:\.0+)?$/.test(value);
const nonNegative = value => validAmount(value) || zero(value);

function timestamp(value) {
  if (typeof value !== 'string' ||
      !/^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/.test(value)) return NaN;
  // Date.parse alone normalises invalid dates such as 31 February into March.
  const day = value.slice(0, 10);
  const date = new Date(day);
  return Number.isFinite(+date) && date.toISOString().startsWith(day) ? Date.parse(value) : NaN;
}

function canonical(value) {
  const [whole, fraction = ''] = value.split('.');
  return `${whole.replace(/^0+/, '') || '0'}.${fraction.replace(/0+$/, '')}`;
}

const formattedId = id => typeof id === 'string' && id.length <= 128 && /^[\w-]+\.[\w.-]+$/.test(id);
const validAsset = id => formattedId(id) && !!chainTypeOf(parseAssetId(id)?.chain);

function fitsAsset(value, id) {
  const decimals = getAssetById(id)?.decimals;
  return decimals == null || canonical(value).split('.')[1].length <= decimals;
}

function matchesSwap(response, swap) {
  return validId(response?.id) && response.format === 'formatted' &&
    response.integrator_fee_bps == null && response.integrator_fee_recipient == null &&
    response.integrator_fee == null && response.integrator_fee_tx == null && validAsset(response.from) && validAsset(response.to) &&
    sameAssetId(response.from, swap.from) && sameAssetId(response.to, swap.to) && !sameAssetId(swap.from, swap.to) &&
    validAmount(response.amount_in) && fitsAsset(response.amount_in, response.from) &&
    validAmount(swap.amount_in) && canonical(response.amount_in) === canonical(swap.amount_in);
}

export function matchesQuote(quote, swap, now) {
  if (!Array.isArray(quote?.route) || !matchesSwap(quote, swap) || !(timestamp(quote.expires_at) > now) ||
      (swap.quote_mode && quote.quote_mode != null && quote.quote_mode !== swap.quote_mode) ||
      !validAmount(quote.estimated_amount_out) || !fitsAsset(quote.estimated_amount_out, quote.to) ||
      !nonNegative(quote.estimated_execution_cost)) return false;

  let asset = quote.from, amount = quote.amount_in;
  for (const step of quote.route.slice(0, -1)) {
    if (step?.type !== 'venue' || typeof step.venue !== 'string' || !step.venue.trim() ||
        !sameAssetId(step.from, asset) || !formattedId(step.to) ||
        !validAmount(step.amount_in) || canonical(step.amount_in) !== canonical(amount) ||
        !validAmount(step.amount_out) || !fitsAsset(step.amount_out, step.to)) return false;
    asset = step.to;
    amount = step.amount_out;
  }
  const delivery = quote.route.at(-1);
  if (delivery?.type !== 'delivery' || !sameAssetId(asset, quote.to) || !zero(delivery.integrator_fee) ||
      !validAmount(delivery.amount_in) || canonical(delivery.amount_in) !== canonical(amount) ||
      !validAmount(delivery.amount_out) || canonical(delivery.amount_out) !== canonical(quote.estimated_amount_out) ||
      !nonNegative(delivery.execution_cost) || canonical(delivery.execution_cost) !== canonical(quote.estimated_execution_cost)) return false;
  // No integrator fee: the final venue's output must cover exactly the delivery and execution cost.
  const values = [delivery.amount_in, delivery.amount_out, delivery.execution_cost];
  const precision = Math.max(...values.map(value => value.split('.')[1]?.length ?? 0));
  const [gross, net, cost] = values.map(value => decimalToBaseUnits(value, precision));
  return gross === net + cost;
}

function validAddress(asset, address) {
  return typeof address === 'string' && address.trim() === address &&
    isValidDestination(parseAssetId(asset)?.chain, address);
}

function sameAddress(asset, a, b) {
  if (a == null || b == null) return a == null && b == null;
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const type = chainTypeOf(parseAssetId(asset)?.chain);
  const insensitive = type === 'evm' || type === 'hyperliquid' || (type === 'bitcoin' && /^bc1/i.test(a));
  return insensitive ? a.toLowerCase() === b.toLowerCase() : a === b;
}

export function validRecipients(quote, { to_address, refund_address }) {
  return validAddress(quote.to, to_address) && (refund_address == null || validAddress(quote.from, refund_address));
}

function validDeposit(from, address, destination, refund) {
  return validAddress(from, address) && !sameAddress(from, address, destination) && !sameAddress(from, address, refund);
}

export function transactionId(chain, text) {
  if (typeof text !== 'string') return null;
  const type = chainTypeOf(chain);
  if (type === 'solana') {
    if (text.length < 64 || text.length > 88) return null;
    try {
      const bytes = base58.decode(text);
      return bytes.length === 64 && bytes.some(Boolean) ? text : null;
    } catch { return null; }
  }
  const pattern = type === 'bitcoin' ? /^[a-f\d]{64}$/i : /^0x[a-f\d]{64}$/i;
  return type && pattern.test(text) && /[1-9a-f]/i.test(text) ? text.toLowerCase() : null;
}

function validOrderDetails(order) {
  const settled = order?.status === 'delivered' || order?.status === 'refunded';
  const payout = order?.status === 'refunded' ? order.from : order?.to;
  return matchesSwap(order, order) && validId(order.quote_id) && ORDER_STATUSES.includes(order.status) &&
    validRecipients(order, order) && validDeposit(order.from, order.deposit_address, order.to_address, order.refund_address) &&
    timestamp(order.created_at) < timestamp(order.deposit_deadline) &&
    (order.deposit_tx == null || !!transactionId(parseAssetId(order.from).chain, order.deposit_tx)) &&
    (settled ? !!transactionId(parseAssetId(payout).chain, order.payout_tx) &&
      nonNegative(order.amount_out) && fitsAsset(order.amount_out, payout) :
      order.payout_tx == null && order.amount_out == null);
}

export function validOrder(order) {
  return validId(order?.vault_id) && validOrderDetails(order);
}

// Order responses don't include the quote's route. Keep only the display
// fields, never a reusable quote or any of the unselected candidates.
export function quotedRoute(steps, from, to) {
  if (!Array.isArray(steps) || steps.length < 2 || steps.length > 33 || steps.at(-1)?.type !== 'delivery') return null;
  const legs = [];
  let asset = from;
  for (const step of steps.slice(0, -1)) {
    if (step?.type !== 'venue' || typeof step.venue !== 'string' || !/^[\w][\w .+/-]{0,79}$/.test(step.venue) ||
        !sameAssetId(asset, step.from) || !formattedId(step.to)) return null;
    legs.push({ type: 'venue', venue: step.venue, from: asset, to: step.to });
    asset = step.to;
  }
  return sameAssetId(asset, to) ? [...legs, { type: 'delivery' }] : null;
}

export function restoreOrders(rows) {
  if (!Array.isArray(rows)) throw new Error('Invalid order history');
  const local = new Set(), ids = new Set(), quotes = new Set();
  return rows.map(row => {
    // Pre-vault records used the browser clock. Only a fresh Rift check can
    // add the missing vault, format and authoritative creation time.
    const legacy = row?.vaultId === undefined && row?.format === undefined;
    if (typeof row?.localId !== 'string' || !row.localId.trim() || !Number.isSafeInteger(row.createdAt) ||
        (!legacy && (!validId(row.vaultId) || typeof row.trackingOnly !== 'boolean')) ||
        (row.trackingOnly !== undefined && typeof row.trackingOnly !== 'boolean') ||
        !validOrderDetails({
          id: row.orderId, quote_id: row.quoteId, format: legacy ? 'formatted' : row.format,
          from: row.fromId, to: row.toId, status: row.status, amount_in: row.amountIn, amount_out: row.amountOut,
          deposit_address: row.depositAddress, to_address: row.toAddress, refund_address: row.refundAddress,
          created_at: new Date(row.createdAt).toISOString(), deposit_deadline: row.depositDeadline,
          deposit_tx: row.depositTx, payout_tx: row.payoutTx,
        }) || (row.submittedTx != null && !transactionId(parseAssetId(row.fromId).chain, row.submittedTx)) ||
        (row.estimatedOut != null && (!validAmount(row.estimatedOut) || !fitsAsset(row.estimatedOut, row.toId))) ||
        local.has(row.localId) || ids.has(row.orderId.toLowerCase()) || quotes.has(row.quoteId.toLowerCase())) {
      throw new Error('Invalid or duplicate saved order');
    }
    local.add(row.localId);
    ids.add(row.orderId.toLowerCase());
    quotes.add(row.quoteId.toLowerCase());
    // Old lookup-only rows had no quote estimate and no explicit tracking flag.
    const restored = { ...row, trackingOnly: row.trackingOnly === true || row.estimatedOut == null };
    // Missing or damaged display metadata must not make a real order unreadable.
    if (row.quotedRoute != null) {
      restored.quotedRoute = restored.trackingOnly ? null : quotedRoute(row.quotedRoute, row.fromId, row.toId);
    }
    if (row.status === 'awaiting_deposit') {
      restored.checkFailed = true;
      if (legacy && row.depositTx) {
        restored.submittedTx = row.depositTx;
        restored.depositTx = null;
      }
    }
    return restored;
  });
}

export function recoveryReference(input) {
  const text = input.trim();
  if (validId(text)) return { type: 'order', value: text.toLowerCase() };
  const value = transactionId('ethereum', text) || transactionId('bitcoin', text) || transactionId('solana', text);
  return value ? { type: 'deposit', value } : null;
}

export function recoveredOrders(reference, rows) {
  const ids = new Set();
  const quotes = new Set();
  if (!reference || !Array.isArray(rows) || rows.some(order => {
    if (!validOrder(order) || ids.has(order.id.toLowerCase()) || quotes.has(order.quote_id.toLowerCase())) return true;
    ids.add(order.id.toLowerCase());
    quotes.add(order.quote_id.toLowerCase());
    return reference.type === 'order' ? order.id.toLowerCase() !== reference.value :
      transactionId(parseAssetId(order.from).chain, order.deposit_tx) !== reference.value;
  })) throw new Error('Rift returned a different or incomplete order. Check the reference before continuing.');
  return rows;
}

export function matchesReview(order, quote, addresses, now = Date.now()) {
  return validOrder(order) && order.quote_id === quote.id && matchesSwap(order, quote) &&
    timestamp(order.created_at) <= now + 60000 && (order.status !== 'awaiting_deposit' || timestamp(order.deposit_deadline) > now) &&
    sameAddress(order.to, order.to_address, addresses.to_address) && sameAddress(order.from, order.refund_address, addresses.refund_address);
}

export function matchesOrder(saved, next) {
  if (!validOrder(next) || saved.orderId !== next.id || saved.quoteId !== next.quote_id ||
      (saved.format != null && saved.format !== next.format) ||
      (saved.vaultId != null && (saved.vaultId !== next.vault_id || saved.createdAt !== timestamp(next.created_at))) ||
      !matchesSwap(next, { from: saved.fromId, to: saved.toId, amount_in: saved.amountIn }) ||
      !sameAddress(saved.fromId, saved.depositAddress, next.deposit_address) || !sameAddress(saved.toId, saved.toAddress, next.to_address) ||
      timestamp(saved.depositDeadline) !== timestamp(next.deposit_deadline)) return false;
  // Rift may fill in a previously omitted refund address from the original sender.
  if (!sameAddress(saved.fromId, saved.refundAddress, next.refund_address) && (saved.refundAddress || next.status === 'awaiting_deposit')) return false;
  const source = parseAssetId(saved.fromId).chain;
  if (saved.depositTx && (!next.deposit_tx || (source !== 'bitcoin' &&
      transactionId(source, saved.depositTx) !== transactionId(source, next.deposit_tx)))) return false;
  if ((saved.payoutTx && saved.payoutTx !== next.payout_tx) ||
      (saved.amountOut != null && saved.amountOut !== next.amount_out)) return false;
  if (isTerminalStatus(saved.status)) return saved.status === next.status;
  return ORDER_STATUSES.indexOf(next.status) >= ORDER_STATUSES.indexOf(saved.status);
}

export function paymentBlock(order, now) {
  if (order.trackingOnly) return 'Recovered for tracking only. Do not make another deposit.';
  if (order.depositTx || order.submittedTx || order.payoutTx || order.amountOut != null ||
      order.status !== 'awaiting_deposit') return 'No further deposit is needed. Follow the order here.';
  if (order.paymentPending) return 'Check your wallet activity before doing anything else. A request may already have been sent. Do not pay again.';
  if (order.checkFailed) return 'Cannot verify this order. Do not send funds. Poll again to check its status.';
  if (!(timestamp(order.depositDeadline) > now + 30000)) return 'The deposit window is closing or has expired. Do not send funds.';
  if (!validId(order.orderId) || !validId(order.quoteId) || !validId(order.vaultId) || order.format !== 'formatted' ||
      !Number.isFinite(order.createdAt) || order.createdAt > now + 60000 || order.createdAt >= timestamp(order.depositDeadline) ||
      !validAsset(order.fromId) || !validAsset(order.toId) ||
      !validAmount(order.amountIn) || !fitsAsset(order.amountIn, order.fromId) ||
      sameAssetId(order.fromId, order.toId) || !validDeposit(order.fromId, order.depositAddress, order.toAddress, order.refundAddress) ||
      !validAddress(order.toId, order.toAddress) || (order.refundAddress != null && !validAddress(order.fromId, order.refundAddress))) {
    return 'Order details could not be verified. Do not send funds.';
  }
  return null;
}
