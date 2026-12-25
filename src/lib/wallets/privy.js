import { getAddress } from 'viem';
import { isSolanaWalletAddress, isValidDestination } from '../addresses.js';

export const privyAppId = import.meta.env?.VITE_PRIVY_APP_ID?.trim();
export const privyClientId = import.meta.env?.VITE_PRIVY_CLIENT_ID?.trim() || undefined;

// Never pick an injected wallet, imported key or secondary HD account by list order.
function primaryAccount(user, chainType) {
  const matches = user?.linkedAccounts?.filter(account => account.type === 'wallet' &&
    account.chainType === chainType && ['privy', 'privy-v2'].includes(account.walletClientType) &&
    account.imported === false && (account.walletIndex ?? 0) === 0 && account.userCanSign === true);
  return matches?.length === 1 ? matches[0] : null;
}

export function embeddedAccounts(user, ethereum, solana) {
  const ethAccount = primaryAccount(user, 'ethereum');
  const solAccount = primaryAccount(user, 'solana');
  if (!user?.id || !isValidDestination('ethereum', ethAccount?.address) || !isSolanaWalletAddress(solAccount?.address)) return null;
  const evm = ethereum.find(w => w.walletClientType === 'privy' && w.connectorType === 'embedded' &&
    !w.imported && (w.walletIndex ?? 0) === 0 && w.address.toLowerCase() === ethAccount.address.toLowerCase());
  const sol = solana.find(w => w.standardWallet?.isPrivyWallet === true && w.address === solAccount.address);
  // On-device wallets may not have server IDs. Pin them when Privy provides them.
  return evm && sol ? { userId: user.id, evmId: ethAccount.id ?? null, solId: solAccount.id ?? null, evm, sol } : null;
}

export async function connectEmbedded(accounts, chain, current, signTransaction, signTypedData) {
  const { evm, sol } = accounts;
  const address = getAddress(evm.address);
  const solAddress = sol.address;
  const solProvider = sol.standardWallet;
  const check = () => {
    const active = current();
    if (!active || active.userId !== accounts.userId || active.evm !== evm ||
        active.evmId !== accounts.evmId || active.solId !== accounts.solId ||
        active.sol.standardWallet !== solProvider || active.sol.address !== solAddress ||
        getAddress(active.evm.address) !== address) throw new Error('Your Privy session changed. Reconnect your wallets.');
  };
  check();
  // Privy constructs a new EIP-1193 wrapper on each call. Pin and switch
  // the same wrapper that we monitor, recheck and use for this connection.
  const provider = await evm.getEthereumProvider();
  check();
  if (Number(await provider.request({ method: 'eth_chainId' })) !== chain.id) {
    check();
    await provider.request({
      method: 'wallet_switchEthereumChain', params: [{ chainId: '0x' + chain.id.toString(16) }],
    });
  }
  async function verifyEvm() {
    check();
    const [active, network] = await Promise.all([
      provider.request({ method: 'eth_accounts' }), provider.request({ method: 'eth_chainId' }),
    ]);
    check();
    if (getAddress(active[0]) !== address || Number(network) !== chain.id) throw new Error('Privy account changed.');
  }
  await verifyEvm();
  return {
    evm: { address, chainId: chain.id, provider, privy: {
      check, verifyEvm,
      provider() {
        check();
        return provider;
      },
      async signPerps(typed, currentReview) {
        const { domain, primaryType, message } = typed;
        if (domain.name !== 'Exchange' || domain.version !== '1' || domain.chainId !== 1337 ||
            domain.verifyingContract !== '0x0000000000000000000000000000000000000000' ||
            primaryType !== 'Agent' || !['a', 'b'].includes(message.source) ||
            !/^0x[0-9a-f]{64}$/.test(message.connectionId)) throw new Error('Not a HyperCore order review.');
        await verifyEvm();
        currentReview();
        const { signature } = await signTypedData(typed, { address, uiOptions: { showWalletUIs: true } });
        check();
        currentReview();
        return signature;
      },
    } },
    solana: { address: solAddress, providerName: 'Privy', provider: solProvider, privy: {
      check(account, provider) {
        check();
        if (account !== solAddress || provider !== solProvider) throw new Error('Verify your Privy Solana account.');
      },
      async sign(transaction) {
        check();
        const result = await signTransaction({
          wallet: sol, chain: 'solana:mainnet', transaction: new Uint8Array(transaction),
          options: { uiOptions: { showWalletUIs: true } },
        });
        check();
        return result.signedTransaction;
      },
    } },
  };
}
