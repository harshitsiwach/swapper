import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { motion, AnimatePresence, useReducedMotion } from 'framer-motion';
import confetti from 'canvas-confetti';
import {
  ASSETS, CHAIN_META, getAssetById, parseAssetId, sameAssetId, isNativeAsset, depositModeFor,
} from './lib/assets.js';
import {
  isValidAmountString, formatAmountDisplay, quoteAmount,
  decimalToBaseUnits, baseUnitsToDecimalString, compareDecimalStrings,
} from './lib/amount.js';
import {
  createQuote, createOrder, getOrder, findOrdersByDeposit,
  friendlyError, isTerminalStatus,
} from './lib/rift.js';
import { matchesOrder, matchesQuote, quotedRoute, recoveredOrders, transactionId } from './lib/orders.js';
import { beginDepositLookup, withTimeout } from './lib/payment.js';
import { useOnline } from './lib/pwa.js';
import { currentRoute, isPerpsRoute, workspaceLinks } from './lib/routes.js';
import { useAlerts } from './lib/useAlerts.js';
import { useLocal } from './lib/useLocal.js';
import { LiveMode, stillLive, tradingModeKey, useTradingMode } from './lib/tradingMode.js';
import { customRegistry } from './lib/shortcuts.js';
import { openOrderHistory, readJSON, writeJSON, STORAGE_KEYS } from './lib/store.js';
import { checkReminder } from './lib/brief.js';
import { XP_AWARDS, deliveredXpFor, computeStats, evaluateAchievements } from './lib/game.js';
import { getEvmChain } from './lib/chains.js';
import { destinationHint } from './lib/addresses.js';
import { connectEvm, disconnectEvm, silentEvmWallet, fetchEvmBalance, onWalletProviderChanged, NO_WALLET_MESSAGE } from './lib/wallets/evm.js';
import { connectSolana, silentSolanaWallet, fetchSolanaBalance, NO_SOLANA_WALLET } from './lib/wallets/solana-provider.js';
import { TokenBadge, NetworkBadge } from './components/Icon.jsx';
import { AssetPicker } from './components/AssetPicker.jsx';
import { QuoteCard } from './components/QuoteCard.jsx';
import { ReviewModal } from './components/ReviewModal.jsx';
import { DepositPanel } from './components/DepositPanel.jsx';
import { QuestTracker, HistoryList } from './components/QuestTracker.jsx';
import { Navigation } from './components/Navigation.jsx';
import { InstallApp } from './components/InstallApp.jsx';
import { PairShortcuts } from './components/PairShortcuts.jsx';
import { Wallets } from './components/Wallets.jsx';
import { Invites } from './components/Invites.jsx';
import { usePrivyWallets } from './components/usePrivyWallets.jsx';

const Swappy = React.lazy(() => import('./components/swappy/Swappy.jsx').catch(() => ({
  default: () => <p className="info-strip" role="alert">Swappy could not load. Reconnect and reopen Swapper.
    {' '}<a href="#swap">Return to your swap</a></p>,
})));
const Perps = React.lazy(() => import('./components/perps/Perps.jsx').catch(() => ({
  default: () => <p className="info-strip" role="alert">Reconnect and reload to open Perps. <a href="#swap">Back to swap</a></p>,
})));
const Predictions = React.lazy(() => import('./components/Predictions.jsx').catch(() => ({
  default: () => <p className="info-strip" role="alert">Reconnect and reload to open Predictions. <a href="#swap">Back to swap</a></p>,
})));
function pseudoAsset(id) {
  const parsed = parseAssetId(id);
  if (!parsed) return null;
  return {
    id,
    chain: parsed.chain,
    riftSymbol: parsed.asset,
    ticker: parsed.asset.toUpperCase().slice(0, 12),
    name: id,
    kind: 'token',
    decimals: null,
    address: null,
    iconSymbol: null,
    custom: true,
  };
}

function addToHistory(orders, next) {
  const updated = [next, ...orders];
  if (updated.length > 50) {
    const oldest = updated.findLastIndex(order => isTerminalStatus(order.status));
    if (oldest > 0) updated.splice(oldest, 1);
  }
  return updated;
}

function fireConfetti() {
  try {
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const opts = { particleCount: 120, spread: 80, origin: { y: 0.7 }, colors: ['#ffd21f', '#ff4fa3', '#2ed9ff', '#7dff3a', '#9b5cff'] };
    confetti(opts);
    setTimeout(() => confetti({ ...opts, particleCount: 70, angle: 60, origin: { x: 0, y: 0.8 } }), 180);
    setTimeout(() => confetti({ ...opts, particleCount: 70, angle: 120, origin: { x: 1, y: 0.8 } }), 320);
  } catch {
    // confetti is decoration — never break the flow
  }
}

function AssetChoice({ asset, side, onPick, busy }) {
  return <button type="button" className="asset-pick-btn" disabled={busy} onClick={onPick}
    aria-label={`Choose token to ${side}, current: ${asset.ticker} on ${CHAIN_META[asset.chain].name}`}>
    <TokenBadge asset={asset} size={36} />
    <span className="asset-pick-text">
      <span className="asset-ticker">{asset.ticker}</span>
      <span className="asset-chain-name"><NetworkBadge chain={asset.chain} size={14} /> {CHAIN_META[asset.chain]?.name}</span>
    </span>
    <svg aria-hidden="true" width="16" height="16" viewBox="0 0 16 16"><path d="M3 6l5 5 5-5" fill="none"
      stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" /></svg>
  </button>;
}

