import { createStore } from 'mipd';
import {
  createClient, custom, encodeFunctionData, formatUnits, erc20Abi, getAddress, toHex,
} from 'viem';
import { addChain, getChainId, requestAddresses, switchChain } from 'viem/actions';
import { getEvmChain, getPublicClient, EVM_CHAINS } from '../chains.js';
import { depositModeFor, isNativeAsset, sameAssetId } from '../assets.js';
import { decimalToBaseUnits } from '../amount.js';
import { withTimeout } from '../payment.js';
import { canReadAccount, pairReadSession, readPermissions, requestDepositAccess } from './access.js';
import { readJSON, STORAGE_KEYS, writeJSON } from '../store.js';

let extensions;

// EIP-6963 is opt-in here. Neither loading the page nor opening Wallets
// should probe extensions. Names are display text, never URLs or permissions.
export function browserEvmWallets() {
  if (typeof window === 'undefined') return [];
  extensions ??= createStore();
  const choices = new Map();
  for (const { info, provider } of extensions.getProviders()) {
    if (typeof provider?.request !== 'function' || typeof info?.name !== 'string' ||
        typeof info.rdns !== 'string' || info.rdns.length > 253 || !/^[a-z0-9-]+(\.[a-z0-9-]+)+$/i.test(info.rdns)) continue;
    const id = `injected:${info.rdns.toLowerCase()}`;
    // Never silently choose between two providers claiming the same ID.
    if (choices.has(id) && choices.get(id)?.provider !== provider) choices.set(id, null);
    else choices.set(id, { id, name: info.name.trim().slice(0, 48) || info.rdns, provider });
  }
  if (choices.size) return [...choices.values()].filter(Boolean);
  const provider = getInjectedProvider();
  return provider ? [{ id: 'injected', name: 'Browser wallet', provider }] : [];
}

export function getInjectedProvider(connection = 'injected') {
  if (typeof window === 'undefined') return null;
  if (connection === 'injected') {
    const provider = window.ethereum;
    return typeof provider?.request === 'function' ? provider : null;
  }
  return browserEvmWallets().find(wallet => wallet.id === connection)?.provider ?? null;
}

/* ---------- WalletConnect (mobile / no injected wallet) ----------
   On iPhone there is no window.ethereum in Safari or a Capacitor webview,
   so EVM deposits go through WalletConnect: the user picks/pairs a wallet
   (MetaMask, Rabby, Rainbow…) and signs on their phone.
   Requires VITE_WALLETCONNECT_PROJECT_ID (free at cloud.walletconnect.com).
   The provider is imported dynamically so desktop users don't pay for it. */
const WC_PROJECT_ID = import.meta.env?.VITE_WALLETCONNECT_PROJECT_ID ?? '';
let wcProvider = null;
let wcProviderPromise = null;

export function walletConnectConfigured() {
  return Boolean(WC_PROJECT_ID);
}

export function onWalletProviderChanged(provider, callback) {
  const events = ['accountsChanged', 'chainChanged', 'disconnect'];
  for (const event of events) provider?.on?.(event, callback);
  return () => {
    for (const event of events) provider?.removeListener?.(event, callback);
  };
}

function wcRpcMap() {
  const map = {};
  for (const chain of Object.values(EVM_CHAINS)) {
    const rpc = chain.rpcUrls?.default?.http?.[0];
    if (rpc) map[String(chain.id)] = rpc;
  }
  return map;
}

function normalizeChainId(value) {
  const id = Number(value);
  return Number.isSafeInteger(id) && id > 0 ? id : null;
}

async function getWalletConnectProvider() {
  if (wcProvider) return wcProvider;
  if (!WC_PROJECT_ID) return null;
  if (!wcProviderPromise) {
    wcProviderPromise = (async () => {
      const { EthereumProvider } = await import('@walletconnect/ethereum-provider');
      const chains = Object.values(EVM_CHAINS).map((c) => c.id);
      wcProvider = await EthereumProvider.init({
        projectId: WC_PROJECT_ID,
        ...readPermissions,
        chains: [chains[0]],
        optionalChains: chains,
        rpcMap: wcRpcMap(),
        showQrModal: true,
        qrModalOptions: { themeMode: document.documentElement.dataset.theme },
        metadata: {
          name: 'Swapper',
          description: 'Swap anything. Anywhere.',
          url: window.location.origin,
          icons: [`${window.location.origin}/icons/icon-192.png`],
        },
      });
      return wcProvider;
    })().catch((err) => {
      wcProviderPromise = null;
      throw err;
    });
  }
  return wcProviderPromise;
}

export const NO_WALLET_MESSAGE = 'No EVM wallet found in this browser. Open Wallets and choose another connection.';

async function activeEvmProvider() {
  const previous = readJSON(STORAGE_KEYS.evmConnection);
  if (previous === 'off' || previous === 'walletconnect') return null;
  if (typeof previous === 'string' && previous.startsWith('walletconnect:')) {
    const provider = await getWalletConnectProvider();
    return provider?.session && previous === `walletconnect:${provider.session.topic}` ? provider : null;
  }
  return getInjectedProvider(previous);
}

