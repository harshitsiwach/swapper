import assert from 'node:assert/strict';
import test from 'node:test';
import { STORAGE_KEYS } from './store.js';
import { browserEvmWallets, connectEvm, silentEvmWallet } from './wallets/evm.js';
import { browserSolanaWallets, connectSolana, getSolanaProvider, silentSolanaWallet } from './wallets/solana-provider.js';

function browser(t) {
  const values = new Map();
  globalThis.window = Object.assign(new EventTarget(), { localStorage: {
    getItem: key => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
  } });
  t.after(() => { delete globalThis.window; });
  return (key, mode) => values.set(key, JSON.stringify(mode));
}

test('Solana aliases do not pick a second wallet or sign; only the selected provider can restore', async t => {
  const remember = browser(t);
  const address = '4vJ9JU1bJJE96FWSJKvHsmmFADCg4gpZQff4P3bkLKi';
  const calls = [];
  const selected = {
    publicKey: { toBase58: () => address },
    connect(options) { calls.push(options); return { publicKey: this.publicKey }; },
    signTransaction() { assert.fail('Connection is not a signature request'); },
  };
  window.phantom = { solana: { ...selected, connect() { assert.fail('Wrong wallet'); } } };
  window.solana = window.phantom.solana;
  window.backpack = selected;
  assert.deepEqual(browserSolanaWallets().map(w => w.name), ['Phantom', 'Backpack']);
  remember(STORAGE_KEYS.solanaConnection, 'solana');
  assert.equal(await silentSolanaWallet(), null);
  const choice = browserSolanaWallets()[1];
  assert.equal((await connectSolana(choice.id, choice.provider)).address, address);
  remember(STORAGE_KEYS.solanaConnection, choice.id);
  assert.equal((await silentSolanaWallet()).provider, selected);
  assert.equal(getSolanaProvider(), selected);
  assert.deepEqual(calls, [undefined, { onlyIfTrusted: true }]);
  delete window.backpack;
  assert.equal(getSolanaProvider(), null);
  assert.equal(await silentSolanaWallet(), null);
  await assert.rejects(connectSolana(choice.id, selected));
});

test('a Solana extension cannot replace the selected wallet or change the account during a prompt', async t => {
  browser(t);
  const key = { toBase58: () => '4vJ9JU1bJJE96FWSJKvHsmmFADCg4gpZQff4P3bkLKi' };
  const wallet = { publicKey: key, signTransaction() { assert.fail(); }, connect() {
    window.solflare = { ...wallet };
    return { publicKey: key };
  } };
  window.solflare = wallet;
  await assert.rejects(connectSolana('solana:solflare', wallet), /verify/);
  await assert.rejects(connectSolana('solana:solflare', wallet), /unavailable/);
  window.solflare.connect = () => ({ publicKey: { toBase58: () => '9NvE68JVWHHHGLp5NNELtM5fiBw6SXHrzqQJjUqaykC1' } });
  await assert.rejects(connectSolana('solana:solflare', window.solflare), /verify/);
});

test('a duplicate extension identity cannot restore or redirect a connection to the default wallet', async t => {
  const remember = browser(t);
  const provider = { request() { assert.fail('No provider should be contacted'); } };
  window.ethereum = provider;
  window.addEventListener('eip6963:requestProvider', () => {
    for (const uuid of ['one', 'two']) window.dispatchEvent(new CustomEvent('eip6963:announceProvider', {
      detail: { info: { uuid, name: 'Example', rdns: 'test.example' }, provider: { ...provider } },
    }));
  });
  assert.deepEqual(browserEvmWallets(), []);
  remember(STORAGE_KEYS.evmConnection, 'injected:test.example');
  assert.equal(await silentEvmWallet(), null);
  await assert.rejects(connectEvm('ethereum', 'injected:test.example'), /No EVM/);
});
