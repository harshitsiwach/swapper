import assert from 'node:assert/strict';
import test from 'node:test';
import { PublicKey, SystemInstruction, Transaction } from '@solana/web3.js';
import {
  AccountLayout, AccountState, ASSOCIATED_TOKEN_PROGRAM_ID, MintLayout, TOKEN_PROGRAM_ID, decodeTransferCheckedInstruction,
  getAssociatedTokenAddressSync,
} from '@solana/spl-token';
import { decodeFunctionData, erc20Abi, toHex } from 'viem';
import { getAssetById } from './assets.js';
import { getPublicClient } from './chains.js';
import { beginDepositLookup, chooseExternal, confirmUnsent, markExternalSent, paymentState, submitPayment } from './payment.js';
import { fetchEvmBalance, prepareEvmDeposit } from './wallets/evm.js';
import { connectEmbedded, embeddedAccounts } from './wallets/privy.js';
import { fetchSolanaBalance, prepareSolanaDeposit, solanaConnection as rpc } from './wallets/solana.js';

const account = '0x' + '1'.repeat(40);
const order = {
  localId: 'fixture', format: 'formatted', vaultId: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71', createdAt: Date.now(),
  orderId: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70', quoteId: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10',
  fromId: 'ethereum.usdc', toId: 'base.usdc', status: 'awaiting_deposit', amountIn: '1234.000001',
  depositAddress: '0x' + '2'.repeat(40), toAddress: '0x' + '3'.repeat(40),
  depositDeadline: new Date(Date.now() + 86400000).toISOString(),
};
const txid = '0x' + 'a'.repeat(64);
const review = (preview, source = order) => ({ order: { ...source }, expires: Date.now() + 35000, ...preview });

function fixtures(t, wallet = {}) {
  const data = new Map();
  const storage = {
    getItem: k => data.get(k) ?? null, setItem: (k, v) => data.set(k, v), removeItem: k => data.delete(k),
  };
  for (const [name, value] of Object.entries({ window: wallet, localStorage: storage })) {
    const previous = Object.getOwnPropertyDescriptor(globalThis, name);
    Object.defineProperty(globalThis, name, { configurable: true, value });
    t.after(() => {
      if (previous) Object.defineProperty(globalThis, name, previous);
      else delete globalThis[name];
    });
  }
  t.mock.method(globalThis, 'fetch', () => assert.fail('Unexpected network call'));
  return storage;
}

test('a payment needs a current review, writable storage and an unpaid order without external instructions', async t => {
  const storage = fixtures(t);
  let requests = 0;
  const ticket = review({ submit: ask => ask(() => { requests++; return txid; }) });
  await assert.rejects(submitPayment(order, { ...ticket, expires: Date.now() }));
  await assert.rejects(submitPayment(order, { ...ticket, order: { ...order, orderId: order.quoteId } }));
  for (const state of [{ trackingOnly: true }, { status: 'executing' }, { depositTx: txid }, { checkFailed: true }]) {
    await assert.rejects(submitPayment({ ...order, ...state }, ticket));
  }
  const save = storage.setItem;
  storage.setItem = () => { throw new Error('Full'); };
  await assert.rejects(submitPayment(order, { ...ticket }), /storage/);
  storage.setItem = () => {};
  await assert.rejects(submitPayment(order, { ...ticket }), /storage/);
  storage.setItem = save;
  await chooseExternal(order);
  await assert.rejects(submitPayment(order, ticket));
  assert.equal(requests, 0);
});

test('a wallet approval belongs to one immutable invoice, not just the order ID', async t => {
  fixtures(t);
  let requests = 0;
  const ticket = review({ submit: ask => ask(() => { requests++; return txid; }) });
  for (const patch of [
    { localId: 'different' }, { vaultId: order.orderId }, { createdAt: order.createdAt - 1000 }, { format: 'raw' },
    { amountIn: '1234.000002' }, { fromId: 'ethereum.usdt' }, { toId: 'base.eth' }, { quoteId: order.orderId },
    { depositAddress: account }, { toAddress: account }, { refundAddress: account },
    { depositDeadline: new Date(Date.now() + 3600000).toISOString() },
  ]) {
    await assert.rejects(submitPayment({ ...order, ...patch }, ticket));
  }
  const latest = { ...order };
  const changedDuringAccountCheck = review({ submit: ask => {
    latest.status = 'funded';
    return ask(() => { requests++; return txid; });
  } });
  await assert.rejects(submitPayment(order, changedDuringAccountCheck, () => latest));
  assert.equal(paymentState(order.orderId), null);
  assert.equal(requests, 0);
});

