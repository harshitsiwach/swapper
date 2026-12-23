import { TransactionReceiptNotFoundError } from 'viem';
import { CHAIN_META, getAssetById } from './assets.js';
import { getEvmChain, getPublicClient } from './chains.js';
import { transactionId } from './orders.js';

// Show only the public catalogue labels. No order fields, custom ticker text,
// wallet addresses, amounts or identifiers reach the share renderer.
export function publicReceipt(order) {
  const from = getAssetById(order.fromId), to = getAssetById(order.toId);
  if (order.status !== 'delivered' || !from || !to || !transactionId(to.chain, order.payoutTx)) return null;
  const label = asset => ({ ticker: asset.ticker, network: CHAIN_META[asset.chain].name });
  return { from: label(from), to: label(to) };
}

// A chain observation is about this transaction only. It never updates an
// order, releases a payment marker or requests anything from a wallet.
export async function transactionStatus(chain, id, target, signal) {
  const hash = transactionId(chain, id);
  if (!hash || globalThis.navigator?.onLine === false) throw new Error('Check the transaction and connection.');
  signal?.throwIfAborted();
  if (chain === 'solana') {
    const { signatureStatus } = await import('./wallets/solana.js');
    signal?.throwIfAborted();
    return signatureStatus(hash, signal);
  }
  if (chain === 'bitcoin') {
    const response = await fetch(`https://mempool.space/api/tx/${hash}`, {
      signal, cache: 'no-store', credentials: 'omit', redirect: 'error', referrerPolicy: 'no-referrer',
    });
    if (response.status === 404) return 'pending';
    if (response.ok) {
      const tx = await response.json();
      if (transactionId(chain, tx.txid) === hash) {
        if (tx.status?.confirmed === false) return 'pending';
        if (tx.status?.confirmed === true && Number.isSafeInteger(tx.status.block_height) && tx.status.block_height > 0 &&
            transactionId(chain, tx.status.block_hash)) return 'confirmed';
      }
    }
    throw new Error('Cannot verify this Bitcoin transaction.');
  }
  const client = getPublicClient(chain);
  if (!client || await client.getChainId() !== getEvmChain(chain).id) throw new Error('Cannot verify this network.');
  signal?.throwIfAborted();
  let receipt;
  try { receipt = await client.getTransactionReceipt({ hash }); }
  catch (error) {
    if (error instanceof TransactionReceiptNotFoundError) return 'pending';
    throw error;
  }
  if (transactionId(chain, receipt.transactionHash) !== hash || !transactionId(chain, receipt.blockHash) ||
      typeof receipt.blockNumber !== 'bigint' || receipt.blockNumber < 0n ||
      (target && receipt.to?.toLowerCase() !== target.toLowerCase())) throw new Error('Receipt mismatch.');
  if (receipt.status === 'success') return 'confirmed';
  if (receipt.status === 'reverted') return 'failed';
  throw new Error('Cannot verify the receipt status.');
}
