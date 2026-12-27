import { baseUnitsToDecimalString } from './amount.js';
import { marketText } from './market.js';
import { radarMint, staleToken, tokenPrograms } from './radar.js';

// Report capabilities, not whether a particular transfer will incur a fee or succeed.
export const extensionNotes = {
  nonTransferable: 'This mint does not allow transfers.',
  transferFeeConfig: 'Transfer fees may reduce the amount received.',
  transferHook: 'A transfer hook can apply extra rules or block a transfer.',
  permanentDelegate: 'A permanent delegate may move or burn tokens.',
  defaultAccountState: 'New token accounts may start frozen.',
  pausableConfig: 'Transfers can be paused.',
  unreviewed: 'Some token extensions were not assessed.',
};
export const knownExtensions = new Set([...Object.keys(extensionNotes), 'metadataPointer', 'tokenMetadata']);

export const mintSupply = units => typeof units === 'string' && /^(0|[1-9]\d{0,19})$/.test(units) &&
  BigInt(units) <= 0xffffffffffffffffn;

export const staleShield = (result, now) => now < result.at || now - result.at >= 300_000;

export function validShield(result, mint, now) {
  return radarMint(mint) && result?.mint === mint && tokenPrograms.has(result.program) && mintSupply(result.supply) &&
    Number.isInteger(result.decimals) && result.decimals >= 0 && result.decimals <= 18 &&
    Number.isSafeInteger(result.slot) && result.slot > 0 && Number.isSafeInteger(result.at) && result.at > 0 &&
    !staleShield(result, now) && typeof result.canMint === 'boolean' && typeof result.canFreeze === 'boolean' &&
    Array.isArray(result.extensions) && result.extensions.length <= knownExtensions.size &&
    result.extensions.every(tag => knownExtensions.has(tag)) &&
    new Set(result.extensions).size === result.extensions.length &&
    (!result.extensions.length || tokenPrograms.get(result.program) === 'spl-token-2022');
}

export async function checkShield(row, signal, get = marketText, clock = Date.now) {
  signal.throwIfAborted();
  if (!radarMint(row.mint) || staleToken(row, clock())) throw new Error('Refresh the token first.');
  const raw = await get(`/mint-check/${row.mint}`, signal);
  signal.throwIfAborted();
  const result = JSON.parse(raw);
  const now = clock();
  if (staleToken(row, now) || !validShield(result, row.mint, now)) throw new Error('Unverified mint');
  if (result.program !== row.program || result.decimals !== row.decimals) {
    return { blocked: 'The token program or decimals differ from Jupiter. Refresh the token.' };
  }
  const mintControl = result.canMint ? 'Active' : 'Disabled';
  const freezeControl = result.canFreeze ? 'Active' : 'Disabled';
  const conflict = (row.mintControl !== 'Unknown' && row.mintControl !== mintControl) ||
    (row.freezeControl !== 'Unknown' && row.freezeControl !== freezeControl);
  const metadata = result.extensions.includes('tokenMetadata') ? 'Metadata on mint' :
    result.extensions.includes('metadataPointer') ? 'Metadata pointer present' : null;
  return { at: result.at, slot: result.slot, mintControl, freezeControl, conflict, metadata,
    supply: baseUnitsToDecimalString(BigInt(result.supply), result.decimals), decimals: result.decimals,
    program: tokenPrograms.get(result.program) === 'spl-token' ? 'SPL Token' : 'Token-2022',
    extensions: result.extensions.filter(name => Object.hasOwn(extensionNotes, name)),
    blocked: result.extensions.includes('nonTransferable') ? extensionNotes.nonTransferable : null };
}