test('concurrent wallet attempts dispatch once and missing acknowledgement stays locked', async t => {
  fixtures(t);
  let requests = 0;
  const { promise, reject } = Promise.withResolvers();
  const ticket = review({ submit: ask => ask(() => { requests++; return promise; }) });
  const first = submitPayment(order, ticket);
  await assert.rejects(submitPayment(order, ticket));
  reject(new Error('No acknowledgement'));
  await assert.rejects(first, /acknowledgement/);
  await assert.rejects(submitPayment(order, ticket));
  assert.equal(paymentState(order.orderId), 'pending');
  assert.equal(requests, 1);
});

test('only a plausible manual payment pauses the order, including after an interrupted lookup', async t => {
  fixtures(t);
  for (const changed of [{ status: 'frozen' }, { status: 'funded' }, { trackingOnly: true }]) {
    await assert.rejects(beginDepositLookup({ ...order, ...changed }, txid));
  }
  await assert.rejects(beginDepositLookup(order, txid.slice(2)));
  assert.equal(paymentState(order.orderId), null);
  await chooseExternal(order);
  await beginDepositLookup(order, txid);
  assert.equal(paymentState(order.orderId), 'external-pending');
  await beginDepositLookup(order, txid);
  await assert.rejects(submitPayment(order, review({ submit: ask => ask(() => assert.fail('Already paid')) })));
  await assert.rejects(chooseExternal(order));
});

test('reporting manual payment closes instructions without inventing a transaction', async t => {
  fixtures(t);
  await chooseExternal(order);
  await markExternalSent(order);
  assert.equal(paymentState(order.orderId), 'external-pending');
  await assert.rejects(chooseExternal(order));
  await confirmUnsent(order, 'external-pending', async () => order);
  assert.equal(paymentState(order.orderId), 'external');
  await assert.rejects(submitPayment(order, review({ submit: () => assert.fail('External deposit') })));
});

test('an explicit unpaid check cannot clear a changed order, a newer marker or a submitted transaction', async t => {
  const storage = fixtures(t);
  let sent = 0;
  const ticket = review({ submit: ask => ask(() => { sent++; throw new Error('Disconnected'); }) });
  await assert.rejects(submitPayment(order, ticket), /Disconnected/);
  for (const fresh of [null, { ...order, submittedTx: txid }, { ...order, depositTx: txid },
    { ...order, trackingOnly: true }, { ...order, depositAddress: account }, { ...order, checkFailed: true }]) {
    await assert.rejects(confirmUnsent(order, 'pending', async () => fresh));
    assert.equal(paymentState(order.orderId), 'pending');
  }
  await confirmUnsent(order, 'pending', async () => order);
  assert.equal(paymentState(order.orderId), null);
  await assert.rejects(submitPayment(order, ticket), /Review/);
  assert.equal(sent, 1);
  await beginDepositLookup(order, txid);
  await assert.rejects(confirmUnsent(order, 'pending', async () => {
    storage.setItem(`swapper-payment-${order.orderId}-v1`, txid);
    return order;
  }));
  await assert.rejects(confirmUnsent(order, txid, async () => order));
  assert.equal(paymentState(order.orderId), txid);
});

test('a delayed refusal after timeout cannot unlock a payment, even with a fresh preview', async t => {
  fixtures(t);
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let sent = 0;
  const pending = Promise.withResolvers();
  const ticket = review({ submit: ask => ask(() => { sent++; return pending.promise; }) });
  const attempt = submitPayment(order, ticket);
  t.mock.timers.tick(120000);
  await assert.rejects(attempt, /timed out/);
  pending.reject(Object.assign(new Error('Late result'), { code: 4001 }));
  await assert.rejects(submitPayment(order, { ...ticket }));
  await assert.rejects(chooseExternal(order));
  assert.equal(paymentState(order.orderId), 'pending');
  assert.equal(sent, 1);
});

test('a status change during a wallet signature prevents a separate broadcast', async t => {
  fixtures(t);
  const current = { ...order };
  const ticket = review({ submit: async (askWallet, beforeBroadcast) => {
    await askWallet(() => { current.status = 'funded'; });
    beforeBroadcast();
    assert.fail('A funded order cannot be paid twice');
  } });
  await assert.rejects(submitPayment(order, ticket, () => current), /while signing/);
  assert.equal(paymentState(order.orderId), 'pending');
});