export default function App() {
  const mode = useTradingMode();
  const { live } = mode;
  const online = useOnline();
  const reduced = useReducedMotion();
  const [route, setRoute] = useState(currentRoute);
  const workspace = workspaceLinks.get(route);
  const perps = isPerpsRoute(route);
  const predictions = route === '#predictions';
  const invite = route === '#invite';
  const [trading, setTrading] = useState(false);
  const [visit, setVisit] = useState(0);
  const activity = route === '#activity';
  const walletRoute = route === '#wallets';
  const [swapStarted, setSwapStarted] = useState(!workspace && !perps && !predictions && !invite);
  const swappyLink = useRef(null);
  useEffect(() => {
    checkReminder();
    const timer = setInterval(checkReminder, 60000);
    return () => clearInterval(timer);
  }, []);
  // Deep link to tools, never user prompts, draft amounts or addresses.
  function selectTool(page) {
    const hash = [...workspaceLinks].find(([, name]) => name === page)?.[0] ?? '#swappy';
    if (hash !== route) {
      window.history.replaceState(null, '', hash);
      setRoute(hash);
    }
  }
  const custom = useLocal(STORAGE_KEYS.customAssets, customRegistry, []);
  const customAssets = custom.value ?? [];
  const allAssets = useMemo(() => [...ASSETS, ...customAssets], [customAssets]);
  const assetById = useCallback(id => getAssetById(id) ?? getAssetById(id, customAssets) ?? pseudoAsset(id), [customAssets]);

  const [fromId, setFromId] = useState('ethereum.eth');
  const [toId, setToId] = useState('base.usdc');
  const [amount, setAmount] = useState('0.5');
  const fromAsset = assetById(fromId);
  const toAsset = assetById(toId);
  const quantity = quoteAmount(amount, fromAsset?.decimals);
  const preset = useRef(false);

  const [quote, setQuote] = useState(null);
  const [quoteLoading, setQuoteLoading] = useState(false);
  const [quoteError, setQuoteError] = useState(null);
  const [quoteMode, setQuoteMode] = useState('fast');
  const [quoteNonce, setQuoteNonce] = useState(0);
  const [now, setNow] = useState(Date.now());
  const quoteSeq = useRef(0);
  const quoteRequest = useRef(null);

  const [pickerTarget, setPickerTarget] = useState(null);
  const [reviewedId, setReviewedId] = useState(null);
  const [creatingOrder, setCreatingOrder] = useState(false);
  const submitting = useRef(false);
  const [reviewError, setReviewError] = useState(null);

  const [evmConnection, setEvmWallet] = useState(null);
  const [providerVersion, setProviderVersion] = useState(0);
  const restoredVersion = useRef(-1);
  const walletRevision = useRef(0);
  const [solanaConnection, setSolanaWallet] = useState(null);
  const [walletSheet, setWalletSheet] = useState(null);
  const [walletError, setWalletError] = useState('');
  const [externalConnecting, setConnecting] = useState(false);
  const restoreSession = !perps && !predictions && !invite && (!workspace || (live && workspace === 'portfolio'));
  const privy = usePrivyWallets(online && restoreSession, walletRevision, setWalletError);
  const connecting = externalConnecting || privy.busy;
  const evmWallet = privy.active ? privy.pair?.evm : evmConnection?.address ? evmConnection : null;
  const solanaWallet = privy.active ? privy.pair?.solana : solanaConnection?.address ? solanaConnection : null;
  const connectionPending = useRef(null);
  const [balance, setBalance] = useState(null); // { value, assetId, loading }
  const [balanceRetry, setBalanceRetry] = useState(0);
  const [hideBalances, setHideBalances] = useState(() => readJSON(STORAGE_KEYS.hideBalances, true) !== false);

  const [history] = useState(openOrderHistory);
  const [orders, setOrders] = useState(history?.orders ?? []);
  const [historyError, setHistoryError] = useState(history ? '' :
    'Cannot read your order history. It has not been overwritten. Do not deposit. Check browser storage or contact Rift support.');
  const [game, setGame] = useState(() => ({
    xp: 0, awardedQuoteIds: [], awardedOrderIds: [], unlocked: {},
    ...readJSON(STORAGE_KEYS.game, {}),
  }));
  const [detailLocalId, setDetailLocalId] = useState(null);
  const [depositOpen, setDepositOpen] = useState(false);
  const [depositBusy, setDepositBusy] = useState(false);
  const [toasts, setToasts] = useState([]);

  const busy = depositBusy || creatingOrder || connecting || trading;
  const showSwappy = !!workspace && !busy;
  const [foreground, setForeground] = useState(() => !document.hidden);
  const paused = perps || predictions || invite || showSwappy || !foreground || !online;
  const reviewing = !!reviewedId && reviewedId === quote?.id;
  const pauseReads = paused || reviewing || walletRoute || privy.busy;
  const monitor = useAlerts(online && foreground && !busy && !reviewing);
  useLayoutEffect(() => {
    setReviewedId(null);
    setDepositOpen(false);
  }, [live]);

  useEffect(() => {
    function navigate() {
      // Browser history and installed-app links bypass the disabled tab bar.
      if (busy || submitting.current || connectionPending.current) {
        window.history.replaceState(null, '', route);
        return;
      }
      const hash = currentRoute();
      setRoute(hash);
      setReviewedId(null);
      setPickerTarget(null);
      setWalletSheet(null);
      setDepositOpen(false);
      if (workspaceLinks.has(hash)) setVisit(n => n + 1);
      else if (!isPerpsRoute(hash) && hash !== '#predictions' && hash !== '#invite') {
        setSwapStarted(true);
        if (hash === '#activity') quoteRequest.current?.abort();
        if (hash === '#swap') swappyLink.current?.focus({ preventScroll: true });
      }
      window.scrollTo(0, 0);
    }
    window.addEventListener('hashchange', navigate);
    return () => window.removeEventListener('hashchange', navigate);
  }, [route, busy]);

  const verifyHistory = useCallback(() => {
    if (historyError) return false;
    if (history?.isCurrent()) return true;
    setReviewedId(null);
    setDepositOpen(false);
    setHistoryError('Cannot verify your order history. Do not deposit. Check browser storage and reload the latest history.');
    return false;
  }, [history, historyError]);

  useEffect(() => {
    const visibility = event => {
      const hidden = document.hidden || event.type === 'pagehide';
      // A queued confirmation belongs to this visit, even if the tab becomes
      // visible again before the shared request queue reaches it.
      if (hidden) walletRevision.current++;
      else verifyHistory();
      setNow(Date.now());
      setForeground(!hidden);
    };
    const invalidate = () => {
      walletRevision.current++;
      quoteRequest.current?.abort();
      setQuoteNonce(n => n + 1);
      setBalance(null);
    };
    const onStorage = event => {
      // A Live -> Paper -> Live round trip must not revive a queued approval.
      if (event.key === null || event.key === tradingModeKey) walletRevision.current++;
      if (event.key === null || event.key === STORAGE_KEYS.hideBalances) setHideBalances(event.newValue !== 'false');
      if (event.key === null || event.key === STORAGE_KEYS.orders) verifyHistory();
    };
    document.addEventListener('visibilitychange', visibility);
    window.addEventListener('pageshow', visibility);
    window.addEventListener('pagehide', visibility);
    window.addEventListener('offline', invalidate);
    window.addEventListener('storage', onStorage);
    return () => {
      document.removeEventListener('visibilitychange', visibility);
      window.removeEventListener('pageshow', visibility);
      window.removeEventListener('pagehide', visibility);
      window.removeEventListener('offline', invalidate);
      window.removeEventListener('storage', onStorage);
    };
  }, [verifyHistory]);
  const swapReads = useRef(null);
  // Pause quotes and tracking, including requests still waiting in the Rift queue.
  // Never cancel an order submission or a wallet handoff on navigation.
  useEffect(() => {
    if (pauseReads) return;
    const controller = new AbortController();
    swapReads.current = controller.signal;
    return () => { swapReads.current = null; controller.abort(); };
  }, [pauseReads]);

  useEffect(() => {
    // A completed estimate survives a detour. Keep an expired review visible but disabled.
    if (!paused && !submitting.current && !reviewing) {
      setQuote(current => current && Date.parse(current.expires_at) > Date.now() ? current : null);
    }
  }, [paused]);

  const ordersRef = useRef(orders);
  const gameRef = useRef(game);
  gameRef.current = game;

  /* ---------- persistence ---------- */
  const saveOrders = useCallback((next, id) => {
    if (historyError || !history?.save(next)) {
      setHistoryError(`Cannot save order ${id}. Do not deposit. Keep this ID, check browser storage and reload the latest history.`);
      return false;
    }
    ordersRef.current = next;
    setOrders(next);
    return true;
  }, [history, historyError]);
  useEffect(() => { writeJSON(STORAGE_KEYS.game, game); }, [game]);

  /* ---------- toasts ---------- */
  const addToast = useCallback(({ type = 'info', message }) => {
    const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    setToasts((t) => [...t.slice(-3), { id, type, message }]);
    setTimeout(() => setToasts((t) => t.filter((x) => x.id !== id)), 6000);
  }, []);

  /* ---------- clock (quote expiry countdown) ---------- */
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, []);

  /* ---------- XP helpers ---------- */
  const awardXp = useCallback((amount, tagList, tag) => {
    setGame((g) => {
      if (tag && (g[tagList] ?? []).includes(tag)) return g;
      return {
        ...g,
        xp: g.xp + amount,
        [tagList]: tag ? [...(g[tagList] ?? []), tag] : (g[tagList] ?? []),
      };
    });
    return amount;
  }, []);

  const stats = useMemo(() => computeStats(orders, game.xp), [orders, game.xp]);
  const portfolio = useMemo(() => {
    if (!live || (!evmWallet && !solanaWallet)) return [];
    if (hideBalances) return null;
    // Swappy receives only labels and explicit read callbacks, never account identifiers.
    return ASSETS.flatMap(asset => {
      if (depositModeFor(asset) === 'guided') return [];
      const market = { asset, symbol: asset.ticker, network: CHAIN_META[asset.chain].name };
      if (asset.chain === 'solana' && solanaWallet?.address) {
        return [{ ...market, read: () => fetchSolanaBalance(solanaWallet.address, asset) }];
      }
      if (evmWallet?.address && evmWallet.chainId && getEvmChain(asset.chain)?.id === evmWallet.chainId) {
        return [{ ...market, read: () => fetchEvmBalance(asset.chain, evmWallet.address, asset) }];
      }
      return [];
    });
  }, [live, evmWallet, solanaWallet, hideBalances]);
  const readPerps = useMemo(() => {
    const address = privy.pair?.evm?.address;
    if (!live || hideBalances || !address) return null;
    return async () => {
      const { loadAccount } = await import('./lib/perps/account.js');
      if (!stillLive() || document.hidden) return null;
      return loadAccount('mainnet', address, 'BTC');
    };
  }, [live, hideBalances, privy.pair?.evm?.address]);

  // Achievement unlock toasts (once per achievement id).
  useEffect(() => {
    const newly = evaluateAchievements(stats).filter((a) => a.unlocked && !gameRef.current.unlocked[a.id]);
    if (!newly.length) return;
    setGame((g) => {
      const unlocked = { ...g.unlocked };
      for (const a of newly) unlocked[a.id] = Date.now();
      return { ...g, unlocked };
    });
    for (const a of newly) {
      addToast({ type: 'success', message: `Achievement unlocked: ${a.name} ★ ${a.desc}` });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [stats]);

  /* ---------- wallets (silent reconnect + connect handlers) ---------- */
  const previousWallets = useRef(null);
  useEffect(() => {
    walletRevision.current++;
    const previous = previousWallets.current;
    previousWallets.current = { evmWallet, solanaWallet };
    if (!submitting.current) {
      setReviewedId(null);
      if (previous && (previous.evmWallet || previous.solanaWallet || quote?.id)) setQuoteNonce(n => n + 1);
    }
  }, [evmWallet, solanaWallet, providerVersion]);

  useEffect(() => {
    if (!swapStarted) return;
    const invalidate = setter => {
      walletRevision.current++;
      // Clear the account immediately but keep listening while it is re-read.
      // Switching straight back can fire a second event during that read.
      setter(old => old && { provider: old.provider });
      setProviderVersion(version => version + 1);
    };
    const evm = () => invalidate(setEvmWallet);
    const sol = () => invalidate(setSolanaWallet);
    const stop = onWalletProviderChanged(evmConnection?.provider, evm);
    const provider = solanaConnection?.provider;
    const storage = event => {
      if (!event.key || event.key === STORAGE_KEYS.evmConnection) evm();
      if (!event.key || event.key === STORAGE_KEYS.solanaConnection) sol();
    };
    provider?.on?.('accountChanged', sol);
    provider?.on?.('disconnect', sol);
    window.addEventListener('storage', storage);
    return () => {
      stop();
      provider?.off?.('accountChanged', sol);
      provider?.off?.('disconnect', sol);
      window.removeEventListener('storage', storage);
    };
  }, [swapStarted, evmConnection?.provider, solanaConnection?.provider]);

  useEffect(() => {
    // Re-read the actual providers on return, not account data from an event.
    // Keep the object identity only while the original account is unchanged.
    if (privy.active || paused || connecting || (!evmWallet && !solanaWallet && providerVersion === restoredVersion.current)) return;
    let active = true;
    const restore = setter => next => {
      if (!active || connectionPending.current) return;
      setter(old => old?.provider === next?.provider && old?.address === next?.address && old?.chainId === next?.chainId &&
        old?.walletConnect === next?.walletConnect && old?.providerName === next?.providerName ? old : next);
    };
    Promise.all([silentEvmWallet().then(restore(setEvmWallet)), silentSolanaWallet().then(restore(setSolanaWallet))])
      .then(() => { if (active) restoredVersion.current = providerVersion; });
    return () => { active = false; };
  }, [paused, providerVersion, connecting, privy.active]);

  function openWallets(chain) {
    if (depositBusy || connecting || creatingOrder) return;
    setWalletError('');
    setWalletSheet(chain);
  }

  function closeWallets() {
    setWalletSheet(null);
    if (walletRoute) {
      // Consume the deep link without leaving a chooser in the Back stack.
      window.history.replaceState(null, '', '/#swap');
      setRoute('#swap');
    }
  }

  async function connectWallet(kind, chain, expectedProvider) {
    if (connectionPending.current || !navigator.onLine || document.hidden || busy) return;
    closeWallets();
    setWalletError('');
    if (kind === 'privy') {
      privy.start(chain, !privy.active);
      return;
    }
    if (privy.active) return;
    const controller = new AbortController();
    connectionPending.current = controller;
    const { signal } = controller;
    const stopped = new Promise((_, reject) => {
      signal.addEventListener('abort', () => reject(signal.reason), { once: true });
    });
    const deadline = Date.now() + 120000;
    const timer = setTimeout(() => controller.abort(new DOMException('Wallet timed out', 'TimeoutError')), 120000);
    function cancelOnEscape(event) {
      if (event.key !== 'Escape') return;
      // Otherwise the same key that closes Reown also dismisses the newly reopened Wallets dialog.
      event.preventDefault();
      controller.abort();
    }
    window.addEventListener('keydown', cancelOnEscape);
    setConnecting(true);
    try {
      const sol = chain === 'solana';
      const request = sol ? connectSolana(kind, expectedProvider) : connectEvm(chain, kind, expectedProvider, signal);
      const wallet = await Promise.race([request, stopped]);
      // Mobile browsers can suspend timers while the wallet is in front.
      if (Date.now() >= deadline) throw new DOMException('Wallet timed out', 'TimeoutError');
      signal.throwIfAborted();
      writeJSON(sol ? STORAGE_KEYS.solanaConnection : STORAGE_KEYS.evmConnection, sol ? kind : wallet.connection);
      if (sol) setSolanaWallet(wallet);
      else setEvmWallet(wallet);
      addToast({ type: 'success', message: `${sol ? 'Solana' : 'EVM'} wallet connected. No deposit approved.` });
    } catch (error) {
      setWalletSheet(chain);
      if ([NO_WALLET_MESSAGE, NO_SOLANA_WALLET].includes(error?.message)) {
        setWalletError(error.message);
        return;
      }
      const declined = [4001, 5000].includes(error?.code) || error?.cause?.code === 4001 ||
        error?.name === 'AbortError' || error?.message === 'Connection request reset. Please try again.';
      setWalletError(error?.name === 'TimeoutError' ? 'Connection timed out. Close any old prompt and try again.' :
        declined ? 'Connection cancelled. Choose a wallet to try again.' :
        'Could not verify the account and network. Unlock your wallet or choose a different one.');
    } finally {
      window.removeEventListener('keydown', cancelOnEscape);
      clearTimeout(timer);
      connectionPending.current = null;
      setConnecting(false);
    }
  }

  function disconnectWallet(kind) {
    closeWallets();
    setBalance(null);
    if (privy.active) {
      privy.disconnect();
    } else if (kind === 'evm') {
      setEvmWallet(null);
      disconnectEvm(evmWallet).catch(() => setWalletError('Check and disconnect the pairing in your wallet.'));
    } else {
      writeJSON(STORAGE_KEYS.solanaConnection, 'off');
      setSolanaWallet(null);
    }
  }

  /* ---------- source balance (for MAX button) ---------- */
  function toggleBalances() {
    writeJSON(STORAGE_KEYS.hideBalances, !hideBalances);
    setHideBalances(!hideBalances);
  }

  useEffect(() => {
    const mode = depositModeFor(fromAsset);
    const evm = mode === 'evm' && evmWallet && evmWallet.chainId === getEvmChain(fromAsset.chain)?.id;
    if (!live || paused || activity || walletRoute || hideBalances || (!evm && !(mode === 'solana' && solanaWallet))) {
      setBalance(null);
      return;
    }
    let cancelled = false;
    setBalance({ assetId: fromId, loading: true });
    const read = evm ? fetchEvmBalance(fromAsset.chain, evmWallet.address, fromAsset) :
      fetchSolanaBalance(solanaWallet.address, fromAsset);
    withTimeout(read, 15000).then(value => {
      if (!cancelled) setBalance({ value, assetId: fromId, loading: false });
    }).catch(() => {
      if (!cancelled) setBalance({ assetId: fromId, error: true });
    });
    return () => { cancelled = true; };
  }, [live, paused, activity, walletRoute, hideBalances, fromId, fromAsset, evmWallet, solanaWallet, balanceRetry]);

  const maxAmount = useCallback(() => {
    if (!balance?.value || balance.assetId !== fromId) return;
    let value = balance.value;
    try {
      if (isNativeAsset(fromAsset)) {
        const decimals = fromAsset.decimals;
        if (decimals == null) throw new Error('Unknown precision');
        const reserve = fromAsset.chain === 'solana' ? '0.005' : '0.002';
        const base = decimalToBaseUnits(value, decimals);
        const reserveBase = decimalToBaseUnits(reserve, decimals);
        const net = base > reserveBase ? base - reserveBase : 0n;
        value = baseUnitsToDecimalString(net, decimals);
      }
    } catch {
      addToast({ type: 'error', message: 'Cannot calculate the network reserve. Enter a smaller amount.' });
      return;
    }
    if (compareDecimalStrings(value, '0') <= 0) {
      addToast({ type: 'info', message: 'Balance is too small to leave room for gas/fees.' });
      return;
    }
    setAmount(value);
  }, [balance, fromId, fromAsset, addToast]);

  /* ---------- quoting ---------- */
  const fetchQuote = useCallback(async (mode) => {
    const reads = swapReads.current;
    if (!reads || reads.aborted || navigator.onLine === false) return;
    quoteRequest.current?.abort();
    const controller = new AbortController();
    const abort = () => controller.abort();
    reads.addEventListener('abort', abort, { once: true });
    quoteRequest.current = controller;
    const { signal } = controller;
    const seq = (quoteSeq.current += 1);
    setQuote(null);
    setQuoteLoading(true);
    setQuoteMode(mode);
    setQuoteError(null);
    try {
      const result = await createQuote({
        from: fromId, to: toId, amount_in: quantity, quote_mode: mode, integrator_id: 'swapper',
      }, signal);
      if (signal.aborted || seq !== quoteSeq.current) return null;
      setQuote(result);
      if (result?.id) awardXp(XP_AWARDS.quote, 'awardedQuoteIds', result.id);
      return result;
    } catch (e) {
      if (signal.aborted || seq !== quoteSeq.current) return null;
      setQuote(null);
      setQuoteError(friendlyError(e));
      return null;
    } finally {
      reads.removeEventListener('abort', abort);
      if (quoteRequest.current === controller) quoteRequest.current = null;
      if (seq === quoteSeq.current) setQuoteLoading(false);
    }
  }, [fromId, toId, quantity, awardXp]);

  // A visit to Swappy can explain the current quote without replacing it.
  const sameAsset = sameAssetId(fromId, toId);
  useEffect(() => {
    quoteRequest.current?.abort();
    quoteSeq.current++;
    setReviewedId(null);
    setQuote(null);
    setQuoteMode('fast');
    setQuoteLoading(false);
    let issue = null;
    if (sameAsset) issue = { title: 'Same asset', message: 'Pick a different destination.' };
    else if (quantity && !isValidAmountString(quantity)) {
      issue = { title: 'Check the amount', message: 'Use a positive decimal amount without symbols or separators.' };
    } else if (quantity && fromAsset?.decimals != null) {
      try { decimalToBaseUnits(quantity, fromAsset.decimals); }
      catch { issue = { title: 'Check the amount', message: `${fromAsset.ticker} supports up to ${fromAsset.decimals} decimal places.` }; }
    }
    setQuoteError(issue);
  }, [fromId, toId, quantity, quoteNonce, sameAsset, fromAsset?.decimals, fromAsset?.ticker]);

  useEffect(() => {
    if (pauseReads || activity || busy || depositOpen || quoteLoading || quote || quoteError || sameAsset || !isValidAmountString(quantity)) return;
    const timer = setTimeout(() => { preset.current = false; fetchQuote(quoteMode); }, preset.current ? 0 : 320);
    return () => clearTimeout(timer);
  }, [pauseReads, activity, busy, depositOpen, quoteLoading, quote, quoteError, quoteMode, sameAsset, quantity, quoteNonce, fetchQuote]);

  /* ---------- orders ---------- */
  const updateOrder = useCallback((localId, patch) => {
    const previous = ordersRef.current;
    const record = previous.find(o => o.localId === localId);
    return !!record && saveOrders(previous.map(o => o === record ? { ...o, ...patch } : o), record.orderId);
  }, [saveOrders]);

  const buildLocalOrder = useCallback((resp, q) => {
    const fromA = assetById(resp.from);
    const toA = assetById(resp.to);
    return {
      localId: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
      orderId: resp.id,
      quoteId: resp.quote_id,
      vaultId: resp.vault_id,
      format: resp.format,
      trackingOnly: !q,
      fromId: resp.from,
      toId: resp.to,
      fromKind: fromA?.kind ?? null,
      toKind: toA?.kind ?? null,
      amountIn: resp.amount_in,
      amountOut: resp.amount_out ?? null,
      estimatedOut: q?.estimated_amount_out ?? null,
      hopCount: (q?.route ?? []).filter((s) => s.type === 'venue').length,
      quotedRoute: quotedRoute(q?.route, resp.from, resp.to),
      status: resp.status,
      depositAddress: resp.deposit_address,
      depositDeadline: resp.deposit_deadline,
      depositTx: resp.deposit_tx ?? null,
      payoutTx: resp.payout_tx ?? null,
      toAddress: resp.to_address ?? null,
      refundAddress: resp.refund_address ?? null,
      createdAt: Date.parse(resp.created_at),
      xpAwardedDelivered: false,
    };
  }, [assetById]);

  const applyOrderResponse = useCallback((localRecord, resp) => {
    const prevStatus = localRecord.status;
    const patch = {
      status: resp.status,
      checkFailed: false,
      // Older records used the browser clock and had no vault ID.
      vaultId: resp.vault_id,
      format: resp.format,
      createdAt: Date.parse(resp.created_at),
      amountOut: resp.amount_out ?? localRecord.amountOut,
      payoutTx: resp.payout_tx ?? localRecord.payoutTx,
      ...(resp.deposit_tx && { depositTx: resp.deposit_tx }),
      refundAddress: resp.refund_address ?? localRecord.refundAddress,
    };
    const delivered = resp.status === 'delivered' && prevStatus !== 'delivered' && !localRecord.trackingOnly && !localRecord.xpAwardedDelivered;
    if (delivered) patch.xpAwardedDelivered = true;
    if (!updateOrder(localRecord.localId, patch)) return null;
    if (delivered) {
      const xp = deliveredXpFor({ ...localRecord, ...patch });
      awardXp(xp, 'awardedOrderIds', `delivered:${localRecord.orderId}`);
      fireConfetti();
      addToast({
        type: 'success',
        message: `Delivered! ${formatAmountDisplay(patch.amountOut, 6)} ${getAssetById(localRecord.toId)?.ticker ?? localRecord.toId} arrived. +${xp} XP`,
      });
    } else if (resp.status === 'refunded' && prevStatus !== 'refunded') {
      addToast({ type: 'info', message: 'That order was refunded to the refund address.' });
    } else if ((resp.status === 'frozen' || resp.status === 'underfunded') && prevStatus !== resp.status) {
      addToast({ type: 'error', message: `${resp.status === 'frozen' ? 'Order frozen' : 'Order underfunded'} — contact Rift support from rift.trade with your order id.` });
    }
    return { ...localRecord, ...patch };
  }, [awardXp, addToast, updateOrder]);

  const polls = useRef(new Map());
  const pollOrder = useCallback(async (orderId) => {
    const signal = swapReads.current;
    const record = ordersRef.current.find((o) => o.orderId === orderId);
    if (historyError || !record || !signal || isTerminalStatus(record.status)) return;
    const token = Symbol();
    polls.current.set(orderId, token);
    try {
      const resp = await getOrder(orderId, signal);
      if (signal.aborted || polls.current.get(orderId) !== token) return;
      const latest = ordersRef.current.find(o => o.localId === record.localId);
      if (!latest || !matchesOrder(latest, resp)) throw new Error('Order mismatch');
      return applyOrderResponse(latest, resp);
    } catch {
      if (!signal.aborted && polls.current.get(orderId) === token) updateOrder(record.localId, { checkFailed: true });
    } finally {
      if (polls.current.get(orderId) === token) polls.current.delete(orderId);
    }
  }, [historyError, applyOrderResponse, updateOrder]);

  // Central polling loop: every 9s, sequential (rift.js spacing protects rate limits).
  useEffect(() => {
    if (pauseReads) return;
    let cancelled = false, timer;
    const tick = async () => {
      const active = ordersRef.current.filter((o) => !isTerminalStatus(o.status));
      for (const o of active) {
        if (cancelled) return;
        if (!polls.current.has(o.orderId)) await pollOrder(o.orderId);
      }
      if (!cancelled) timer = setTimeout(tick, 9000);
    };
    timer = setTimeout(tick, 3000);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [pollOrder, pauseReads]);

  const optimalQuoteCurrent = () => !paused && !quoteLoading && quote?.quote_mode === 'optimal' &&
    matchesQuote(quote, { from: fromId, to: toId, amount_in: amount.trim(), quote_mode: 'optimal' }, Date.now());
  const handleCreateOrder = async addresses => {
    if (!live || !stillLive()) return;
    if (document.hidden || !navigator.onLine || historyError || submitting.current || busy || !reviewedId || reviewedId !== quote?.id) return;
    if (!optimalQuoteCurrent()) {
      setReviewedId(null);
      setQuote(null);
      setQuoteError(friendlyError({ status: 410 }));
      return;
    }
    submitting.current = true;
    setCreatingOrder(true);
    setReviewError(null);
    try {
      const revision = walletRevision.current;
      // Verify the snapshot when the rate-limited request leaves the queue, not just at the tap.
      const resp = await createOrder(quote, reviewedId, addresses, () =>
        stillLive() && navigator.onLine !== false && !document.hidden && revision === walletRevision.current && history.isCurrent());
      const existing = ordersRef.current.find(o => o.orderId.toLowerCase() === resp.id.toLowerCase() ||
        o.quoteId?.toLowerCase() === reviewedId.toLowerCase());
      if (existing && !matchesOrder(existing, resp)) {
        updateOrder(existing.localId, { checkFailed: true });
        throw new Error('This quote is tied to different order details. Check your history before continuing.');
      }
      const local = existing ?? buildLocalOrder(resp, quote);
      const saved = existing ? applyOrderResponse(existing, resp) : saveOrders(addToHistory(ordersRef.current, local), resp.id);
      if (!saved) {
        setReviewedId(null);
        setQuote(null);
        return;
      }
      if (!existing) awardXp(XP_AWARDS.orderCreated, 'awardedOrderIds', `created:${resp.id}`);
      setDetailLocalId(local.localId);
      setDepositOpen(true);
      setReviewedId(null);
      setQuote(null);
      addToast({ type: 'success', message: existing ? 'Opened your existing order.' : 'Order created. No funds moved.' });
    } catch (e) {
      if (!verifyHistory()) return;
      const friendly = friendlyError(e);
      if (e.status === 0 || e.status >= 500) {
        friendly.message += ' No payment was requested. If you retry, keep the same quote and addresses.';
      }
      setReviewError(friendly);
      if (e.status === 410 || e.status === 409 || e.status === 412) {
        setReviewedId(null);
        setQuote(null);
        setQuoteError(friendly);
      }
    } finally {
      submitting.current = false;
      setCreatingOrder(false);
    }
  };

  const handleDepositSent = useCallback((localId, txHash) => {
    updateOrder(localId, { submittedTx: txHash });
    const record = ordersRef.current.find((o) => o.localId === localId);
    if (record) setTimeout(() => pollOrder(record.orderId), 4000);
    setBalanceRetry(n => n + 1);
  }, [updateOrder, pollOrder]);

  async function lookupOrders(reference, cancel) {
    const reads = swapReads.current;
    if (!reads || !reference) throw new Error('Return to Swap and check the reference.');
    const signal = cancel && typeof AbortSignal.any === 'function' ? AbortSignal.any([reads, cancel]) : reads;
    const rows = reference.type === 'order' ? [await getOrder(reference.value, signal)] :
      (await findOrdersByDeposit(reference.value, signal))?.orders;
    signal.throwIfAborted();
    cancel?.throwIfAborted();
    return recoveredOrders(reference, rows);
  }

  function trackOrder(match) {
    const existing = ordersRef.current.find(o => o.orderId.toLowerCase() === match.id.toLowerCase() ||
      o.quoteId?.toLowerCase() === match.quote_id.toLowerCase());
    if (historyError || !swapReads.current || depositBusy || (existing && !matchesOrder(existing, match))) {
      throw new Error('This result is no longer current. Check your history or look it up again.');
    }
    const local = existing ?? buildLocalOrder(match, null);
    if (existing) {
      polls.current.delete(existing.orderId);
      if (!applyOrderResponse(existing, match)) return;
    } else if (!saveOrders(addToHistory(ordersRef.current, local), local.orderId)) return;
    openDeposit(local.localId);
  }

  async function handleAttachTx(order, tx) {
    const chain = parseAssetId(order.fromId).chain;
    tx = transactionId(chain, tx);
    if (!tx) throw new Error(`Check the ${CHAIN_META[chain].name} transaction reference.`);
    await beginDepositLookup(order, tx);
    const found = await lookupOrders({ type: 'deposit', value: tx });
    if (!found.length) throw new Error('Not seen by Rift yet. Keep the transaction ID and check again. Do not pay twice.');
    const latest = ordersRef.current.find(o => o.localId === order.localId);
    const match = found.find(o => o.id === order.orderId);
    if (!latest || !match || !matchesOrder(latest, match)) {
      throw new Error('This transaction does not match this order. Check the order ID or use Recover a swap.');
    }
    polls.current.delete(order.orderId);
    applyOrderResponse(latest, match);
    addToast({ type: 'success', message: 'Rift matched this deposit. Tracking your order.' });
    return true;
  }

  /* ---------- derived UI state ---------- */
  const activeOrder = orders.find((o) => !isTerminalStatus(o.status)) ?? null;
  const attention = orders.find(o => o.status === 'frozen' || o.status === 'underfunded');
  const selectedOrder = (activity || depositOpen) ? orders.find(o => o.localId === detailLocalId) : null;
  const detailOrder = selectedOrder ?? activeOrder ?? (activity ? orders[0] : attention);
  const detailFromAsset = detailOrder ? assetById(detailOrder.fromId) : null;
  const fromMode = depositModeFor(fromAsset);
  const sourceWallet = fromMode === 'evm' ? evmWallet : fromMode === 'solana' ? solanaWallet : null;
  const expectedChainId = getEvmChain(fromAsset?.chain)?.id;
  const profileWallet = {
    address: (sourceWallet || evmWallet || solanaWallet)?.address,
    connecting, hideBalances, toggleBalances,
    open() {
      // Leave read-only tools before entering the wallet flow.
      if (showSwappy || perps || predictions || invite) window.location.hash = 'wallets';
      else openWallets(fromAsset.chain);
    },
  };
  const estimate = quoteLoading ? '…' : quote && Date.parse(quote.expires_at) > now
    ? formatAmountDisplay(quote.estimated_amount_out, 8) : '—';

  function openDeposit(localId) {
    if (depositBusy || connecting || historyError) return;
    setDetailLocalId(localId);
    setDepositOpen(true);
  }

  useEffect(() => {
    if (depositOpen) document.getElementById('deposit-panel')?.focus();
  }, [depositOpen, detailLocalId]);

  useEffect(() => {
    if (activity) document.getElementById('activity')?.focus({ preventScroll: true });
  }, [activity]);

  const handleSelectAsset = (target, asset) => {
    if (busy) return;
    setDepositOpen(false);
    if (target === 'from') {
      if (!sameAssetId(asset.id, fromId)) setAmount('');
      if (sameAssetId(asset.id, toId)) setToId(fromId);
      setFromId(asset.id);
    } else {
      if (sameAssetId(asset.id, fromId)) { setFromId(toId); setAmount(''); }
      setToId(asset.id);
    }
  };

  const defaultDestination = () => {
    const toType = CHAIN_META[toAsset?.chain]?.type;
    if (toType === 'evm' && evmWallet?.address) return evmWallet.address;
    if (toType === 'solana' && solanaWallet?.address) return solanaWallet.address;
    return '';
  };
  const defaultRefund = () => {
    const fromType = CHAIN_META[fromAsset?.chain]?.type;
    if (fromType === 'evm' && evmWallet?.address) return evmWallet.address;
    if (fromType === 'solana' && solanaWallet?.address) return solanaWallet.address;
    return '';
  };

  function applyDraft({ from, to, amount: value = '' }) {
    if (busy || (showSwappy && (!navigator.onLine || document.hidden))) return;
    quoteSeq.current++;
    setQuote(null);
    setDepositOpen(false);
    setFromId(from);
    setToId(to);
    setAmount(value);
    setQuoteNonce(n => n + 1);
    if (showSwappy || activity) window.location.hash = 'swap';
    else window.scrollTo(0, 0);
  }

  const storageWarning = historyError && <div className="safety-note" role="alert"><div>{historyError}
    <button className="btn-brutal btn-small" disabled={busy} onClick={() => window.location.reload()}>Reload activity</button>
  </div></div>;

  return (
    <LiveMode.Provider value={live}>
    <div className="app-shell">
      <Navigation {...{ route, swappyLink, showSwappy, busy, stats, mode }} wallet={profileWallet} xp={game.xp}
        active={!!activeOrder} alertCount={monitor.hits}
        onSwap={() => setDepositOpen(false)} />
      {privy.element}
      {privy.busy && <div className="info-strip" role="status">Checking your Privy wallets...{' '}
        <button type="button" className="btn-brutal btn-small" onClick={privy.cancel}>Stop waiting</button></div>}
      {externalConnecting && <div className="info-strip" role="status">Waiting for your wallet. No deposit requested.{' '}
        <button type="button" className="btn-brutal btn-small" onClick={() => connectionPending.current?.abort()}>Stop waiting</button></div>}

      {!online && <div className="info-strip offline" role="status">
        <strong>You're offline.</strong> Quotes, tracking and payments are paused. Check local history or
        {' '}<a href="#practice">practise with Swappy</a>. Nothing will be sent on reconnect.
      </div>}
      {invite ? <Invites /> : predictions ? <React.Suspense fallback={<div className="panel" role="status">Opening Predictions...</div>}>
        {activeOrder && <p className="swappy-paused" role="status">Swap tracking is paused. <a href="#activity">Resume in Activity</a></p>}
        <Predictions key={String(live)} {...{ online, foreground, now }} />
      </React.Suspense> : perps ? <React.Suspense fallback={<div className="panel" role="status">Opening Perps...</div>}>
        {activeOrder && <p className="swappy-paused" role="status">Swap tracking is paused. <a href="#swap">Resume in Swap</a></p>}
        <Perps key={`${route}:${live}`} pilot={route === '#autopilot'} memePractice={route === '#meme-perps'}
          {...{ online, foreground, now, trading, setTrading, walletRevision, walletError }}
          wallet={privy.pair?.evm} connecting={privy.busy || privy.restoring} disconnect={privy.disconnect}
          connect={() => connectWallet('privy', 'ethereum')} />
      </React.Suspense> : showSwappy ? <React.Suspense fallback={<div className="panel" role="status">Opening Swappy...</div>}>
        {activeOrder && <p className="swappy-paused" role="status">Order tracking is paused here. <a href="#swap">Return to Swap to resume tracking</a></p>}
        <Swappy key={String(live)} visit={visit} startPage={workspace} onTool={selectTool} onReview={applyDraft} quote={quoteLoading || !online ? null : quote} from={fromAsset} to={toAsset}
          now={now} portfolio={portfolio} readPerps={readPerps} online={online} foreground={foreground} monitor={monitor} />
      </React.Suspense> : <>
      <main className={activity ? 'activity-page' : detailOrder ? 'main-grid' : 'swap-home'}>
        {!activity && <section className="swap-card" aria-label="Swap">
          <PairShortcuts from={fromAsset} to={toAsset} onSelect={applyDraft} busy={busy} />
          <div className="asset-panel">
            <div className="asset-field-label">
              <label htmlFor="swap-amount">You send</label>
              {live && !hideBalances && balance?.value && balance.assetId === fromId ? (
                <span className="balance-chip">
                  {formatAmountDisplay(balance.value, 6)} {fromAsset.ticker} available
                  <button type="button" className="max-btn" disabled={busy} onClick={() => { setDepositOpen(false); maxAmount(); }}>MAX</button>
                </span>
              ) : null}
            </div>
            <div className={`asset-field${amount.length > 10 ? ' long-amount' : ''}`} style={{ '--digits': Math.max(1, amount.length) }}>
              <input
                className="amount-input"
                id="swap-amount"
                disabled={busy}
                value={amount}
                onChange={(e) => { setDepositOpen(false); preset.current = false; setAmount(e.target.value.trim()); }}
                maxLength={100}
                placeholder="0.0"
                inputMode="decimal"
                autoComplete="off"
                aria-invalid={quoteError?.title === 'Check the amount'}
                aria-describedby={quoteError ? 'quote-error' : undefined}
                aria-label={`Amount of ${fromAsset?.ticker} to send`}
              />
              <AssetChoice asset={fromAsset} side="send" busy={busy} onPick={() => setPickerTarget('from')} />
            </div>
            <div className="amount-presets" role="group" aria-label="Amount presets">
              {['0.01', '0.1', '1', '10', '100'].map((p) => (
                <button key={p} type="button" className="preset-chip" aria-pressed={quantity === p}
                  disabled={busy} onClick={() => { setDepositOpen(false); preset.current = true; setAmount(p); }}>{p}</button>
              ))}
            </div>
          </div>
          <div className="flip-row">
            <motion.button
              type="button"
              className="flip-btn"
              aria-label="Flip swap direction"
              disabled={busy}
              onClick={() => applyDraft({ from: toId, to: fromId })}
              whileTap={reduced ? undefined : { rotate: 180, scale: 0.92 }}
            >
              <svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true" stroke="currentColor" fill="none" strokeWidth="2.6">
                <path d="M7 20V4L2 9m5-5 5 5m5-5v16l-5-5m5 5 5-5" />
              </svg>
            </motion.button>
          </div>

          <div className="asset-panel receive-panel">
            <div className="asset-field-label">
              <span>You receive <span className="estimate-label">(est.)</span></span>
              <span className="network-hint">{destinationHint(toAsset.chain)}</span>
            </div>
            <div className={`asset-field${estimate.length > 12 ? ' long-amount' : ''}`} style={{ '--digits': estimate.length }}>
              <output className={`est-out ${quote ? '' : 'est-out-empty'}`} aria-label={`Estimated ${toAsset.ticker} to receive`}>
                {estimate}
              </output>
              <AssetChoice asset={toAsset} side="receive" busy={busy} onPick={() => setPickerTarget('to')} />
            </div>
          </div>

          <QuoteCard
            quote={quote}
            loading={quoteLoading}
            error={quoteError}
            fromAsset={fromAsset}
            toAsset={toAsset}
            amount={amount}
            quoteMode={quoteMode}
            now={now}
            online={online}
            busy={depositBusy || connecting || creatingOrder || (!!historyError && quoteMode === 'optimal')}
            onReview={() => {
              if (optimalQuoteCurrent() && !depositBusy && !historyError) {
                setReviewError(null);
                setReviewedId(quote.id);
              }
            }}
            onRequoteOptimal={() => fetchQuote('optimal')}
            onRetry={() => fetchQuote(quoteMode)}
          />

          {!live ? <p className="fine-print">Paper trading &middot; Quotes only. Switch to Live in Profile &rarr; Settings to create orders.</p> :
            fromMode === 'guided' && <p className="fine-print">Send externally on {CHAIN_META[fromAsset.chain].name} after review.</p>}
          {live && sourceWallet && expectedChainId && evmWallet?.chainId !== expectedChainId &&
            <button type="button" className="btn-brutal btn-small btn-primary" disabled={busy || !online}
              onClick={() => openWallets(fromAsset.chain)}>Switch to {CHAIN_META[fromAsset.chain].name}</button>}
          {live && !hideBalances && balance?.assetId === fromId && balance.error &&
            <button type="button" className="btn-brutal btn-small" onClick={() => setBalanceRetry(n => n + 1)}>Retry balance</button>}
          {live && !hideBalances && balance?.loading && <span role="status">Checking balance...</span>}
          {walletError && !walletSheet && !walletRoute && <p className="field-error" role="alert">{walletError}</p>}

          {storageWarning}
          <p className="safety-caption">Never share a recovery phrase or private key.</p>
        </section>}

        {/* ---------- side column ---------- */}
        <div className="side-stack" id="activity" tabIndex={-1}>
          {activity && <><h1>Activity</h1>{storageWarning}</>}
          {detailOrder && <QuestTracker
            order={detailOrder}
            showRoute={!depositOpen || !!historyError}
            online={online}
            busy={!!historyError || depositBusy || connecting}
            fromAsset={detailOrder ? assetById(detailOrder.fromId) : null}
            toAsset={detailOrder ? assetById(detailOrder.toId) : null}
            onOpenDeposit={openDeposit}
          />}

          <AnimatePresence>
            {depositOpen && detailOrder && detailFromAsset && !historyError ? (
              <DepositPanel
                key={detailOrder.localId}
                order={detailOrder}
                now={now}
                busy={depositBusy}
                setBusy={setDepositBusy}
                fromAsset={detailFromAsset}
                toAsset={assetById(detailOrder.toId)}
                evmWallet={evmWallet}
                solanaWallet={solanaWallet}
                walletRevision={walletRevision}
                hideBalances={hideBalances}
                onShowBalances={toggleBalances}
                onConnect={openWallets}
                connecting={connecting}
                walletError={walletError}
                online={online}
                onDepositSent={handleDepositSent}
                onAttachTx={handleAttachTx}
                onPollNow={pollOrder}
                verifyHistory={verifyHistory}
                onToast={addToast}
                onClose={() => setDepositOpen(false)}
              />
            ) : null}
          </AnimatePresence>

          <HistoryList
            compact={!activity}
            orders={orders}
            assetsById={assetById}
            onOpen={openDeposit}
            busy={depositBusy || creatingOrder || connecting || !!historyError}
            online={online}
            onLookup={lookupOrders}
            onTrack={trackOrder}
          />

        </div>
      </main>
      </>}

      <footer className="app-footer">
        {!invite && !showSwappy && <>
          <p className="footer-sticker-line">{predictions ? 'Independent Swapper interface. Data by Polymarket.' :
            perps ? 'Swapper / Hyperliquid perpetuals' : 'Routed by Rift. No added Swapper fees.'}</p>
          <p className="fine-print">{predictions ? 'Odds are estimates. Real trades require separate approval on Polymarket where available.' :
            perps ? 'Leverage magnifies losses. Paper results do not predict live fills.' :
            'Check every network and address. Deposits are irreversible.'}</p>
        </>}
        <InstallApp disabled={busy} />
      </footer>

      {/* ---------- modals ---------- */}
      {(walletSheet || walletRoute) && !showSwappy && !privy.busy && <Wallets chain={walletSheet ?? fromAsset.chain}
        evmWallet={evmWallet} solanaWallet={solanaWallet} online={online} connect={connectWallet}
        canBrowse={!activeOrder && !historyError} error={walletError}
        restoring={privy.restoring} cancelRestore={privy.cancel}
        disconnect={disconnectWallet} onClose={closeWallets} />}
      {pickerTarget && !showSwappy && (
          <AssetPicker
            key={`picker-${pickerTarget}`}
            title={pickerTarget === 'from' ? 'Choose send token' : 'Choose receive token'}
            assets={allAssets}
            selectedId={pickerTarget === 'from' ? fromId : toId}
            onSelect={(asset) => handleSelectAsset(pickerTarget, asset)}
            onClose={() => setPickerTarget(null)}
            customError={custom.error}
            onAddCustom={asset => custom.save([...(custom.value ?? []), asset])}
          />
      )}
      {reviewing && !showSwappy ? (
        <ReviewModal
          key={reviewedId}
          quote={quote}
          fromAsset={fromAsset}
          toAsset={toAsset}
          now={now}
          defaultToAddress={defaultDestination()}
          defaultRefundAddress={defaultRefund()}
          onClose={() => setReviewedId(null)}
          onConfirm={handleCreateOrder}
          creating={creatingOrder}
          error={reviewError}
        />
      ) : null}

      {/* ---------- toasts ---------- */}
      <div className="toast-stack" aria-live="polite">
        <AnimatePresence>
          {toasts.map((t) => (
            <motion.div
              key={t.id}
              className={`toast toast-${t.type}`}
              initial={reduced ? false : { x: 120, opacity: 0, rotate: 3 }}
              animate={{ x: 0, opacity: 1, rotate: -1 }}
              exit={{ x: 120, opacity: 0 }}
              transition={reduced ? { duration: 0 } : { type: 'spring', stiffness: 300, damping: 26 }}
            >
              {t.message}
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
    </div>
    </LiveMode.Provider>
  );
}