export async function disconnectEvm(wallet) {
  // Injected wallets control site permissions. Stop local restoration even
  // when a wallet does not support revoking permissions from a website.
  writeJSON(STORAGE_KEYS.evmConnection, 'off');
  if (wallet?.walletConnect && wcProvider?.session) await wcProvider.disconnect();
}

async function ensureChain(walletClient, chain, signal) {
  if (await getChainId(walletClient) === chain.id) return;
  signal?.throwIfAborted();
  try {
    await switchChain(walletClient, { id: chain.id });
  } catch (error) {
    if (error.code !== 4902 && error.cause?.code !== 4902) throw error;
    signal?.throwIfAborted();
    await addChain(walletClient, { chain });
    signal?.throwIfAborted();
    await switchChain(walletClient, { id: chain.id });
  }
  if (await getChainId(walletClient) !== chain.id) throw new Error(`Switch your wallet to ${chain.name}.`);
}

// Selecting an account does not authorize a transaction.
export async function connectEvm(riftChain, connection, expectedProvider, signal) {
  const chain = getEvmChain(riftChain);
  if (!chain) throw new Error(`Swapper doesn't know the EVM chain "${riftChain}" yet.`);
  const useRelay = connection === 'walletconnect' || (!connection && !getInjectedProvider());
  const provider = useRelay ? await getWalletConnectProvider() : getInjectedProvider(connection);
  if (useRelay) provider.modal?.setThemeMode?.(document.documentElement.dataset.theme);
  signal?.throwIfAborted();
  if (!provider || (expectedProvider && provider !== expectedProvider)) throw new Error(NO_WALLET_MESSAGE);
  let requested;
  if (provider === wcProvider) {
    if (provider.session && (readJSON(STORAGE_KEYS.evmConnection) !== `walletconnect:${provider.session.topic}` ||
        !canReadAccount(provider, provider.accounts?.[0], chain.id))) {
      await provider.disconnect();
    }
    const topic = provider.session?.topic ?? await pairReadSession(provider, chain.id, signal);
    connection = `walletconnect:${topic}`;
  } else {
    const walletClient = createClient({ chain, transport: custom(provider, { retryCount: 0 }) });
    [requested] = await requestAddresses(walletClient);
    signal?.throwIfAborted();
    if (!requested || provider !== getInjectedProvider(connection)) throw new Error(NO_WALLET_MESSAGE);
    await ensureChain(walletClient, chain, signal);
  }
  signal?.throwIfAborted();
  const selected = await readAccount(provider, connection);
  signal?.throwIfAborted();
  if (!selected) {
    if (provider === wcProvider && provider.session) await provider.disconnect();
    throw new Error(`No read-only account was approved. Reconnect on ${chain.name}.`);
  }
  if (selected.chainId !== chain.id || (requested && getAddress(requested) !== selected.address)) {
    throw new Error(`Select an approved account on ${chain.name}.`);
  }
  return selected;
}

export async function silentEvmWallet() {
  // An injected extension alone is not consent to read an account or its balances.
  const previous = readJSON(STORAGE_KEYS.evmConnection);
  if (previous !== 'injected' && !(typeof previous === 'string' &&
      (previous.startsWith('injected:') || previous.startsWith('walletconnect:')))) return null;
  try {
    return await readAccount(await activeEvmProvider(), previous);
  } catch { return null; }
}

async function readAccount(provider, connection) {
  try {
    if (!provider || (provider === wcProvider && !provider.session)) return null;
    const [account] = await provider.request({ method: 'eth_accounts' });
    if (!account) return null;
    const address = getAddress(account);
    const chainId = normalizeChainId(await provider.request({ method: 'eth_chainId' }));
    const walletConnect = provider === wcProvider;
    if (!chainId || (walletConnect ?
      connection !== `walletconnect:${provider.session?.topic}` || !canReadAccount(provider, address, chainId) :
      provider !== getInjectedProvider(connection))) return null;
    const providerName = connection?.startsWith('injected:') ?
      browserEvmWallets().find(wallet => wallet.id === connection)?.name : undefined;
    return { address, chainId, walletConnect, provider, connection, providerName };
  } catch {
    return null;
  }
}

export async function allowEvmDeposit(asset, account, order, signal) {
  const { tx } = await withTimeout(depositTransfer(asset, account, order), 15000);
  if (!wcProvider || await activeEvmProvider() !== wcProvider) throw new Error('Reconnect WalletConnect before reviewing.');
  return requestDepositAccess(wcProvider, order, tx, signal);
}

export const hasEvmAccess = (access, account, chainId, order) =>
  access?.valid(wcProvider, account, chainId, order) === true;

