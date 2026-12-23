import { isSolanaWalletAddress } from '../addresses.js';

export const NO_SOLANA_WALLET = 'Open Swapper in a supported Solana wallet browser or use an external wallet.';

export function getSolanaProvider() {
  if (typeof window === 'undefined') return null;
  return [window.phantom?.solana, window.solflare, window.backpack?.solana, window.solana]
    .find(p => typeof p?.connect === 'function' && typeof p.signTransaction === 'function') ?? null;
}

export function solanaWalletName(provider) {
  if (provider?.isPhantom) return 'Phantom';
  if (provider?.isSolflare) return 'Solflare';
  if (provider?.isBackpack) return 'Backpack';
  return 'Solana wallet';
}

export async function connectSolana(restore = false) {
  const provider = getSolanaProvider();
  if (!provider) throw new Error(NO_SOLANA_WALLET);
  const result = await provider.connect(restore ? { onlyIfTrusted: true } : undefined);
  const address = (result?.publicKey ?? provider.publicKey)?.toBase58();
  if (provider !== getSolanaProvider() || !isSolanaWalletAddress(address) ||
      (provider.publicKey && provider.publicKey.toBase58() !== address)) {
    throw new Error('Could not verify the Solana account. Reconnect your wallet.');
  }
  return { address, providerName: solanaWalletName(provider), provider };
}

export async function fetchSolanaBalance(address, asset) {
  const sdk = await import('./solana.js');
  return sdk.fetchSolanaBalance(address, asset);
}
