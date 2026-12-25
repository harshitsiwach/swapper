import { isSolanaWalletAddress } from '../addresses.js';
import { readJSON, STORAGE_KEYS } from '../store.js';

export const NO_SOLANA_WALLET = 'Solana wallet unavailable. Unlock your wallet and choose it again.';

export function browserSolanaWallets() {
  if (typeof window === 'undefined') return [];
  const choices = [];
  const backpack = window.backpack;
  for (const [id, name, provider] of [
    ['solana:phantom', 'Phantom', window.phantom?.solana],
    ['solana:solflare', 'Solflare', window.solflare],
    ['solana:backpack', 'Backpack', backpack?.solana ?? backpack],
    ['solana:browser', 'Solana wallet', window.solana],
  ]) {
    if (typeof provider?.connect !== 'function' || typeof provider.signTransaction !== 'function' ||
        choices.some(wallet => wallet.provider === provider)) continue;
    choices.push({ id, name: solanaWalletName(provider) ?? name, provider });
  }
  return choices;
}

function selectedWallet(connection) {
  const choices = browserSolanaWallets();
  // Older builds remembered only "solana". Never guess between extensions.
  if (connection === 'solana') return choices.length === 1 ? choices[0] : null;
  return choices.find(wallet => wallet.id === connection);
}

export function getSolanaProvider(connection = readJSON(STORAGE_KEYS.solanaConnection, 'solana')) {
  return selectedWallet(connection)?.provider ?? null;
}

function solanaWalletName(provider) {
  if (provider?.isPhantom) return 'Phantom';
  if (provider?.isSolflare) return 'Solflare';
  if (provider?.isBackpack) return 'Backpack';
}

export async function silentSolanaWallet() {
  const previous = readJSON(STORAGE_KEYS.solanaConnection);
  if (previous !== 'solana' && !(typeof previous === 'string' && previous.startsWith('solana:'))) return null;
  try { return await connectSolana(previous, undefined, true); }
  catch { return null; }
}

export async function connectSolana(connection = 'solana', expectedProvider, restore = false) {
  const wallet = selectedWallet(connection);
  const provider = wallet?.provider;
  if (!provider || (expectedProvider && provider !== expectedProvider)) throw new Error(NO_SOLANA_WALLET);
  const result = await provider.connect(restore ? { onlyIfTrusted: true } : undefined);
  const address = (result?.publicKey ?? provider.publicKey)?.toBase58();
  if (provider !== getSolanaProvider(connection) || !isSolanaWalletAddress(address) ||
      (provider.publicKey && provider.publicKey.toBase58() !== address)) {
    throw new Error('Could not verify the Solana account. Reconnect your wallet.');
  }
  return { address, providerName: wallet.name, provider };
}

export async function fetchSolanaBalance(address, asset) {
  const sdk = await import('./solana.js');
  return sdk.fetchSolanaBalance(address, asset);
}
