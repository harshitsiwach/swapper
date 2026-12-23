import {
  mainnet, base, arbitrum, polygon, bsc, ink, mantle, gnosis, fraxtal, plasma, robinhood,
} from 'viem/chains';
import { createClient, http } from 'viem';
import { call, estimateGas, getBalance, getChainId, getGasPrice, getTransactionReceipt, readContract } from 'viem/actions';
import { CHAIN_META } from './assets.js';

// Rift chain name -> viem chain definition (verified exports in viem/chains).
export const EVM_CHAINS = {
  ethereum: mainnet,
  base,
  arbitrum,
  polygon,
  bsc,
  ink,
  mantle,
  gnosis,
  fraxtal,
  plasma,
  robinhood,
};

export function getEvmChain(riftChain) {
  return EVM_CHAINS[String(riftChain).toLowerCase()] ?? null;
}

export function isEvmChain(riftChain) {
  return CHAIN_META[String(riftChain).toLowerCase()]?.type === 'evm';
}

const publicClients = new Map();

const CUSTOM_RPCS = {
  // Optional overrides; delete entries to fall back to viem's default RPCs.
  // polygon: 'https://polygon-rpc.com',
};

export function getPublicClient(riftChain) {
  const chain = getEvmChain(riftChain);
  if (!chain) return null;
  const key = chain.id;
  if (!publicClients.has(key)) {
    const rpc = CUSTOM_RPCS[String(riftChain).toLowerCase()] ?? chain.rpcUrls?.default?.http?.[0];
    // Only public reads. Never dispatch through this client.
    const client = createClient({ chain, transport: http(rpc) });
    publicClients.set(key, {
      getBalance: args => getBalance(client, args),
      getGasPrice: () => getGasPrice(client),
      getChainId: () => getChainId(client),
      getTransactionReceipt: args => getTransactionReceipt(client, args),
      estimateGas: args => estimateGas(client, args),
      call: args => call(client, args),
      readContract: args => readContract(client, args),
    });
  }
  return publicClients.get(key);
}

/** Explorer transaction URL for a chain, or null if unknown. */
export function explorerTxUrl(riftChain, hash) {
  if (!hash) return null;
  const c = String(riftChain).toLowerCase();
  const meta = CHAIN_META[c];
  if (!meta) return null;
  if (meta.type === 'solana') return `https://solscan.io/tx/${hash}`;
  if (meta.type === 'bitcoin') return `https://mempool.space/tx/${hash}`;
  if (meta.type === 'evm') {
    const baseUrl = getEvmChain(c)?.blockExplorers?.default?.url;
    return baseUrl ? `${baseUrl}/tx/${hash}` : null;
  }
  return null; // hyperliquid: no canonical public tx URL assumed
}