test('returning visible and online after an interrupted signature must not resume broadcast', async t => {
  fixtures(t);
  const controller = new AbortController();
  const ticket = review({ submit: async (askWallet, beforeBroadcast) => {
    await askWallet(() => { controller.abort(); });
    beforeBroadcast();
    assert.fail('Interrupted signature was broadcast');
  } });
  await assert.rejects(submitPayment(order, ticket, () => order, controller.signal), /while signing/);
  assert.equal(paymentState(order.orderId), 'pending');
});

test('a network loss before handoff stops the request; after handoff it preserves the lock and stops broadcast', async t => {
  fixtures(t);
  const nav = globalThis.navigator;
  const previous = Object.getOwnPropertyDescriptor(nav, 'onLine');
  Object.defineProperty(nav, 'onLine', { configurable: true, writable: true, value: false });
  t.after(() => {
    if (previous) Object.defineProperty(nav, 'onLine', previous);
    else delete nav.onLine;
  });
  let requests = 0;
  const preview = () => review({ submit: async (ask, beforeBroadcast) => {
    await ask(() => { requests++; nav.onLine = false; });
    beforeBroadcast();
    assert.fail('Offline broadcast');
  } });
  await assert.rejects(submitPayment(order, preview()));
  assert.equal(paymentState(order.orderId), null);
  assert.equal(requests, 0);
  nav.onLine = true;
  await assert.rejects(submitPayment(order, preview()), /while signing/);
  await assert.rejects(confirmUnsent(order, 'pending', async () => order));
  assert.equal(paymentState(order.orderId), 'pending');
  assert.equal(requests, 1);
});

test('a balance never comes from another network or an asset with the wrong decimals', async t => {
  fixtures(t);
  const asset = getAssetById(order.fromId);
  const client = getPublicClient('ethereum');
  const chain = t.mock.method(client, 'getChainId', async () => 8453);
  const calls = t.mock.method(client, 'readContract', async () => 18);
  await assert.rejects(fetchEvmBalance('ethereum', account, asset), /network/);
  await assert.rejects(fetchEvmBalance('ethereum', account, getAssetById('base.usdc')), /network/);
  assert.equal(calls.mock.callCount(), 0);
  chain.mock.mockImplementation(async () => 1);
  await assert.rejects(fetchEvmBalance('ethereum', account, asset), /decimals/);
  assert.equal(calls.mock.calls[0].arguments[0].functionName, 'decimals');
  t.mock.method(rpc, 'getGenesisHash', async () => 'not-mainnet');
  await assert.rejects(fetchSolanaBalance(payer.toBase58(), getAssetById('solana.sol')), /mainnet/);
});

test('ERC-20 simulation and the single approved request use identical recipient, contract and units', async t => {
  let current = account, simulation, transfer, result = toHex(1, { size: 32 });
  fixtures(t, { ethereum: { request({ method, params }) {
    if (method === 'eth_accounts') return [current];
    if (method === 'eth_chainId') return '0x1';
    if (method === 'eth_sendTransaction') { transfer = params[0]; return txid; }
    assert.fail(method);
  } } });
  const client = getPublicClient('ethereum');
  for (const [method, value] of Object.entries({
    getChainId: 1, getBalance: 10n ** 18n, estimateGas: 60000n, getGasPrice: 1000000000n,
  })) t.mock.method(client, method, async () => value);
  t.mock.method(client, 'readContract', async ({ functionName }) => functionName === 'decimals' ? 6 : 1234000001n);
  t.mock.method(client, 'call', async request => { simulation = request; return { data: result }; });
  const asset = getAssetById(order.fromId);
  const prepare = () => prepareEvmDeposit({ order, asset, account });
  const ticket = review(await prepare());
  assert.equal(ticket.fee, '0.00006 ETH');
  assert.equal(transfer, undefined);
  current = order.toAddress;
  await assert.rejects(submitPayment(order, ticket), /account/);
  assert.equal(paymentState(order.orderId), null);
  current = account;
  await assert.rejects(submitPayment(order, ticket), /Review/);
  result = toHex(0, { size: 32 });
  await assert.rejects(prepare(), /simulate/);
  result = undefined;
  await assert.rejects(prepare(), /simulate/);
  result = toHex(1, { size: 32 });
  assert.equal(await submitPayment(order, review(await prepare())), txid);
  assert.equal(transfer.to, asset.address);
  assert.equal(transfer.data, simulation.data);
  assert.equal(transfer.value, '0x0');
  const decoded = decodeFunctionData({ abi: erc20Abi, data: transfer.data });
  assert.equal(decoded.functionName, 'transfer');
  assert.deepEqual(decoded.args, [order.depositAddress, 1234000001n]);
  assert.equal(paymentState(order.orderId), txid);
  await assert.rejects(submitPayment(order, ticket));
});

