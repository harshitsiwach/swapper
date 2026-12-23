import { base58, bech32, bech32m, createBase58check } from '@scure/base';
import { isAddress, sha256, zeroAddress } from 'viem';
import { CHAIN_META, ASSETS } from './assets.js';
import { getEvmChain } from './chains.js';

const base58check = createBase58check(bytes => sha256(bytes, 'bytes'));
const SOLANA_RE = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;

function isBitcoinAddress(address) {
  try {
    if (/^[13].{25,34}$/.test(address)) {
      const bytes = base58check.decode(address);
      return bytes.length === 21 && (bytes[0] === 0 || bytes[0] === 5);
    }
    if (!/^bc1[qp]/i.test(address)) return false;
    const taproot = address[3].toLowerCase() === 'p';
    const codec = taproot ? bech32m : bech32;
    const { prefix, words } = codec.decode(address);
    const size = codec.fromWords(words.slice(1)).length;
    return prefix === 'bc' && (taproot ? words[0] === 1 && size === 32 : words[0] === 0 && (size === 20 || size === 32));
  } catch { return false; }
}

function isSolanaWalletAddress(address) {
  if (typeof address !== 'string' || !SOLANA_RE.test(address)) return false;
  try {
    // Canonical, non-system 32-byte key. No need to load the transfer SDK to validate text.
    const bytes = base58.decode(address);
    if (bytes.length !== 32 || !bytes.some(Boolean) || base58.encode(bytes) !== address) return false;
    // A known mint is not a wallet — sending an order's output there would strand funds.
    const knownMint = ASSETS.some((a) => a.chain === 'solana' && a.address === address);
    if (knownMint) return false;
    return true;
  } catch {
    return false;
  }
}

/**
 * Validate an address for use as `to_address` (output, on the TO chain) or
 * `refund_address` (on the FROM chain). Hyperliquid destinations use the
 * 0x account address format.
 */
export function isValidDestination(chainId, address) {
  const meta = CHAIN_META[String(chainId).toLowerCase()];
  if (!meta || !address) return false;
  const a = String(address).trim();
  if (meta.type === 'evm' || meta.type === 'hyperliquid') {
    return isAddress(a) && a !== zeroAddress && !ASSETS.some(asset =>
      asset.chain === chainId.toLowerCase() && asset.address?.toLowerCase() === a.toLowerCase());
  }
  if (meta.type === 'bitcoin') return isBitcoinAddress(a);
  if (meta.type === 'solana') return isSolanaWalletAddress(a);
  return false;
}

export function destinationHint(chainId) {
  const meta = CHAIN_META[String(chainId).toLowerCase()];
  if (!meta) return 'Address';
  switch (meta.type) {
    case 'evm':
      return `0x… address on ${meta.name}`;
    case 'hyperliquid':
      return 'Your Hyperliquid account address (0x…)';
    case 'bitcoin':
      return 'Bitcoin address (bc1q… preferred)';
    case 'solana':
      return 'Solana wallet address (Base58, not a token account)';
    default:
      return 'Address';
  }
}

// Only an address may enter a review. In particular, never copy payment amounts,
// contract calls, redirects or other instructions out of a QR code or URI.
export function addressFromCode(chain, text) {
  if (typeof text !== 'string' || text.length > 160) return null;
  const raw = text.trim();
  if (isValidDestination(chain, raw)) return raw;
  let address;
  if (chain === 'bitcoin' || chain === 'solana') {
    const match = /^(bitcoin|solana):([a-z0-9]+)$/i.exec(raw);
    if (match?.[1].toLowerCase() === chain) address = match[2];
  } else {
    const match = /^ethereum:(?:pay-)?(0x[\da-f]{40})(?:@([1-9]\d*))?$/i.exec(raw);
    const network = getEvmChain(chain);
    if (match && network && (match[2] ?? '1') === String(network.id)) address = match[1];
  }
  return address && isValidDestination(chain, address) ? address : null;
}

export { isSolanaWalletAddress };
