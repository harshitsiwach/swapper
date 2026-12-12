import {
  createWalletClient, custom, parseUnits, formatUnits, erc20Abi, getAddress,
} from 'viem';
import { getEvmChain, getPublicClient, explorerTxUrl, EVM_CHAINS } from '../chains.js';
import { isNativeAsset } from '../assets.js';
import { decimalToBaseUnits } from '../amount.js';

export function getInjectedProvider() {
  if (typeof window === 'undefined') return null;
  return window.ethereum ?? null;
}

export function hasInjectedWallet() {
  return Boolean(getInjectedProvider());
}

/* ---------- WalletConnect (mobile / no injected wallet) ----------
   On iPhone there is no window.ethereum in Safari or a Capacitor webview,
   so EVM deposits go through WalletConnect: the user picks/pairs a wallet
   (MetaMask, Rabby, Rainbow…) and signs on their phone.
   Requires VITE_WALLETCONNECT_PROJECT_ID (free at cloud.walletconnect.com).
   The provider is imported dynamically so desktop users don't pay for it. */
const WC_PROJECT_ID = import.meta.env.VITE_WALLETCONNECT_PROJECT_ID ?? '';
let wcProvider = null;
let wcProviderPromise = null;
let wcChangeCallback = null;

export function walletConnectConfigured() {
  return Boolean(WC_PROJECT_ID);
}

export function onWalletProviderChanged(callback) {
  wcChangeCallback = callback;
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
  if (typeof value === 'number') return value;
  if (typeof value === 'string') return parseInt(value, 16) || parseInt(value, 10);
  return null;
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
      wcProvider.on?.('accountsChanged', (accounts) => {
        wcChangeCallback?.(accounts?.[0] ?? null, wcProvider?.chainId ?? null);
      });
      wcProvider.on?.('chainChanged', (chainId) => {
        wcChangeCallback?.(wcProvider?.accounts?.[0] ?? null, normalizeChainId(chainId));
      });
      wcProvider.on?.('disconnect', () => wcChangeCallback?.(null, null));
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
  return createWalletClient({ chain, transport: custom(provider) });
}

async function ensureChain(walletClient, chain, address) {
  try {
    await walletClient.switchChain({ id: chain.id });
  } catch {
    // Chain not added to the wallet yet — add it, then switch.
    await walletClient.addChain({ chain });
    await walletClient.switchChain({ id: chain.id });
  }
  return address;
}

/**
 * Connect the injected EVM wallet and switch it to the Rift source chain.
 * Returns { address, chainId }.
 */
export async function connectEvm(riftChain) {
  const chain = getEvmChain(riftChain);
  if (!chain) throw new Error(`Swapper doesn't know the EVM chain "${riftChain}" yet.`);
  const provider = await activeEvmProvider();
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  const isWalletConnect = provider !== getInjectedProvider();
  if (isWalletConnect && !provider.accounts?.length) {
    // Opens the WalletConnect modal (QR on desktop, wallet deep links on mobile).
    await provider.connect({ chains: [chain.id] });
  }
  const walletClient = walletClientFor(chain, provider);
  const [address] = provider.accounts?.length
    ? [provider.accounts[0]]
    : await walletClient.requestAddresses();
  if (!address) throw new Error('Wallet returned no account.');
  await ensureChain(walletClient, chain, address);
  return { address: getAddress(address), chainId: chain.id };
}

export async function silentEvmAddress() {
  const injected = getInjectedProvider();
  if (injected?.request) {
    try {
      const accounts = await injected.request({ method: 'eth_accounts' });
      if (accounts?.[0]) return getAddress(accounts[0]);
    } catch {
      return null;
    }
    return null;
  }
  // No injection (e.g. iPhone): restore a previous WalletConnect session if any.
  if (!WC_PROJECT_ID) return null;
  try {
    const provider = await getWalletConnectProvider();
    return provider?.accounts?.[0] ? getAddress(provider.accounts[0]) : null;
  } catch {
    return null;
  }
}

export async function resolveEvmDecimals(asset) {
  if (asset.decimals !== null && asset.decimals !== undefined) return asset.decimals;
  if (!asset.address) return null;
  const client = getPublicClient(asset.chain);
  if (!client) return null;
  const decimals = await client.readContract({
    address: asset.address,
    abi: erc20Abi,
    functionName: 'decimals',
  });
  return Number(decimals);
}

/** Formatted balance string for an asset owned by `address` (EVM only). */
export async function fetchEvmBalance(riftChain, address, asset) {
  const client = getPublicClient(riftChain);
  const chain = getEvmChain(riftChain);
  if (!client || !chain || !address) return null;
  const decimals = isNativeAsset(asset) ? 18 : await resolveEvmDecimals(asset);
  if (isNativeAsset(asset) || !asset.address) {
    const balance = await client.getBalance({ address });
    return formatUnits(balance, (asset.decimals ?? 18));
  }
  const balance = await client.readContract({
    address: asset.address,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [address],
  });
  return formatUnits(balance, decimals ?? 18);
}

/**
 * Send an EVM deposit: native transfer or ERC-20 transfer to the order's
 * deposit address. `onStep` receives human progress strings.
 * Returns { hash, explorerUrl, decimals }.
 */
export async function sendEvmDeposit({ asset, depositAddress, amountIn, onStep }) {
  const chain = getEvmChain(asset.chain);
  if (!chain) throw new Error(`Unknown EVM chain "${asset.chain}".`);
  const provider = await activeEvmProvider();
  if (!provider) throw new Error(NO_WALLET_MESSAGE);
  const walletClient = walletClientFor(chain, provider);
  const [account] = provider.accounts?.length
    ? [provider.accounts[0]]
    : await walletClient.requestAddresses();
  if (!account) throw new Error('Wallet returned no account.');
  onStep?.(`Switching your wallet to ${chain.name}…`);
  await ensureChain(walletClient, chain, account);

  const decimals = isNativeAsset(asset)
    ? (asset.decimals ?? 18)
    : await resolveEvmDecimals(asset);
  if (decimals === null || decimals === undefined) {
    throw new Error('Could not determine token decimals on-chain. Try again, or add this token as a custom asset with its decimals.');
  }
  const value = decimalToBaseUnits(amountIn, decimals);

  let hash;
  if (isNativeAsset(asset) || !asset.address) {
    onStep?.('Approve the transfer in your wallet…');
    hash = await walletClient.sendTransaction({
      account, to: depositAddress, value,
    });
  } else {
    onStep?.('Approve the token transfer in your wallet… (no approval step needed — Rift deposit addresses receive plain transfers)');
    hash = await walletClient.writeContract({
      account,
      address: asset.address,
      abi: erc20Abi,
      functionName: 'transfer',
      args: [depositAddress, value],
      chain,
    });
  }

  onStep?.('Waiting for confirmation…');
  const client = getPublicClient(asset.chain);
  if (client) {
    try {
      await client.waitForTransactionReceipt({ hash, timeout: 180_000 });
    } catch {
      // Tx is broadcast; Rift will still see it. Don't fail the flow.
    }
  }
  onStep?.('Deposit broadcast!');
  return { hash, explorerUrl: explorerTxUrl(asset.chain, hash), decimals, fromAddress: account };
}