const payer = new PublicKey(new Uint8Array(32).fill(1));
const recipient = new PublicKey(new Uint8Array(32).fill(3));
const solana = { ...order, fromId: 'solana.sol', amountIn: '0.000000001', depositAddress: recipient.toBase58() };

function privyFixture() {
  const primary = { type: 'wallet', walletClientType: 'privy', userCanSign: true, imported: false, walletIndex: 0 };
  const user = { id: 'user', linkedAccounts: [
    { ...primary, id: 'evm', chainType: 'ethereum', address: account },
    { ...primary, id: 'solana', chainType: 'solana', address: payer.toBase58() },
  ] };
  const calls = [];
  const provider = { request({ method, params }) {
    if (method === 'eth_accounts') return [account];
    if (method === 'eth_chainId') return '0x1';
    assert.equal(method, 'eth_sendTransaction');
    assert.equal(paymentState(order.orderId), 'pending');
    calls.push(params[0]);
    return txid;
  } };
  const evm = { walletClientType: 'privy', connectorType: 'embedded', address: account, getEthereumProvider: async () => ({ ...provider }) };
  const sol = { address: payer.toBase58(), standardWallet: { isPrivyWallet: true } };
  const accounts = embeddedAccounts(user, [evm], [sol]);
  return { user, accounts, evm, sol, provider, calls };
}

test('Privy needs both authenticated primary wallets; injected, imported and secondary addresses cannot stand in', () => {
  const { user, evm, sol, accounts } = privyFixture();
  assert.equal(accounts.userId, user.id);
  assert.equal(embeddedAccounts(user, [{ ...evm, connectorType: 'injected' }], [sol]), null);
  assert.equal(embeddedAccounts(user, [evm], [{ ...sol, standardWallet: {} }]), null);
  assert.equal(embeddedAccounts(user, [{ ...evm, imported: true }], [sol]), null);
  assert.equal(embeddedAccounts(user, [{ ...evm, walletIndex: 1 }], [sol]), null);
  user.linkedAccounts[1].userCanSign = false;
  assert.equal(embeddedAccounts(user, [evm], [sol]), null);
  user.linkedAccounts[1].userCanSign = true;
  user.linkedAccounts[1].walletIndex = 1;
  assert.equal(embeddedAccounts(user, [evm], [sol]), null);
});

test('a changed Privy wallet ID during a transfer cannot complete the payment even at the same address', async t => {
  fixtures(t);
  const { user, accounts, evm, sol } = privyFixture();
  const current = () => embeddedAccounts(user, [evm], [sol]);
  const { evm: wallet } = await connectEmbedded(accounts, { id: 1 }, current);
  const rpc = getPublicClient('ethereum');
  for (const [name, result] of Object.entries({
    getChainId: 1, getBalance: 10n ** 18n, estimateGas: 21000n, getGasPrice: 1000000000n, call: {},
  })) t.mock.method(rpc, name, async () => result);
  const item = { ...order, fromId: 'ethereum.eth', amountIn: '0.05' };
  const preview = await prepareEvmDeposit({
    asset: getAssetById(item.fromId), order: item, account, expectedProvider: wallet.provider, privy: wallet.privy,
  });
  const request = wallet.provider.request;
  wallet.provider.request = args => {
    if (args.method === 'eth_sendTransaction') user.linkedAccounts[1].id = 'replacement';
    return request(args);
  };
  await assert.rejects(submitPayment(item, review(preview, item)), /session changed/);
  assert.equal(paymentState(item.orderId), 'pending');
});

