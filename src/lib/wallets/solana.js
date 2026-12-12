import {
  Connection, PublicKey, SystemProgram, Transaction, LAMPORTS_PER_SOL,
} from '@solana/web3.js';
import {
  getOrCreateAssociatedTokenAccount, createTransferCheckedInstruction, getMint,
  getAssociatedTokenAddress,
} from '@solana/spl-token';
import { isNativeAsset } from '../assets.js';
import { decimalToBaseUnits } from '../amount.js';
import { explorerTxUrl } from '../chains.js';

const RPC_URL = import.meta.env.VITE_SOLANA_RPC_URL || 'https://api.mainnet-beta.solana.com';
export const solanaConnection = new Connection(RPC_URL, 'confirmed');

/**
 * Find an injected Solana wallet provider (Phantom, Solflare, Backpack…).
 * These expose `window.solana` or namespaced providers.
 */
export function getSolanaProvider() {
  if (typeof window === 'undefined') return null;
  const candidates = [
    window.phantom?.solana,
    window.solflare,
    window.backpack?.solana,
    window.solana,
  ];
  return candidates.find((p) => p && typeof p.connect === 'function' && typeof p.signTransaction === 'function') ?? null;
}

export function hasSolanaWallet() {
  return Boolean(getSolanaProvider());
}

export function solanaWalletName(provider) {
  if (!provider) return 'Solana wallet';
  if (provider.isPhantom) return 'Phantom';
  if (provider.isSolflare) return 'Solflare';
  if (provider.isBackpack) return 'Backpack';
  return 'Solana wallet';
}

export async function connectSolana() {
  const provider = getSolanaProvider();
  if (!provider) {
    throw new Error('No Solana wallet found. Install Phantom or Solflare to send from Solana in-app.');
  }
  const result = await provider.connect();
  const publicKey = result?.publicKey ?? provider.publicKey;
  if (!publicKey) throw new Error('Solana wallet returned no public key.');
  return { address: publicKey.toBase58(), providerName: solanaWalletName(provider) };
}

export async function silentSolanaAddress() {
  const provider = getSolanaProvider();
  if (!provider) return null;
  try {
    const result = await provider.connect({ onlyIfTrusted: true });
    return (result?.publicKey ?? provider.publicKey)?.toBase58() ?? null;
  } catch {
    return null;
  }
}

async function resolveSolanaDecimals(asset) {
  if (asset.decimals !== null && asset.decimals !== undefined) return asset.decimals;
  if (!asset.address) return null;
  const mint = new PublicKey(asset.address);
  const info = await getMint(solanaConnection, mint);
  return info.decimals;
}

/** Formatted balance string for a Solana asset. */
export async function fetchSolanaBalance(address, asset) {
  const owner = new PublicKey(address);
  if (isNativeAsset(asset) || !asset.address) {
    const lamports = await solanaConnection.getBalance(owner);
    return String(lamports / LAMPORTS_PER_SOL);
  }
  const mint = new PublicKey(asset.address);
  const ata = await getAssociatedTokenAddress(mint, owner);
  try {
    const balance = await solanaConnection.getTokenAccountBalance(ata);
    return balance.value.uiAmountString;
  } catch {
    return '0';
  }
}

/**
 * Send a Solana deposit (native SOL or SPL token) to the order's deposit
 * wallet address. For SPL, the deposit wallet's associated token account is
 * created/found first (sender pays the rent) — never send to the mint itself.
 * Returns { signature, explorerUrl, decimals, fromAddress }.
 */
export async function sendSolanaDeposit({ asset, depositAddress, amountIn, onStep }) {
  const provider = getSolanaProvider();
  if (!provider) throw new Error('No Solana wallet found. Connect one first.');
  await provider.connect();
  const fromPubkey = provider.publicKey;
  if (!fromPubkey) throw new Error('Solana wallet is not connected.');
  const toPubkey = new PublicKey(depositAddress);
  const decimals = isNativeAsset(asset) ? 9 : await resolveSolanaDecimals(asset);
  if (decimals === null || decimals === undefined) {
    throw new Error('Could not determine the token decimals for this mint. Try again, or add the token as a custom asset with its decimals.');
  }
  const baseAmount = decimalToBaseUnits(amountIn, decimals);

  const tx = new Transaction();
  if (isNativeAsset(asset) || !asset.address) {
    // web3.js encodes lamports as a JS number in the transfer instruction.
    if (baseAmount > BigInt(Number.MAX_SAFE_INTEGER)) {
      throw new Error('That SOL amount is too large to send safely in one transfer. Split it into smaller deposits.');
    }
    tx.add(SystemProgram.transfer({
      fromPubkey,
      toPubkey,
      lamports: Number(baseAmount),
    }));
  } else {
    const mint = new PublicKey(asset.address);
    onStep?.('Finding the deposit token account…');
    const sourceAta = await getOrCreateAssociatedTokenAccount(solanaConnection, fromPubkey, mint, fromPubkey);
    const destAta = await getOrCreateAssociatedTokenAccount(solanaConnection, fromPubkey, mint, toPubkey);
    tx.add(createTransferCheckedInstruction(
      sourceAta.address, mint, destAta.address, fromPubkey, baseAmount, decimals,
    ));
  }

  tx.feePayer = fromPubkey;
  const { blockhash, lastValidBlockHeight } = await solanaConnection.getLatestBlockhash();
  tx.recentBlockhash = blockhash;

  onStep?.('Approve the transaction in your wallet…');
  const signed = await provider.signTransaction(tx);
  const raw = signed.serialize();
  const signature = await solanaConnection.sendRawTransaction(raw, { skipPreflight: false });

  onStep?.('Waiting for confirmation…');
  await solanaConnection.confirmTransaction(
    { signature, blockhash, lastValidBlockHeight },
    'confirmed',
  );
  onStep?.('Deposit confirmed!');
  return {
    signature,
    explorerUrl: explorerTxUrl('solana', signature),
    decimals,
    fromAddress: fromPubkey.toBase58(),
  };
}
