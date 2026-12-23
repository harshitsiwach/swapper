import assert from 'node:assert/strict';
import test from 'node:test';
import { TransactionReceiptNotFoundError } from 'viem';
import { publicReceipt, transactionStatus } from './activity.js';
import { getPublicClient } from './chains.js';
import { solanaConnection } from './wallets/solana.js';

const txid = 'a'.repeat(64);
const hash = '0x' + txid;
const target = '0x' + '3'.repeat(40);

test('receipt sharing only exposes public registered labels for delivered swaps', () => {
  const order = {
    fromId: 'ethereum.eth', toId: 'base.usdc', status: 'delivered', payoutTx: hash,
    orderId: 'private', toAddress: target, amountIn: '0.05', amountOut: '101', name: 'Private contact',
  };
  assert.deepEqual(publicReceipt(order), {
    from: { ticker: 'ETH', network: 'Ethereum' }, to: { ticker: 'USDC', network: 'Base' },
  });
  for (const patch of [{ fromId: 'ethereum.custom' }, { toId: 'base.private' }, { status: 'refunded' },
    { status: 'executing' }, { payoutTx: null }, { toId: 'solana.sol' }]) {
    assert.equal(publicReceipt({ ...order, ...patch }), null);
  }
});

test('EVM checks pin the network, hash and direct wallet target; missing is not failed', async t => {
  const rpc = getPublicClient('ethereum');
  const network = t.mock.method(rpc, 'getChainId', async () => 1);
  const receipt = { transactionHash: hash, to: target, blockHash: '0x' + 'b'.repeat(64), blockNumber: 1n, status: 'success' };
  let result = receipt;
  const check = t.mock.method(rpc, 'getTransactionReceipt', async args => {
    assert.deepEqual(args, { hash });
    if (!result) throw new TransactionReceiptNotFoundError({ hash });
    return result;
  });
  const read = () => transactionStatus('ethereum', hash, target);
  network.mock.mockImplementationOnce(async () => 8453);
  await assert.rejects(read, /network/);
  await assert.rejects(transactionStatus('ethereum', txid));
  assert.equal(check.mock.callCount(), 0);
  assert.equal(await read(), 'confirmed');
  result = { ...receipt, status: 'reverted' };
  assert.equal(await read(), 'failed');
  result = null;
  assert.equal(await read(), 'pending');
  for (const patch of [{ status: undefined }, { transactionHash: receipt.blockHash }, { to: null }, { blockNumber: null },
    { to: '0x' + '4'.repeat(40) }]) {
    result = { ...receipt, ...patch };
    await assert.rejects(read);
  }
});

test('Solana checks keep signature case, verify mainnet and distinguish final failures from processing', async t => {
  const signature = '1'.repeat(63) + 'Z';
  const network = t.mock.method(solanaConnection, 'getGenesisHash', async () => '5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d');
  let value = [null];
  const requests = t.mock.method(solanaConnection, 'getSignatureStatuses', async (keys, options) => {
    assert.deepEqual(keys, [signature]);
    assert.equal(options.searchTransactionHistory, true);
    return { value };
  });
  const check = () => transactionStatus('solana', signature);
  network.mock.mockImplementationOnce(async () => 'other');
  await assert.rejects(check, /mainnet/);
  assert.equal(requests.mock.callCount(), 0);
  assert.equal(await check(), 'pending');
  const status = { slot: 10, confirmationStatus: 'confirmed', err: null };
  value = [{ ...status, confirmationStatus: 'processed' }];
  assert.equal(await check(), 'pending');
  value = [status];
  assert.equal(await check(), 'confirmed');
  value = [{ ...status, confirmationStatus: 'finalized', err: { InstructionError: [] } }];
  assert.equal(await check(), 'failed');
  for (value of [[], [null, null], [{ ...status, err: undefined }], [{ ...status, confirmationStatus: 'unknown' }]]) {
    await assert.rejects(check);
  }
});

test('Bitcoin status rejects replaced or unverified references and never treats a missing txid as failure', async t => {
  let response;
  const lookup = t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, `https://mempool.space/api/tx/${txid}`);
    assert.equal(options.cache, 'no-store');
    assert.equal(options.credentials, 'omit');
    return response;
  });
  await assert.rejects(transactionStatus('bitcoin', hash));
  await assert.rejects(transactionStatus('hyperliquid', hash));
  assert.equal(lookup.mock.callCount(), 0);
  const read = () => transactionStatus('bitcoin', txid);
  response = new Response(null, { status: 404 });
  assert.equal(await read(), 'pending');
  response = Response.json({ txid, status: { confirmed: false } });
  assert.equal(await read(), 'pending');
  const status = { confirmed: true, block_height: 3, block_hash: 'b'.repeat(64) };
  response = Response.json({ txid, status });
  assert.equal(await read(), 'confirmed');
  response = Response.json({ txid: 'c'.repeat(64), status });
  await assert.rejects(read);
  response = new Response(null, { status: 429 });
  await assert.rejects(read);
});
