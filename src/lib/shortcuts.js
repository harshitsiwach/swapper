import { isValidDestination } from './addresses.js';
import { chainTypeOf, getAssetById, parseAssetId, sameAssetId } from './assets.js';

// Resolve saved IDs against today's registry. A shortcut cannot supply a
// contract, a quantity, an address, or any authority to pay an old order.
export function savedPairs(pairs) {
  if (!Array.isArray(pairs) || pairs.length > 12) throw new Error('Save up to 12 pairs. Remove one first.');
  const seen = new Set();
  return pairs.map(pair => {
    const from = getAssetById(pair?.from), to = getAssetById(pair?.to);
    const key = `${from?.id}:${to?.id}`;
    if (!from || !to || sameAssetId(from.id, to.id) || seen.has(key)) throw new Error('Check your saved pairs.');
    seen.add(key);
    return { from: from.id, to: to.id };
  });
}

export function favoriteIds(ids) {
  if (!Array.isArray(ids) || ids.some(id => !getAssetById(id))) throw new Error('Check your favorite tokens.');
  return [...new Set(ids.map(id => getAssetById(id).id))];
}

export function customRegistry(list) {
  if (!Array.isArray(list)) throw new Error('Cannot read custom assets.');
  const seen = new Set();
  return list.map(asset => {
    const { id, chain, riftSymbol, ticker, name, kind, decimals, address } = asset;
    const parsed = parseAssetId(id);
    const key = chain === 'solana' && riftSymbol?.length >= 32 ? id : id.toLowerCase();
    if (!parsed || !chainTypeOf(chain) || parsed.chain !== chain || parsed.asset !== riftSymbol ||
        id.length > 128 || !/^[\w.-]+$/.test(riftSymbol) || seen.has(key) || getAssetById(id) ||
        typeof ticker !== 'string' || !ticker.trim() || ticker.length > 14 || typeof name !== 'string' ||
        !['token', 'native', 'stable', 'stock', 'vault'].includes(kind) ||
        (address != null && typeof address !== 'string') ||
        (decimals !== null && (!Number.isInteger(decimals) || decimals < 0 || decimals > 18))) {
      throw new Error('Check the custom asset details.');
    }
    seen.add(key);
    return { id, chain, riftSymbol, ticker, name, kind, decimals, address, custom: true, iconSymbol: null };
  });
}

export function contacts(list) {
  if (!Array.isArray(list) || list.length > 32) throw new Error('Save up to 32 contacts. Remove one first.');
  const names = new Set();
  return list.map(({ name, address, chain }) => {
    if (typeof name !== 'string' || !/^[\p{L}\p{N}][\p{L}\p{N} ._-]{0,23}$/u.test(name) ||
        typeof address !== 'string' || address !== address.trim() || typeof chain !== 'string' ||
        chain !== chain.toLowerCase() || !isValidDestination(chain, address)) {
      throw new Error('Use a short name and a valid address on this network.');
    }
    const key = `${chain}:${name.trim().toLowerCase()}`;
    if (names.has(key)) throw new Error('Use a different name for this network.');
    names.add(key);
    return { name: name.trim(), chain, address };
  });
}
