import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  parseAssetId, getAssetById, chainTypeOf, isNativeAsset, depositModeFor, searchAssets,
} from './assets.js';

test('parseAssetId splits chain and preserves Solana mint case', () => {
  assert.deepEqual(parseAssetId('ethereum.eth'), { chain: 'ethereum', asset: 'eth' });
  const sol = parseAssetId('solana.EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v');
  assert.equal(sol.chain, 'solana');
  assert.equal(sol.asset, 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v');
  assert.equal(parseAssetId('nodot'), null);
  assert.equal(parseAssetId(''), null);
});

test('getAssetById is case-insensitive on the whole id', () => {
  assert.equal(getAssetById('ETHEREUM.ETH')?.ticker, 'ETH');
  assert.equal(getAssetById('solana.sol')?.decimals, 9);
  assert.equal(getAssetById('nope.nope'), null);
});

test('chain types', () => {
  assert.equal(chainTypeOf('ethereum'), 'evm');
  assert.equal(chainTypeOf('solana'), 'solana');
  assert.equal(chainTypeOf('bitcoin'), 'bitcoin');
  assert.equal(chainTypeOf('hyperliquid'), 'hyperliquid');
  assert.equal(chainTypeOf('unknownchain'), null);
});

test('native detection', () => {
  assert.equal(isNativeAsset(getAssetById('ethereum.eth')), true);
  assert.equal(isNativeAsset(getAssetById('polygon.pol')), true);
  assert.equal(isNativeAsset(getAssetById('solana.sol')), true);
  assert.equal(isNativeAsset(getAssetById('ethereum.usdc')), false);
  assert.equal(isNativeAsset(getAssetById('ethereum.weth')), false);
});

test('deposit modes match the v1 wallet scope', () => {
  assert.equal(depositModeFor(getAssetById('ethereum.eth')), 'evm');
  assert.equal(depositModeFor(getAssetById('ethereum.usdc')), 'evm');
  assert.equal(depositModeFor(getAssetById('solana.sol')), 'solana');
  assert.equal(depositModeFor(getAssetById('solana.usdc')), 'solana');
  assert.equal(depositModeFor(getAssetById('bitcoin.btc')), 'guided');
  assert.equal(depositModeFor(getAssetById('hyperliquid.usdc')), 'guided');
  // No bundled contract -> guided, never a guessed transfer.
  assert.equal(depositModeFor(getAssetById('polygon.usdc')), 'guided');
});

test('search finds by symbol, chain, and name', () => {
  assert.ok(searchAssets('usdc').length >= 5);
  assert.ok(searchAssets('solana').every((a) => a.chain === 'solana'));
  assert.ok(searchAssets('steakhouse').length >= 1);
  assert.equal(searchAssets('').length, searchAssets('').length);
});
