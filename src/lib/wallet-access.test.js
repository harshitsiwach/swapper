import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import test from 'node:test';
import { pairReadSession, readPermissions, requestDepositAccess } from './wallets/access.js';

const owner = '0x' + '1'.repeat(40);
const other = '0x' + '2'.repeat(40);
const chain = 'eip155:1';
const order = {
  localId: 'fixture', orderId: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70', format: 'formatted',
  quoteId: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10', vaultId: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71',
  createdAt: Date.now(),
  fromId: 'ethereum.eth', toId: 'base.usdc', amountIn: '0.000000000000000001', status: 'awaiting_deposit',
  depositAddress: other, toAddress: '0x' + '3'.repeat(40), depositDeadline: new Date(Date.now() + 86400000).toISOString(),
};
const transfer = { from: owner, chainId: '0x1', to: other, value: '0x1' };

function fixture() {
  const proposals = [], requests = [], closed = [];
  const session = (topic, methods) => ({
    topic, pairingTopic: 'paired', expiry: Math.floor(Date.now() / 1000) + 300,
    namespaces: { eip155: { accounts: [`${chain}:${owner}`], methods, chains: [chain] } },
  });
  const read = session('read', ['eth_accounts', 'eth_chainId']);
  const grant = session('new', ['eth_sendTransaction']);
  const sessions = new Map([[read.topic, read]]);
  const client = {
    session: { getAll: () => [...sessions.values()], get: topic => sessions.get(topic) },
    async connect(proposal) {
      proposals.push(proposal);
      return { approval: async () => { sessions.set(grant.topic, grant); return grant; } };
    },
    async request(request) { requests.push(request); return 'fixture-hash'; },
    async disconnect({ topic }) { closed.push(topic); sessions.delete(topic); },
  };
  const provider = { accounts: [owner], chainId: 1, session: read, signer: { client } };
  const authorize = signal => requestDepositAccess(provider, order, transfer, signal);
  return { authorize, provider, client, read, grant, sessions, proposals, requests, closed };
}

test('WalletConnect accepts only the pairing shown for this prompt, not a late or cancelled session', async () => {
  const provider = new EventEmitter();
  const pairing = 'a'.repeat(64);
  const session = { topic: 'b'.repeat(64), pairingTopic: pairing };
  const controller = new AbortController();
  provider.connect = async ({ chains }) => {
    assert.deepEqual(chains, [1]);
    provider.emit('display_uri', `wc:${pairing}@2?relay-protocol=irn`);
    provider.session = { ...session, pairingTopic: 'c'.repeat(64) };
  };
  await assert.rejects(pairReadSession(provider, 1, controller.signal));
  provider.connect = async () => {
    provider.emit('display_uri', `wc:${pairing}@2?relay-protocol=irn`);
    provider.session = session;
  };
  assert.equal(await pairReadSession(provider, 1, controller.signal), session.topic);
  const late = pairReadSession(provider, 1, controller.signal);
  controller.abort();
  await assert.rejects(late, { name: 'AbortError' });
  assert.equal(provider.listenerCount('display_uri'), 0);
});

test('normal pairing requests reads only and a separate permission is not a payment', async () => {
  for (const methods of [readPermissions.methods, readPermissions.optionalMethods]) {
    assert.deepEqual(methods, ['eth_accounts', 'eth_chainId']);
  }
  const { authorize, provider, proposals, requests, closed } = fixture();
  const access = await authorize();
  const [{ pairingTopic, requiredNamespaces: { eip155 } }] = proposals;
  assert.equal(pairingTopic, 'paired');
  assert.deepEqual(eip155.chains, [chain]);
  assert.deepEqual(eip155.methods, ['eth_sendTransaction']);
  assert.deepEqual(requests, []);
  assert.ok(access.valid(provider, owner, 1, order));
  assert.ok(!access.valid(provider, other, 1, order));
  assert.ok(!access.valid(provider, owner, 8453, order));
  for (const patch of [{ orderId: order.quoteId }, { amountIn: '0.2' }, { depositAddress: owner },
    { toId: 'base.eth' }, { refundAddress: owner }, { depositDeadline: new Date(Date.now() + 3600000).toISOString() },
    { trackingOnly: true }]) {
    assert.ok(!access.valid(provider, owner, 1, { ...order, ...patch }));
    await assert.rejects(access.send({ ...order, ...patch }, transfer));
  }
  for (const patch of [{ from: other }, { chainId: '0x2105' }, { to: owner }, { data: '0xabcd' }, { value: '0x2' }]) {
    await assert.rejects(access.send(order, { ...transfer, ...patch }));
  }
  assert.equal(await access.send(order, transfer), 'fixture-hash');
  await assert.rejects(access.send(order, transfer));
  assert.deepEqual(requests, [{ topic: 'new', chainId: chain, request: { method: 'eth_sendTransaction', params: [transfer] } }]);
  assert.deepEqual(closed, ['new']);
});

