import assert from 'node:assert/strict';
import test from 'node:test';
import { createL1ActionHash } from '@nktkas/hyperliquid/signing';
import { generatePrivateKey, privateKeyToAccount } from 'viem/accounts';
import { perpsFixture } from '../../tools/perps-fixture.js';
import { connectEmbedded } from './wallets/privy.js';
import { lastAction, prepareAction, reconcile, submitAction } from './perps/exchange.js';
import { spentRisk } from './perps/account.js';
import { units } from './perps/market.js';

// Node-only throwaway signer, an expired clock and intercepted transport.
// Never load a browser, an actual wallet, credentials, or a live endpoint.
const start = Date.UTC(2024, 0, 1);
const entry = { kind: 'open', side: 'long', budget: '20', leverage: 1 };
const fill = (closedPnl, fee) => ({ time: start, closedPnl, fee, feeToken: 'USDC' });
const funding = usdc => ({ time: start, delta: { type: 'funding', usdc } });
const short = { coin: 'BTC', szi: '-0.001', leverage: { type: 'isolated', value: 1 },
  entryPx: '52000', liquidationPx: '98500', unrealizedPnl: '2', cumFunding: { sinceOpen: '0' }, marginUsed: '52' };

async function fixture(t) {
  t.mock.timers.enable({ apis: ['Date'], now: start });
  const signer = privateKeyToAccount(generatePrivateKey());
  const user = signer.address.toLowerCase();
  const { state, read } = perpsFixture(user);
  const writes = [], prompts = [], storage = new Map();
  const page = { isSecureContext: true };
  page.top = page;
  const context = {
    window: page, document: { hidden: false }, location: { protocol: 'https:', origin: 'https://swapper.test' },
    navigator: { onLine: true, locks: { request: (name, options, task) => task(!state.locked) } },
    localStorage: {
      getItem: k => storage.get(k) ?? null,
      setItem: (k, v) => { if (!state.full) storage.set(k, v); },
    },
  };
  for (const [key, value] of Object.entries(context)) {
    const original = Object.getOwnPropertyDescriptor(globalThis, key);
    Object.defineProperty(globalThis, key, { configurable: true, value });
    t.after(() => { if (original) Object.defineProperty(globalThis, key, original); else delete globalThis[key]; });
  }
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    if (url === '/perps-release') return Response.json({ origin: state.released ? location.origin : null });
    const body = JSON.parse(options.body);
    if (url === 'https://api.hyperliquid-testnet.xyz/info' || url === 'https://api.hyperliquid.xyz/info') return Response.json(read(body));
    writes.push({ url, body, record: lastAction(url.includes('testnet') ? 'testnet' : 'mainnet', user) });
    if (state.timeout) throw new Error('No response');
    if (state.receipt) return Response.json(state.receipt);
    const order = body.action.orders?.[0];
    const filled = order && { totalSz: state.partial || order.s, avgPx: '50000', oid: 12, cloid: order.c };
    return Response.json({ status: 'ok', response: order ? { type: 'order', data: { statuses: [{ filled }] } } : { type: 'default' } });
  });
  const provider = { request: async ({ method }) => {
    if (method === 'eth_accounts') return [state.active ?? user];
    if (method === 'eth_chainId') return state.chain ?? '0x1';
    throw new Error('Unexpected wallet method');
  } };
  const accounts = { userId: 'mock', evm: { address: signer.address, getEthereumProvider: async () => provider },
    sol: { address: 'fixture', standardWallet: {} } };
  const { evm: wallet } = await connectEmbedded(accounts, { id: 1 }, () => state.logout ? null : accounts, null,
    async (typed, options) => {
      prompts.push({ typed, options });
      if (state.refuse) throw Object.assign(new Error('Declined'), { code: state.refuse });
      const signature = await signer.signTypedData(typed);
      state.afterPrompt?.();
      return { signature: state.invalid ? '0x' + '1'.repeat(130) : signature };
    });
  const review = (action = entry, network = 'testnet') =>
    prepareAction(network, wallet, 'BTC', action, () => !state.interrupted);
  return { user, state, storage, writes, prompts, review };
}

test('the loss check counts adverse realized P&L, fees and funding, not rebates or profits', () => {
  assert.equal(spentRisk([fill('-1.95', '0.000001'), fill('99', '-1')], [funding('-0.05'), funding('1')], start),
    units('2.000001'));
  assert.equal(spentRisk(Array(500).fill(fill('0', '0')), [], start), null);
  assert.equal(spentRisk([{ ...fill('1', '1'), feeToken: 'OTHER' }], [], start), null);
  assert.equal(spentRisk([], [{ ...funding('-50'), time: start - 86400001 }], start), null);
});

