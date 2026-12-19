import {
  createWalletClient, custom, encodeFunctionData, formatUnits, erc20Abi, getAddress, toHex,
} from 'viem';
import { getEvmChain, getPublicClient, EVM_CHAINS } from '../chains.js';
import { depositModeFor, isNativeAsset, sameAssetId } from '../assets.js';
import { decimalToBaseUnits } from '../amount.js';
import { withTimeout } from '../payment.js';
import { canReadAccount, readPermissions, requestDepositAccess } from './access.js';

export function getInjectedProvider() {
  if (typeof window === 'undefined') return null;
  return window.ethereum ?? null;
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
let wcChangeCallback = null;

export function walletConnectConfigured() {
  return Boolean(WC_PROJECT_ID);
}

export function onWalletProviderChanged(callback) {
  wcChangeCallback = callback;
  const injected = getInjectedProvider();
  const events = ['accountsChanged', 'chainChanged', 'disconnect'];
  for (const event of events) injected?.on?.(event, callback);
  return () => {
    wcChangeCallback = null;
    for (const event of events) injected?.removeListener?.(event, callback);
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
        qrModalOptions: { themeMode: 'light' },
        metadata: {
          name: 'Swapper',
          description: 'Swap anything. Anywhere.',
          url: window.location.origin,
          icons: [`${window.location.origin}/icons/icon-192.png`],
        },
      });
      for (const event of ['accountsChanged', 'chainChanged', 'disconnect']) {
        wcProvider.on(event, () => wcChangeCallback?.());
      }
      return wcProvider;
    })().catch((err) => {
      wcProviderPromise = null;
      throw err;
    });
  }
  return wcProviderPromise;
}

export const NO_WALLET_MESSAGE =
  'No EVM wallet reachable on this device. On iPhone there is no injected wallet (mobile Safari), so use WalletConnect: create a free project at https://cloud.walletconnect.com, put its Project ID in .env.local as VITE_WALLETCONNECT_PROJECT_ID, then restart/refresh. Or send the deposit guided-style from your wallet app and attach the transaction hash.';

async function activeEvmProvider() {
  const injected = getInjectedProvider();
  if (injected) return injected;
  return getWalletConnectProvider();
}

function walletClientFor(chain, provider) {
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  return createWalletClient({ chain, transport: custom(provider, { retryCount: 0 }) });
}

async function ensureChain(walletClient, chain) {
  if (await walletClient.getChainId() === chain.id) return;
  try {
    await walletClient.switchChain({ id: chain.id });
  } catch (error) {
    if (error.code !== 4902 && error.cause?.code !== 4902) throw error;
    await walletClient.addChain({ chain });
    await walletClient.switchChain({ id: chain.id });
  }
  if (await walletClient.getChainId() !== chain.id) throw new Error(`Switch your wallet to ${chain.name}.`);
}

// Selecting an account does not authorize a transaction.
export async function connectEvm(riftChain) {
  const chain = getEvmChain(riftChain);
  if (!chain) throw new Error(`Swapper doesn't know the EVM chain "${riftChain}" yet.`);
  const provider = await activeEvmProvider();
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  const walletClient = walletClientFor(chain, provider);
  if (provider === wcProvider) {
    if (!provider.session) await provider.connect({ chains: [chain.id] });
  } else {
    await walletClient.requestAddresses();
  }
  await ensureChain(walletClient, chain);
  const selected = await silentEvmWallet();
  if (selected?.chainId !== chain.id) throw new Error(`Select an approved account on ${chain.name}.`);
  return selected;
}

export async function silentEvmWallet() {
  try {
    const provider = await activeEvmProvider();
    if (!provider || (provider === wcProvider && !provider.session)) return null;
    const [account] = await provider.request({ method: 'eth_accounts' });
    if (!account) return null;
    const address = getAddress(account);
    const chainId = normalizeChainId(await provider.request({ method: 'eth_chainId' }));
    const walletConnect = provider === wcProvider;
    if (!chainId || (walletConnect && !canReadAccount(provider, address, chainId))) return null;
    return { address, chainId, walletConnect };
  } catch {
    return null;
  }
}

export async function allowEvmDeposit(asset, account, order, signal) {
  const { tx } = await withTimeout(depositTransfer(asset, account, order), 15000);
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
export async function prepareEvmDeposit({ asset, account, order, access }) {
  const { chain, units, transfer, tx } = await depositTransfer(asset, account, order);
  const { from } = tx;
  const client = getPublicClient(asset.chain);
  const provider = await activeEvmProvider();
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  const checkWallet = async () => {
    const [accounts, chainId] = await Promise.all([
      provider.request({ method: 'eth_accounts' }), provider.request({ method: 'eth_chainId' }),
    ]);
    if (provider !== await activeEvmProvider() || !accounts?.[0] || getAddress(accounts[0]) !== from ||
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
      // Never use the restored/read provider to dispatch a WalletConnect transfer.
      return askWallet(() => access ? access.send(order, tx) :
        provider.request({ method: 'eth_sendTransaction', params: [tx] }));
    },
  };
}
