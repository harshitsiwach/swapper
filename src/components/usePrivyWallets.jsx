import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { getEvmChain } from '../lib/chains.js';
import { withTimeout } from '../lib/payment.js';
import { readJSON, STORAGE_KEYS, writeJSON } from '../lib/store.js';
import { onWalletProviderChanged } from '../lib/wallets/evm.js';
import { privyAppId } from '../lib/wallets/privy.js';

const key = STORAGE_KEYS.privyConnection;

class WalletBoundary extends React.Component {
  state = { failed: false };
  static getDerivedStateFromError() { return { failed: true }; }
  componentDidCatch() { this.props.onEnd('Could not load Privy. Reconnect and try again.'); }
  render() { return this.state.failed ? null : this.props.children; }
}

export function usePrivyWallets(online, revision, setError) {
  const [request, setRequest] = useState(null);
  const [pair, setPair] = useState(null);
  const current = useRef(null);
  const restored = useRef(false);
  const leaving = useRef(false);
  // A failed chunk load can be retried. Switching networks keeps the same provider mounted.
  const Session = useMemo(() => React.lazy(() => import('./PrivySession.jsx')), [!!request]);

  const start = useCallback((network, login, restore = false) => {
    const chain = getEvmChain(network);
    if (!privyAppId || !chain?.id) return;
    revision.current++;
    current.current = { network, chain, login, restore };
    setPair(null);
    setRequest(current.current);
  }, [revision]);

  const end = useCallback(message => {
    if (!request || current.current !== request) return;
    revision.current++;
    current.current = null;
    setRequest(null);
    setPair(null);
    if (readJSON(key) === request.network) writeJSON(key, 'off');
    if (message && !leaving.current) setError(message);
  }, [request, revision, setError]);

  const ready = useCallback(wallets => {
    if (!request || current.current !== request) return;
    revision.current++;
    writeJSON(key, request.network);
    setPair(wallets);
  }, [request, revision]);

  useEffect(() => {
    if (!online || restored.current) return;
    restored.current = true;
    const previous = readJSON(key);
    if (previous && !current.current) start(previous, false, true);
  }, [online, start]);

  useEffect(() => {
    if (!request) return;
    const changed = () => end('Privy wallet changed. Connect again to verify your accounts.');
    const storage = event => {
      if (!event.key || (event.key === key && readJSON(key) !== request.network)) changed();
    };
    const stop = onWalletProviderChanged(pair?.evm.provider, changed);
    const timer = !pair && setTimeout(() => end('Privy timed out. Open Wallets to try again.'), request.login ? 180000 : 25000);
    window.addEventListener('storage', storage);
    return () => {
      stop();
      clearTimeout(timer);
      window.removeEventListener('storage', storage);
    };
  }, [request, pair, end]);

  async function disconnect() {
    if (!pair || leaving.current) return;
    leaving.current = true;
    revision.current++;
    // A reload while the SDK is signing out must not reopen the old session.
    writeJSON(key, 'off');
    setPair(null);
    try { await withTimeout(pair.logout(), 15000); }
    catch { setError('Disconnected locally. Privy could not confirm sign-out. Reconnect and sign out before sharing this device.'); }
    finally { end(); leaving.current = false; }
  }

  return {
    active: !!request, busy: !!request && !pair && !request.restore,
    restoring: !!request?.restore && !pair, pair, start, disconnect,
    cancel: () => end('Stopped checking Privy. You can reconnect from Wallets.'),
    element: request && <WalletBoundary onEnd={end}>
      <React.Suspense fallback={null}>
        <Session request={request} onReady={ready} onEnd={end} />
      </React.Suspense>
    </WalletBoundary>,
  };
}
