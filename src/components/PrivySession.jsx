import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { PrivyProvider, useCreateWallet, useLogin, usePrivy, useSignTypedData, useWallets } from '@privy-io/react-auth';
import {
  useCreateWallet as useCreateSolanaWallet, useSignTransaction, useWallets as useSolanaWallets,
} from '@privy-io/react-auth/solana';
import { createSolanaRpc, createSolanaRpcSubscriptions } from '@solana/kit';
import { EVM_CHAINS } from '../lib/chains.js';
import { connectEmbedded, embeddedAccounts, privyAppId, privyClientId } from '../lib/wallets/privy.js';
import { useAppearance } from './Appearance.jsx';

const rpc = import.meta.env.VITE_SOLANA_RPC_URL || 'https://api.mainnet-beta.solana.com';
const config = {
  loginMethods: ['email'],
  appearance: { walletChainType: 'ethereum-and-solana', landingHeader: 'Sign in to Swapper' },
  supportedChains: Object.values(EVM_CHAINS),
  externalWallets: { disableAllExternalWallets: true, walletConnect: { enabled: false } },
  embeddedWallets: {
    ethereum: { createOnLogin: 'all-users' },
    solana: { createOnLogin: 'all-users' },
    showWalletUIs: true,
  },
  solana: { rpcs: { 'solana:mainnet': {
    rpc: createSolanaRpc(rpc),
    rpcSubscriptions: createSolanaRpcSubscriptions(rpc.replace(/^http/, 'ws')),
  } } },
};

function Session({ request, onReady, onEnd }) {
  const { ready, authenticated, user, logout } = usePrivy();
  const ethereum = useWallets();
  const solana = useSolanaWallets();
  const { createWallet } = useCreateWallet();
  const { createWallet: createSolana } = useCreateSolanaWallet();
  const { signTransaction } = useSignTransaction();
  const { signTypedData } = useSignTypedData();
  const [loggingIn, setLoggingIn] = useState(false);
  const { login } = useLogin({
    onComplete: () => setLoggingIn(false),
    onError: () => onEnd('Privy sign-in did not finish. Try again or choose another wallet.'),
  });
  const started = useRef(false);
  const opening = useRef(false);
  const live = useRef(null);
  const owner = useRef(null);
  const connected = useRef(null);
  const completedSetup = useRef(false);

  // Invalidate the signing capability before the next click, not just the visible address.
  useLayoutEffect(() => {
    owner.current = ready && authenticated ? user?.id : null;
    live.current = ready && authenticated && ethereum.ready && solana.ready ?
      embeddedAccounts(user, ethereum.wallets, solana.wallets) : null;
    try { connected.current?.evm.privy.check(); }
    catch { onEnd('Privy accounts changed. Connect again before reviewing a deposit.'); }
    return () => { live.current = null; owner.current = null; };
  });

  useEffect(() => {
    if (!ready || loggingIn || opening.current) return;
    if (!authenticated) {
      if (started.current || !request.login) {
        onEnd('Your Privy session ended. Sign in again to use your wallets.');
        return;
      }
      started.current = true;
      setLoggingIn(true);
      login();
      return;
    }
    if (!user || !ethereum.ready || !solana.ready) return;
    const accounts = live.current;
    if (!accounts) {
      // A user may have left another device midway through first-time setup.
      // Never provision a wallet during a passive restore or a network change.
      if (request.login && !started.current && !completedSetup.current) {
        completedSetup.current = true;
        const missing = type => !user.linkedAccounts.some(a => a.type === 'wallet' &&
          a.chainType === type && ['privy', 'privy-v2'].includes(a.walletClientType));
        (async () => {
          if (missing('ethereum')) await createWallet({ createAdditional: false });
          if (owner.current === user.id && missing('solana')) await createSolana({ createAdditional: false });
        })().catch(() => onEnd('Privy could not finish wallet setup. Check your connection and try again.'));
      }
      return;
    }
    opening.current = true;
    connectEmbedded(accounts, request.chain, () => live.current, signTransaction, signTypedData)
      .then(pair => {
        pair.evm.privy.check();
        connected.current = pair;
        onReady({ ...pair, logout });
      })
      .catch(() => onEnd('Could not verify both Privy wallets on this network. Reconnect and try again.'));
  });
  return null;
}

export default function PrivySession(props) {
  const { theme } = useAppearance();
  const themed = useMemo(() => ({ ...config, appearance: { ...config.appearance, theme } }), [theme]);
  return <PrivyProvider appId={privyAppId} clientId={privyClientId} config={themed}>
    <Session key={props.request.chain.id} {...props} />
  </PrivyProvider>;
}