test('review rejects wrong network, role, owner, stale balance, unsupported leverage, capacity and loss risk before signing', async t => {
  const { state, review, prompts, writes } = await fixture(t);
  await assert.rejects(review(entry, 'mainnet'), /locked/);
  assert.equal(state.reads.length, 0);
  const baseline = { ...state };
  for (const changes of [
    { role: 'agent' }, { mode: 'unifiedAccount' }, { mode: 'portfolioMargin' }, { user: '0x' + '3'.repeat(40) },
    { timeOffset: -20000 }, { orders: [{}] }, { capacity: ['0', '1000'] }, { available: ['12', '50'] },
    { leverage: { type: 'cross', value: 1 } }, { positions: [short] }, { fills: [fill('-80.5', '0.1')] },
    { funding: [funding('-90')] },
  ]) {
    Object.assign(state, baseline, changes);
    await assert.rejects(review());
  }
  Object.assign(state, baseline);
  await assert.rejects(review({ kind: 'leverage', leverage: 5 }), /3x/);
  state.leverage = { type: 'isolated', value: 3 };
  await assert.rejects(review({ ...entry, leverage: 3, budget: '90' }), /\$250/);
  assert.deepEqual([prompts.length, writes.length], [0, 0]);
});

test('only the reviewed order can reach the test transport, once, with a preexisting recovery record', async t => {
  const { user, state, storage, writes, prompts, review } = await fixture(t);
  state.partial = '0.00025';
  const value = await review();
  assert.equal(prompts.length, 0);
  assert.throws(() => { value.quote.size = 1n; });
  await assert.rejects(submitAction({ ...value }));
  assert.match(await submitAction(value), /Partial fill/);
  await assert.rejects(submitAction(value));
  assert.equal(writes.length, 1);
  const [{ url, body, record }] = writes;
  assert.equal(url, 'https://api.hyperliquid-testnet.xyz/exchange');
  assert.equal(record.pending, true);
  assert.match(record.id, /^0x[0-9a-f]{32}$/);
  assert.deepEqual(body.action, { type: 'order', orders: [{ a: 3, b: true, p: '50250', s: '0.00039',
    r: false, t: { limit: { tif: 'Ioc' } }, c: record.id }], grouping: 'na' });
  assert.equal(body.nonce, start);
  assert.equal(body.expiresAfter, start + 45000);
  assert.equal(prompts.length, 1);
  const [{ typed, options }] = prompts;
  assert.equal(options.address.toLowerCase(), user);
  assert.equal(options.uiOptions.showWalletUIs, true);
  assert.equal(typed.message.source, 'b');
  assert.equal(typed.message.connectionId, createL1ActionHash(body));
  assert.equal(lastAction('testnet', user).pending, false);
  assert.equal(lastAction('mainnet', user), null);
  assert.doesNotMatch([...storage.values()].join(), /signature|connectionId|nonce/);
  assert.ok(state.reads.filter(r => r.user).every(r => r.user === user));
});

test('a mainnet review uses a distinct domain and recovery slot and rechecks release after approval', async t => {
  const { state, review, writes, prompts, user } = await fixture(t);
  state.released = true;
  state.afterPrompt = () => { state.released = false; };
  await assert.rejects(submitAction(await review(entry, 'mainnet')), /locked/);
  assert.equal(writes.length, 0);
  state.released = true;
  state.afterPrompt = null;
  const approved = await review(entry, 'mainnet');
  await submitAction(approved);
  await assert.rejects(submitAction(approved));
  assert.equal(writes.length, 1);
  assert.equal(writes[0].url, 'https://api.hyperliquid.xyz/exchange');
  assert.equal(writes[0].record.pending, true);
  assert.equal(prompts.at(-1).typed.message.source, 'a');
  assert.equal(prompts.at(-1).typed.message.connectionId, createL1ActionHash(writes[0].body));
  assert.equal(lastAction('mainnet', user).pending, false);
  assert.equal(lastAction('testnet', user), null);
});

test('changed sessions, late approvals, unverified signatures, storage failure and new exposure cannot submit', async t => {
  const { state, review, prompts, writes, storage } = await fixture(t);
  const first = await review();
  state.locked = true;
  await assert.rejects(submitAction(first), /tab/);
  state.locked = false;
  const stale = await review();
  t.mock.timers.tick(16000);
  await assert.rejects(submitAction(stale), /expired/);
  assert.equal(prompts.length, 0);
  for (const flag of ['refuse', 'invalid', 'full']) {
    state[flag] = true;
    await assert.rejects(submitAction(await review()));
    state[flag] = false;
  }
  const controller = new AbortController();
  state.afterPrompt = () => controller.abort();
  await assert.rejects(submitAction(await review(), { signal: controller.signal }));
  for (const changes of [
    { logout: true }, { active: '0x' + '9'.repeat(40) }, { chain: '0xa' }, { interrupted: true },
    { positions: [short] }, { mark: '51111' }, { leverage: { type: 'cross', value: 1 } },
  ]) {
    const prior = { ...state };
    state.afterPrompt = () => Object.assign(state, changes);
    await assert.rejects(submitAction(await review()));
    for (const key of Object.keys(changes)) state[key] = prior[key];
  }
  state.afterPrompt = () => t.mock.timers.tick(46000);
  await assert.rejects(submitAction(await review()));
  assert.equal(writes.length, 0);
  assert.equal(storage.size, 0);
});