export async function resolveEvmDecimals(asset) {
  if (isNativeAsset(asset)) return getEvmChain(asset.chain)?.nativeCurrency.decimals ?? null;
  if (!asset.address) return null;
  const client = getPublicClient(asset.chain);
  if (!client) return null;
  const decimals = await client.readContract({
    address: asset.address,
    abi: erc20Abi,
    functionName: 'decimals',
  });
  if (!Number.isInteger(decimals) || decimals < 0 || decimals > 77 || (asset.decimals != null && asset.decimals !== decimals)) {
    throw new Error('The token decimals do not match the contract. Check the asset.');
  }
  return decimals;
}

/** Formatted balance string for an asset owned by `address` (EVM only). */
export async function fetchEvmBalance(riftChain, address, asset) {
  const client = getPublicClient(riftChain);
  const chain = getEvmChain(riftChain);
  if (!client || !chain || !address) return null;
  if (asset.chain !== riftChain || await client.getChainId() !== chain.id) {
    throw new Error('Cannot verify the balance network.');
  }
  const decimals = await resolveEvmDecimals(asset);
  if (isNativeAsset(asset)) {
    const balance = await client.getBalance({ address });
    return formatUnits(balance, decimals);
  }
  if (!asset.address || decimals == null) return null;
  const balance = await client.readContract({
    address: asset.address,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [address],
  });
  return formatUnits(balance, decimals);
}

async function depositTransfer(asset, account, { fromId, depositAddress, amountIn }) {
  const chain = getEvmChain(asset.chain);
  const from = getAddress(account);
  if (!chain || !sameAssetId(asset.id, fromId) || depositModeFor(asset) !== 'evm' || getAddress(depositAddress) === from) {
    throw new Error('Check the deposit address, source network and token contract.');
  }
  const native = isNativeAsset(asset);
  const decimals = await resolveEvmDecimals(asset);
  if (decimals == null) throw new Error('Cannot determine the token decimals.');
  const units = decimalToBaseUnits(amountIn, decimals);
  if (units <= 0n || units >= 1n << 256n) throw new Error('Check the transfer amount.');
  const transfer = native ? { to: depositAddress, value: units } : {
    to: asset.address, value: 0n,
    data: encodeFunctionData({ abi: erc20Abi, functionName: 'transfer', args: [depositAddress, units] }),
  };
  const tx = { from, ...transfer, value: toHex(transfer.value), chainId: toHex(chain.id) };
  return { chain, units, transfer, tx };
}

// No account request, network switch or signature during a deposit preview.
export async function prepareEvmDeposit({ asset, account, order, access, expectedProvider, privy }) {
  const { chain, units, transfer, tx } = await depositTransfer(asset, account, order);
  const { from } = tx;
  const client = getPublicClient(asset.chain);
  const currentProvider = privy ? privy.provider : activeEvmProvider;
  const provider = await currentProvider();
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  if (expectedProvider && provider !== expectedProvider) throw new Error('Your wallet changed. Reconnect before reviewing.');
  const checkWallet = async () => {
    const [accounts, chainId] = await Promise.all([
      provider.request({ method: 'eth_accounts' }), provider.request({ method: 'eth_chainId' }),
    ]);
    if (provider !== await currentProvider() || !accounts?.[0] || getAddress(accounts[0]) !== from ||
        normalizeChainId(chainId) !== chain.id) throw new Error(`Check your wallet account and switch to ${chain.name}.`);
    if (provider === wcProvider ? !hasEvmAccess(access, from, chain.id, order) : access) {
      throw new Error('Deposit permission changed. Review this account and network again.');
    }
  };
  await checkWallet();
  if (await client.getChainId() !== chain.id) {
    throw new Error('Check the deposit address and network before continuing.');
  }

  const [balance, gas, price, simulation] = await Promise.all([
    client.getBalance({ address: from }), client.estimateGas({ account: from, ...transfer }), client.getGasPrice(),
    client.call({ account: from, ...transfer }),
  ]);
  const empty = simulation.data === undefined || simulation.data === '0x';
  if (isNativeAsset(asset)) {
    if (!empty) throw new Error('Cannot simulate the native transfer.');
  } else {
    const available = await client.readContract({ address: asset.address, abi: erc20Abi, functionName: 'balanceOf', args: [from] });
    // Only the registered legacy Ethereum USDT contract has no boolean return.
    if (available < units || (simulation.data !== toHex(1n, { size: 32 }) && !(empty && asset.id === 'ethereum.usdt'))) {
      throw new Error(`Cannot simulate the ${asset.ticker} transfer. Check your token balance.`);
    }
  }
  const fee = gas * price;
  const { symbol, decimals: precision } = chain.nativeCurrency;
  if (fee <= 0n || balance < transfer.value + fee) {
    throw new Error(`Check that you have enough ${symbol} for the transfer and network fee.`);
  }
  return {
    fee: `${formatUnits(fee, precision)} ${symbol}`,
    submit: async askWallet => {
      await withTimeout(checkWallet(), 15000);
      privy?.check();
      // Never use the restored/read provider to dispatch a WalletConnect transfer.
      const hash = await askWallet(() => {
        privy?.check();
        return access ? access.send(order, tx) : provider.request({ method: 'eth_sendTransaction', params: [tx] });
      });
      privy?.check();
      return hash;
    },
  };
}