test('Privy EVM verifies the original session and provider before the single reviewed transaction', async t => {
  fixtures(t, { get ethereum() { assert.fail('Do not inspect injected wallets'); } });
  const { accounts, evm, calls } = privyFixture();
  let live = accounts;
  const { evm: wallet } = await connectEmbedded(accounts, { id: 1 }, () => live);
  const rpc = getPublicClient('ethereum');
  for (const [name, result] of Object.entries({
    getChainId: 1, getBalance: 10n ** 18n, estimateGas: 21000n, getGasPrice: 1000000000n, call: {},
  })) t.mock.method(rpc, name, async () => result);
  const item = { ...order, fromId: 'ethereum.eth', amountIn: '0.000000000000000001' };
  const prepare = async () => review(await prepareEvmDeposit({
    asset: getAssetById(item.fromId), order: item, account, expectedProvider: wallet.provider, privy: wallet.privy,
  }), item);
  const signedOut = await prepare();
  live = { ...accounts, userId: 'other' };
  await assert.rejects(submitPayment(item, signedOut), /session changed/);
  live = accounts;
  const replaced = await prepare();
  live = { ...accounts, evm: { ...evm } };
  await assert.rejects(submitPayment(item, replaced), /session changed/);
  live = accounts;
  const changed = await prepare();
  const request = wallet.provider.request;
  wallet.provider.request = args => args.method === 'eth_chainId' ? '0x2105' : request(args);
  await assert.rejects(submitPayment(item, changed), /switch/);
  wallet.provider.request = request;
  const ticket = await prepare();
  assert.equal(calls.length, 0);
  assert.equal(await submitPayment(item, ticket), txid);
  assert.deepEqual(calls, [{ from: account, to: order.depositAddress, value: '0x1', chainId: '0x1' }]);
  await assert.rejects(submitPayment(item, ticket));
  assert.equal(calls.length, 1);
});

test('Privy Solana only signs the reviewed bytes and drops a late response after logout', async t => {
  const { broadcast } = solanaFixtures(t);
  const { accounts } = privyFixture();
  let current = accounts;
  const { solana: wallet } = await connectEmbedded(accounts, { id: 1 }, () => current, async input => {
    assert.equal(input.wallet, accounts.sol);
    assert.equal(input.chain, 'solana:mainnet');
    assert.equal(paymentState(solana.orderId), 'pending');
    const tx = Transaction.from(input.transaction);
    const instruction = SystemInstruction.decodeTransfer(tx.instructions[0]);
    assert.equal(instruction.lamports, 1n);
    assert.ok(instruction.toPubkey.equals(recipient));
    current = null;
    return { signedTransaction: input.transaction };
  });
  const preview = await prepareSolanaDeposit({ ...solana, account: payer.toBase58(), asset: getAssetById('solana.sol'),
    expectedProvider: wallet.provider, privy: wallet.privy });
  await assert.rejects(submitPayment(solana, review(preview, solana)), /session changed/);
  assert.equal(paymentState(solana.orderId), 'pending');
  assert.equal(broadcast.mock.callCount(), 0);
});

function solanaFixtures(t) {
  const provider = {
    publicKey: payer, connect() { assert.fail('Must already be connected'); },
    signTransaction() { throw Object.assign(new Error('Declined'), { code: 4001 }); },
  };
  fixtures(t, { solana: provider });
  const network = t.mock.method(rpc, 'getGenesisHash', async () => '5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d');
  t.mock.method(rpc, 'getLatestBlockhash', async () => ({ blockhash: '11111111111111111111111111111111' }));
  t.mock.method(rpc, 'getFeeForMessage', async () => ({ value: 5000 }));
  t.mock.method(rpc, 'getBalance', async () => 1000000000);
  const simulation = t.mock.method(rpc, 'simulateTransaction', async () => ({
    value: { err: null, accounts: [{ owner: PublicKey.default.toBase58(), lamports: 1000000000 - 5000 - 1 }] },
  }));
  const broadcast = t.mock.method(rpc, 'sendRawTransaction', () => assert.fail('No broadcasts in tests'));
  const prepare = item => prepareSolanaDeposit({ ...item, asset: getAssetById(item.fromId), account: payer.toBase58() });
  return { network, simulation, broadcast, prepare };
}