test('changing leverage cannot include a trade; closing a short is a reduce-only buy even after losses', async t => {
  const { state, writes, review } = await fixture(t);
  await submitAction(await review({ kind: 'leverage', leverage: 2 }));
  assert.deepEqual(writes[0].body.action, { type: 'updateLeverage', asset: 3, isCross: false, leverage: 2 });
  state.positions = [short];
  state.fills = [fill('-150', '0.01')];
  state.capacity = ['0', '0'];
  await submitAction(await review({ kind: 'close' }));
  const [order] = writes[1].body.action.orders;
  assert.equal(order.b, true);
  assert.equal(order.r, true);
  assert.equal(order.s, '0.001');
  const close = await review({ kind: 'close' });
  state.positions = [{ ...short, szi: '-0.0005' }];
  await assert.rejects(submitAction(close), /position changed/);
  assert.equal(writes.length, 2);
});

test('policy errors never dispatch and a confirmed venue rejection is distinct from a lost response', async t => {
  const { state, writes, review, user } = await fixture(t);
  state.refuse = 'policy_violation';
  await assert.rejects(submitAction(await review()), /policy blocked.*Nothing was submitted/);
  assert.equal(writes.length, 0);
  state.refuse = false;
  state.receipt = { status: 'ok', response: { type: 'order', data: { statuses: [{ error: 'Insufficient margin' }] } } };
  assert.match(await submitAction(await review()), /Insufficient trading margin/);
  assert.equal(lastAction('testnet', user).pending, false);
  state.receipt = { status: 'ok', response: { type: 'order', data: { statuses: [] } } };
  await assert.rejects(submitAction(await review()), /uncertain/);
  assert.equal(lastAction('testnet', user).pending, true);
});

test('an empty exchange error is not confirmation that the order was rejected', async t => {
  const { state, review, user } = await fixture(t);
  state.receipt = { status: 'err', response: '   ' };
  await assert.rejects(submitAction(await review()), /uncertain/);
  assert.equal(lastAction('testnet', user).pending, true);
});

for (const conflict of ['error', 'resting', 'wrong client ID']) {
  test(`a fill with ${conflict} keeps the original action pending`, async t => {
    const { state, writes, review, user } = await fixture(t);
    const filled = { totalSz: '0.00025', avgPx: '50000', oid: 12 };
    const result = { filled };
    if (conflict === 'wrong client ID') filled.cloid = '0x' + '0'.repeat(32);
    else result[conflict] = conflict === 'error' ? 'Rejected' : { oid: 13 };
    state.receipt = { status: 'ok', response: { type: 'order', data: { statuses: [result] } } };
    await assert.rejects(submitAction(await review()), /uncertain/);
    assert.equal(lastAction('testnet', user).pending, true);
    await assert.rejects(review(), /uncertain/);
    assert.equal(writes.length, 1);
  });
}

test('a lost response locks another review; only a matching terminal order status clears it, without resending', async t => {
  const { state, user, writes, prompts, review } = await fixture(t);
  state.timeout = true;
  await assert.rejects(submitAction(await review()), /uncertain/);
  const record = lastAction('testnet', user);
  await assert.rejects(review(), /uncertain/);
  await assert.rejects(reconcile(record), /No matching/);
  assert.deepEqual(state.reads.at(-1), { type: 'orderStatus', user, oid: record.id });
  const details = { coin: 'BTC', side: 'B', tif: 'Ioc', reduceOnly: false, origSz: record.size,
    limitPx: record.price, cloid: record.id };
  for (const [status, wrong] of [['open', {}], ['triggered', {}], ['cancelRejected', {}],
    ['filled', { coin: 'ETH' }], ['filled', { reduceOnly: true }]]) {
    state.status = { status: 'order', order: { order: { ...details, ...wrong }, status } };
    await assert.rejects(reconcile(record));
    assert.equal(lastAction('testnet', user).pending, true);
  }
  state.status = { status: 'order', order: { order: details, status: 'canceled' } };
  await reconcile(record);
  assert.equal(lastAction('testnet', user).pending, false);
  assert.equal(writes.length, 1);
  assert.equal(prompts.length, 1);
});
