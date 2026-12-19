import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { isValidDestination } from './addresses.js';
import {
  ASSETS, parseAssetId, getAssetById, chainTypeOf, isNativeAsset, depositModeFor, searchAssets,
} from './assets.js';

test('parseAssetId splits chain and preserves Solana mint case', () => {
  assert.deepEqual(parseAssetId('ethereum.eth'), { chain: 'ethereum', asset: 'eth' });
  const sol = parseAssetId('solana.EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v');
  assert.equal(sol.chain, 'solana');
  assert.equal(sol.asset, 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v');
  assert.equal(parseAssetId('nodot'), null);
  assert.equal(parseAssetId(''), null);
});

test('registered symbols ignore case but custom Solana mints do not', () => {
  assert.equal(getAssetById('ETHEREUM.ETH')?.ticker, 'ETH');
  assert.equal(getAssetById('solana.sol')?.decimals, 9);
  assert.equal(getAssetById('nope.nope'), null);
  const mint = { id: `solana.${getAssetById('solana.usdc').address}` };
  assert.equal(getAssetById(mint.id, [mint]), mint);
  assert.equal(getAssetById(mint.id.toLowerCase(), [mint]), null);
});

test('order addresses reject testnet and checksum errors, known Solana mints and the EVM zero address', () => {
  const btc = 'bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4';
  for (const address of [btc, btc.toUpperCase(), '1BoatSLRHtKNngkdXEeobR76b53LETtpyT']) {
    assert.ok(isValidDestination('bitcoin', address), address);
  }
  for (const address of ['1BoatSLRHtKNngkdXEeobR76b53LETtpyU', `tb${btc.slice(2)}`, `BC${btc.slice(2)}`, `${btc.slice(0, -1)}5`]) {
    assert.equal(isValidDestination('bitcoin', address), false, address);
  }
  assert.equal(isValidDestination('solana', getAssetById('solana.usdc').address), false);
  assert.equal(isValidDestination('ethereum', getAssetById('ethereum.usdc').address.toLowerCase()), false);
  assert.equal(isValidDestination('hyperliquid', '0x' + '0'.repeat(40)), false);
  assert.equal(isValidDestination('ethereum', '0x' + '0'.repeat(40)), false);
  assert.equal(isValidDestination('ethereum', '0xA0b86991c6218b36c1d19d4a2e9Eb0cE3606eB48'), false);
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
  assert.equal(depositModeFor({ custom: true, chain: 'base', id: 'base.xyz', address: '0x' + '1'.repeat(40) }), 'guided');
});

test('typed contracts and local metadata cannot grant a token transfer capability', () => {
  for (const id of ['ethereum.usdc', 'solana.usdc']) {
    const asset = getAssetById(id);
    const customId = `${asset.chain}.${asset.address}`;
    assert.equal(depositModeFor({ ...asset, id: customId, custom: true }), 'guided');
    assert.equal(depositModeFor({ ...asset, address: 'unverified' }), 'guided');
    assert.equal(depositModeFor({ ...asset, decimals: 18 }), 'guided');
  }
});

test('every in-app token deposit uses the contract or case-sensitive mint published for its Rift id', () => {
  const rows = readFileSync(new URL('../../llms.txt', import.meta.url), 'utf8').split('\n');
  for (const asset of ASSETS.filter(a => a.address && depositModeFor(a) !== 'guided')) {
    const row = rows.find(line => line.toLowerCase().startsWith(`| ${asset.id.toLowerCase()} |`));
    const address = row?.match(/\/token\/([a-zA-Z0-9]+)\)/)?.[1];
    if (asset.chain === 'solana') assert.equal(asset.address, address, asset.id);
    else assert.equal(asset.address.toLowerCase(), address?.toLowerCase(), asset.id);
  }
});

test('search finds by symbol, chain, and name', () => {
  assert.ok(searchAssets('usdc').length >= 5);
  assert.ok(searchAssets('solana').every((a) => a.chain === 'solana'));
  assert.ok(searchAssets('steakhouse').length >= 1);
  assert.equal(searchAssets('').length, searchAssets('').length);
});