test('a restored, mismatched, refused or expired session cannot approve a transfer', async () => {
  for (const change of [
    ({ grant }) => { grant.namespaces.eip155.accounts = [`${chain}:${other}`]; },
    ({ grant }) => { grant.namespaces.eip155.accounts.push(`${chain}:${other}`); },
    ({ grant }) => { grant.namespaces.eip155.chains.push('eip155:8453'); },
    ({ grant }) => { grant.namespaces.eip155.methods.push('personal_sign'); },
    ({ grant }) => { grant.namespaces.solana = { methods: ['solana_signTransaction'] }; },
    ({ grant }) => { grant.namespaces.eip155.chains = ['eip155:8453']; },
    ({ grant }) => { grant.namespaces.eip155.methods = ['eth_accounts']; },
    ({ grant }) => { grant.pairingTopic = 'unrelated'; },
    ({ grant }) => { grant.expiry = 1; },
    ({ sessions, grant }) => sessions.set(grant.topic, grant),
    ({ provider }) => { provider.chainId = 8453; },
    ({ read }) => { read.namespaces.eip155.accounts = [`${chain}:${other}`]; },
    ({ read }) => { read.namespaces.eip155.methods = ['eth_accounts']; },
    ({ read }) => { read.namespaces.eip155.methods = ['eth_sendTransaction']; },
    ({ read }) => { read.namespaces.eip155.methods.push('eth_sendTransaction'); },
    ({ client }) => { client.connect = async () => { throw new Error('Refused'); }; },
  ]) {
    const f = fixture();
    change(f);
    await assert.rejects(f.authorize());
    assert.equal(f.requests.length, 0);
    assert.ok(!f.closed.includes('read'));
  }
});

test('cancelling a pairing discards a late approval and a changed account invalidates access', async () => {
  const f = fixture(), controller = new AbortController();
  const pending = Promise.withResolvers();
  f.client.connect = async () => ({ approval: () => pending.promise });
  const access = f.authorize(controller.signal);
  await Promise.resolve();
  controller.abort();
  await assert.rejects(access);
  pending.resolve(f.grant);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(f.closed, ['new']);
  assert.deepEqual(f.requests, []);

  const current = fixture();
  const permitted = await current.authorize();
  current.provider.accounts = [other];
  assert.ok(!permitted.valid(current.provider, owner, 1, order));
  current.provider.accounts = [owner];
  await assert.rejects(permitted.send(order, transfer));
  assert.deepEqual(current.requests, []);
  await permitted.release();
  assert.deepEqual(current.closed, ['new']);
});

test('a replaced read session, pairing or client invalidates the grant without revoking read access', async () => {
  for (const replace of [
    f => { f.provider.signer.client = {}; },
    f => { f.provider.session = { ...f.read, topic: 'replacement' }; },
    f => { f.grant.topic = f.read.topic; },
    f => { f.read.pairingTopic = f.grant.pairingTopic = 'changed'; },
    f => { f.sessions.delete(f.read.topic); },
    f => { f.sessions.delete(f.grant.topic); },
    f => { f.grant.namespaces.eip155.accounts.push(`${chain}:${other}`); },
    f => { f.read.namespaces.eip155.methods.push('personal_sign'); },
  ]) {
    const f = fixture();
    const access = await f.authorize();
    replace(f);
    await assert.rejects(access.send(order, transfer));
    await access.release();
    assert.deepEqual(f.requests, []);
    assert.ok(!f.closed.includes(f.read.topic));
  }
});