test('SOL preflight checks the cluster, exact lamports and simulated payer debit without a signature', async t => {
  const { network, simulation, prepare, broadcast } = solanaFixtures(t);
  network.mock.mockImplementationOnce(async () => 'not-mainnet');
  await assert.rejects(prepare(solana), /mainnet/);
  await prepare(solana);
  const message = simulation.mock.calls[0].arguments[0].message;
  const transfer = SystemInstruction.decodeTransfer(Transaction.populate(message).instructions[0]);
  assert.equal(transfer.lamports, 1n);
  assert.ok(transfer.toPubkey.equals(recipient));
  await assert.rejects(prepare({ ...solana, amountIn: '0.000000002' }), /simulated/);
  assert.equal(broadcast.mock.callCount(), 0);
});

test('SPL creates the missing destination ATA and transfers in one message; refusal never broadcasts', async t => {
  const { simulation, prepare, broadcast } = solanaFixtures(t);
  const item = { ...solana, fromId: 'solana.usdc', amountIn: '1.000001' };
  const mint = new PublicKey(getAssetById(item.fromId).address);
  const mintData = Buffer.alloc(MintLayout.span);
  MintLayout.encode({
    mintAuthorityOption: 0, mintAuthority: PublicKey.default, supply: 2000000n,
    decimals: 6, isInitialized: true, freezeAuthorityOption: 0, freezeAuthority: PublicKey.default,
  }, mintData);
  t.mock.method(rpc, 'getAccountInfo', async key => {
    assert.ok(key.equals(mint));
    return { owner: TOKEN_PROGRAM_ID, data: mintData };
  });
  function token(owner, amount, state = AccountState.Initialized) {
    const data = Buffer.alloc(AccountLayout.span);
    AccountLayout.encode({
      mint, owner, amount, state, delegateOption: 0, delegate: PublicKey.default, isNativeOption: 0, isNative: 0n,
      delegatedAmount: 0n, closeAuthorityOption: 0, closeAuthority: PublicKey.default,
    }, data);
    return data;
  }
  const data = token(payer, 1000001n);
  t.mock.method(rpc, 'getMultipleAccountsInfo', async () => [{ owner: TOKEN_PROGRAM_ID, data }, null]);
  t.mock.method(rpc, 'getMinimumBalanceForRentExemption', async size => {
    assert.equal(size, AccountLayout.span);
    return 2039280;
  });
  let received = token(recipient, 1000001n);
  const simulated = (bytes, lamports) => ({
    owner: TOKEN_PROGRAM_ID.toBase58(), data: [bytes.toString('base64'), 'base64'], lamports,
  });
  simulation.mock.mockImplementation(async () => ({ value: { err: null, accounts: [
    { owner: PublicKey.default.toBase58(), lamports: 1000000000 - 5000 - 2039280 },
    simulated(token(payer, 0n), 2039280), simulated(received, 2039280),
  ] } }));
  const ticket = review(await prepare(item), item);
  assert.equal(ticket.rent, '0.00203928 SOL');
  const tx = Transaction.populate(simulation.mock.calls[0].arguments[0].message);
  assert.equal(tx.instructions.length, 2);
  assert.ok(tx.instructions[0].programId.equals(ASSOCIATED_TOKEN_PROGRAM_ID));
  assert.deepEqual([...tx.instructions[0].data], [1]);
  const transfer = decodeTransferCheckedInstruction(tx.instructions[1]);
  assert.equal(transfer.data.decimals, 6);
  assert.equal(transfer.data.amount, 1000001n);
  assert.ok(transfer.keys.source.pubkey.equals(getAssociatedTokenAddressSync(mint, payer)));
  assert.ok(transfer.keys.destination.pubkey.equals(getAssociatedTokenAddressSync(mint, recipient)));
  assert.deepEqual(simulation.mock.calls[0].arguments[1].accounts.addresses,
    [payer, transfer.keys.source.pubkey, transfer.keys.destination.pubkey].map(key => key.toBase58()));
  await assert.rejects(submitPayment(item, ticket), /declined/);
  assert.equal(paymentState(item.orderId), 'pending');
  await assert.rejects(chooseExternal(item));
  await assert.rejects(submitPayment(item, { ...ticket }), /not available/);
  await confirmUnsent(item, 'pending', async () => item);
  await assert.rejects(submitPayment(item, ticket), /Review/);
  for (received of [token(payer, 1000001n), token(recipient, 1000000n), token(recipient, 1000001n, AccountState.Frozen)]) {
    await assert.rejects(prepare(item), /account|transfer/);
  }
  mintData[44] = 8;
  await assert.rejects(prepare(item), /decimals/);
  assert.equal(paymentState(item.orderId), null);
  assert.equal(broadcast.mock.callCount(), 0);
});
