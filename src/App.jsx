import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import confetti from 'canvas-confetti';
import {
  ASSETS, CHAIN_META, getAssetById, parseAssetId, isNativeAsset, depositModeFor,
} from './lib/assets.js';
import {
  isValidAmountString, sanitizeAmountInput, formatAmountDisplay,
  decimalToBaseUnits, baseUnitsToDecimalString, compareDecimalStrings,
} from './lib/amount.js';
import {
  createQuote, createOrder, getOrder, findOrdersByDeposit,
  friendlyError, isTerminalStatus,
} from './lib/rift.js';
import { readJSON, writeJSON, STORAGE_KEYS } from './lib/store.js';
import { XP_AWARDS, deliveredXpFor, computeStats, evaluateAchievements } from './lib/game.js';
import { getEvmChain, explorerTxUrl } from './lib/chains.js';
import { destinationHint } from './lib/addresses.js';
import { connectEvm, silentEvmAddress, fetchEvmBalance, hasInjectedWallet, onWalletProviderChanged } from './lib/wallets/evm.js';
import { connectSolana, silentSolanaAddress, fetchSolanaBalance, hasSolanaWallet, getSolanaProvider } from './lib/wallets/solana.js';
import { TokenBadge, NetworkBadge } from './components/Icon.jsx';
import { AssetPicker } from './components/AssetPicker.jsx';
import { QuoteCard } from './components/QuoteCard.jsx';
import { ReviewModal } from './components/ReviewModal.jsx';
import { DepositPanel } from './components/DepositPanel.jsx';
import { QuestTracker, HistoryList } from './components/QuestTracker.jsx';
import { XpHud, Achievements } from './components/XpHud.jsx';

const MARQUEE_ITEMS = [
  'SWAP ANYTHING', 'ANY CHAIN', '30+ VENUES', 'ZERO ADDED FEES', 'BITCOIN ⇄ SOLANA',
  'STOCKS ⇄ STABLES', 'VAULTS IN ONE CLICK', 'NO BRIDGES TO BABYSIT', 'SWAPPER ★',
];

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
  };
}

function fireConfetti() {
  try {
    const opts = { particleCount: 120, spread: 80, origin: { y: 0.7 }, colors: ['#ffd21f', '#ff4fa3', '#2ed9ff', '#7dff3a', '#9b5cff'] };
    confetti(opts);
    setTimeout(() => confetti({ ...opts, particleCount: 70, angle: 60, origin: { x: 0, y: 0.8 } }), 180);
    setTimeout(() => confetti({ ...opts, particleCount: 70, angle: 120, origin: { x: 1, y: 0.8 } }), 320);
  } catch {
    // confetti is decoration — never break the flow
  }
}

export default function App() {
  const [customAssets, setCustomAssets] = useState(() => readJSON(STORAGE_KEYS.customAssets, []));
  const allAssets = useMemo(() => [...ASSETS, ...customAssets], [customAssets]);
  const assetById = useCallback((id) => getAssetById(id, allAssets) ?? pseudoAsset(id), [allAssets]);

  const [fromId, setFromId] = useState('ethereum.eth');
  const [toId, setToId] = useState('base.usdc');
  const [amount, setAmount] = useState('0.5');
  const fromAsset = assetById(fromId);
  const toAsset = assetById(toId);

  const [quote, setQuote] = useState(null);
  const [quoteLoading, setQuoteLoading] = useState(false);
  const [quoteError, setQuoteError] = useState(null);
  const [quoteMode, setQuoteMode] = useState('fast');
  const [quoteNonce, setQuoteNonce] = useState(0);
  const [now, setNow] = useState(Date.now());
  const quoteSeq = useRef(0);

  const [pickerTarget, setPickerTarget] = useState(null);
  const [reviewOpen, setReviewOpen] = useState(false);
  const [creatingOrder, setCreatingOrder] = useState(false);
  const [reviewError, setReviewError] = useState(null);

  const [evmWallet, setEvmWallet] = useState(null);
  const [solanaWallet, setSolanaWallet] = useState(null);
  const [balance, setBalance] = useState(null); // { value, assetId, loading }

  const [orders, setOrders] = useState(() => readJSON(STORAGE_KEYS.orders, []));
  const [game, setGame] = useState(() => ({
    xp: 0, awardedQuoteIds: [], awardedOrderIds: [], unlocked: {},
    ...readJSON(STORAGE_KEYS.game, {}),
  }));
  const [detailLocalId, setDetailLocalId] = useState(null);
  const [depositOpen, setDepositOpen] = useState(false);
  const [toasts, setToasts] = useState([]);

  const ordersRef = useRef(orders);
  ordersRef.current = orders;
  const gameRef = useRef(game);
  gameRef.current = game;

  /* ---------- persistence ---------- */
  useEffect(() => { writeJSON(STORAGE_KEYS.orders, orders); }, [orders]);
  useEffect(() => { writeJSON(STORAGE_KEYS.game, game); }, [game]);
  useEffect(() => { writeJSON(STORAGE_KEYS.customAssets, customAssets); }, [customAssets]);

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
  useEffect(() => {
    let cancelled = false;
    (async () => {
      // Injected wallet (desktop) or a restored WalletConnect session (mobile).
      const address = await silentEvmAddress();
      if (address && !cancelled) {
        let chainId = null;
        if (hasInjectedWallet()) {
          try {
            const hex = await window.ethereum.request({ method: 'eth_chainId' });
            chainId = parseInt(hex, 16);
          } catch { /* ignore */ }
        }
        if (!cancelled) setEvmWallet({ address, chainId });
      }
      onWalletProviderChanged((addr, chainId) => {
        setEvmWallet(addr ? { address: addr, chainId: chainId ?? null } : null);
      });
      if (hasSolanaWallet()) {
        const address = await silentSolanaAddress();
        if (address && !cancelled) setSolanaWallet({ address, providerName: 'Solana wallet' });
      }
    })();
    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    const provider = getSolanaProvider();
    if (!provider?.on) return undefined;
    const handler = (pubkey) => {
      setSolanaWallet(pubkey ? { address: pubkey.toBase58(), providerName: 'Solana wallet' } : null);
    };
    try { provider.on('accountChanged', handler); } catch { return undefined; }
    return () => { try { provider.off?.('accountChanged', handler); } catch { /* noop */ } };
  }, []);

  const handleConnectEvm = useCallback(async (riftChain) => {
    try {
      const result = await connectEvm(riftChain);
      setEvmWallet(result);
      addToast({ type: 'success', message: `EVM wallet connected: ${result.address.slice(0, 6)}…${result.address.slice(-4)}` });
      return result;
    } catch (e) {
      addToast({ type: 'error', message: e.message });
      return null;
    }
  }, [addToast]);

  const handleConnectSolana = useCallback(async () => {
    try {
      const result = await connectSolana();
      setSolanaWallet(result);
      addToast({ type: 'success', message: `Solana wallet connected (${result.providerName})` });
      return result;
    } catch (e) {
      addToast({ type: 'error', message: e.message });
      return null;
    }
  }, [addToast]);

  /* ---------- source balance (for MAX button) ---------- */
  useEffect(() => {
    let cancelled = false;
    const mode = depositModeFor(fromAsset);
    const run = async () => {
      if (mode === 'evm' && evmWallet?.address) {
        const expected = getEvmChain(fromAsset.chain)?.id;
        if (expected && evmWallet.chainId && evmWallet.chainId !== expected) { setBalance(null); return; }
        setBalance((b) => ({ ...(b ?? {}), loading: true, assetId: fromId }));
        try {
          const value = await fetchEvmBalance(fromAsset.chain, evmWallet.address, fromAsset);
          if (!cancelled) setBalance({ value, assetId: fromId, loading: false });
        } catch { if (!cancelled) setBalance(null); }
      } else if (mode === 'solana' && solanaWallet?.address) {
        setBalance((b) => ({ ...(b ?? {}), loading: true, assetId: fromId }));
        try {
          const value = await fetchSolanaBalance(solanaWallet.address, fromAsset);
          if (!cancelled) setBalance({ value, assetId: fromId, loading: false });
        } catch { if (!cancelled) setBalance(null); }
      } else {
        setBalance(null);
      }
    };
    run();
    return () => { cancelled = true; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromId, evmWallet?.address, evmWallet?.chainId, solanaWallet?.address]);

  const maxAmount = useCallback(() => {
    if (!balance?.value || balance.assetId !== fromId) return;
    let value = balance.value;
    try {
      if (isNativeAsset(fromAsset)) {
        const decimals = fromAsset.decimals ?? 18;
        const reserve = fromAsset.chain === 'solana' ? '0.005' : '0.002';
        const base = decimalToBaseUnits(value, decimals);
        const reserveBase = decimalToBaseUnits(reserve, decimals);
        const net = base > reserveBase ? base - reserveBase : 0n;
        value = baseUnitsToDecimalString(net, decimals);
      }
    } catch { /* keep raw balance */ }
    if (compareDecimalStrings(value, '0') <= 0) {
      addToast({ type: 'info', message: 'Balance is too small to leave room for gas/fees.' });
      return;
    }
    setAmount(value);
  }, [balance, fromId, fromAsset, addToast]);

  /* ---------- quoting ---------- */
  const fetchQuote = useCallback(async (mode, { from, to, amt } = {}) => {
    const seq = (quoteSeq.current += 1);
    const f = from ?? fromId;
    const t = to ?? toId;
    const a = amt ?? amount;
    setQuoteLoading(true);
    setQuoteError(null);
    try {
      const result = await createQuote({ from: f, to: t, amount_in: a.trim(), quote_mode: mode, integrator_id: 'swapper' });
      if (seq !== quoteSeq.current) return null;
      setQuote(result);
      setQuoteMode(result?.quote_mode ?? mode);
      if (result?.id) awardXp(XP_AWARDS.quote, 'awardedQuoteIds', result.id);
      return result;
    } catch (e) {
      if (seq !== quoteSeq.current) return null;
      setQuote(null);
      setQuoteError(friendlyError(e));
      return null;
    } finally {
      if (seq === quoteSeq.current) setQuoteLoading(false);
    }
  }, [fromId, toId, amount, awardXp]);

  useEffect(() => {
    if (!isValidAmountString(amount)) { setQuote(null); setQuoteError(null); setQuoteLoading(false); return; }
    if (fromId.toLowerCase() === toId.toLowerCase()) {
      setQuote(null);
      setQuoteError({ title: 'Same asset', message: 'Pick a different destination — swapping a token for itself goes nowhere.', retryable: false });
      setQuoteLoading(false);
      return;
    }
    const timer = setTimeout(() => { fetchQuote('fast'); }, 650);
    return () => clearTimeout(timer);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fromId, toId, amount, quoteNonce]);

  /* ---------- orders ---------- */
  const updateOrder = useCallback((localId, patch) => {
    setOrders((prev) => prev.map((o) => (o.localId === localId ? { ...o, ...patch } : o)));
  }, []);

  const buildLocalOrder = useCallback((resp, q) => {
    const fromA = assetById(resp.from ?? fromId);
    const toA = assetById(resp.to ?? toId);
    return {
      localId: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
      orderId: resp.id,
      quoteId: resp.quote_id ?? q?.id ?? null,
      fromId: resp.from ?? fromId,
      toId: resp.to ?? toId,
      fromKind: fromA?.kind ?? null,
      toKind: toA?.kind ?? null,
      amountIn: resp.amount_in ?? amount,
      amountOut: resp.amount_out ?? null,
      estimatedOut: q?.estimated_amount_out ?? null,
      hopCount: (q?.route ?? []).filter((s) => s.type === 'venue').length,
      status: resp.status ?? 'awaiting_deposit',
      depositAddress: resp.deposit_address,
      depositDeadline: resp.deposit_deadline ?? null,
      depositTx: resp.deposit_tx ?? null,
      payoutTx: resp.payout_tx ?? null,
      toAddress: resp.to_address ?? null,
      refundAddress: resp.refund_address ?? null,
      createdAt: Date.now(),
      xpAwardedDelivered: false,
    };
  }, [assetById, fromId, toId, amount]);

  const applyOrderResponse = useCallback((localRecord, resp) => {
    const prevStatus = localRecord.status;
    const patch = {
      status: resp.status ?? localRecord.status,
      amountOut: resp.amount_out ?? localRecord.amountOut,
      payoutTx: resp.payout_tx ?? localRecord.payoutTx,
      depositTx: resp.deposit_tx ?? localRecord.depositTx,
      refundAddress: resp.refund_address ?? localRecord.refundAddress,
      integratorFee: resp.integrator_fee ?? localRecord.integratorFee,
    };
    if (resp.status === 'delivered' && prevStatus !== 'delivered' && !localRecord.xpAwardedDelivered) {
      patch.xpAwardedDelivered = true;
      const xp = deliveredXpFor({ ...localRecord, ...patch });
      awardXp(xp, 'awardedOrderIds', `delivered:${localRecord.orderId}`);
      fireConfetti();
      addToast({
        type: 'success',
        message: `Delivered! ${formatAmountDisplay(patch.amountOut, 6)} arrived. +${xp} XP`,
      });
    } else if (resp.status === 'refunded' && prevStatus !== 'refunded') {
      addToast({ type: 'info', message: 'That order was refunded to the refund address.' });
    } else if ((resp.status === 'frozen' || resp.status === 'underfunded') && prevStatus !== resp.status) {
      addToast({ type: 'error', message: `${resp.status === 'frozen' ? 'Order frozen' : 'Order underfunded'} — contact Rift support from rift.trade with your order id.` });
    }
    setOrders((prev) => prev.map((o) => (o.localId === localRecord.localId ? { ...o, ...patch } : o)));
  }, [awardXp, addToast]);

  const pollOrder = useCallback(async (orderId) => {
    const record = ordersRef.current.find((o) => o.orderId === orderId);
    if (!record) return;
    try {
      const resp = await getOrder(orderId);
      applyOrderResponse(record, resp);
    } catch {
      // transient poll errors are silent; the loop retries with backoff spacing
    }
  }, [applyOrderResponse]);

  // Central polling loop: every 9s, sequential (rift.js spacing protects rate limits).
  useEffect(() => {
    let cancelled = false;
    const tick = async () => {
      const active = ordersRef.current.filter((o) => !isTerminalStatus(o.status));
      for (const o of active) {
        if (cancelled) return;
        await pollOrder(o.orderId);
      }
    };
    const initial = setTimeout(tick, 3000);
    const interval = setInterval(tick, 9000);
    return () => { cancelled = true; clearTimeout(initial); clearInterval(interval); };
  }, [pollOrder]);

  const handleCreateOrder = useCallback(async ({ to_address, refund_address }) => {
    if (!quote?.id) return;
    setCreatingOrder(true);
    setReviewError(null);
    try {
      const resp = await createOrder({ quote_id: quote.id, to_address, ...(refund_address ? { refund_address } : {}) });
      const local = buildLocalOrder(resp, quote);
      setOrders((prev) => [local, ...prev].slice(0, 50));
      awardXp(XP_AWARDS.orderCreated, 'awardedOrderIds', `created:${resp.id}`);
      setDetailLocalId(local.localId);
      setDepositOpen(true);
      setReviewOpen(false);
      addToast({ type: 'success', message: 'Order created! Send the deposit to start the quest.' });
      setTimeout(() => {
        document.getElementById('deposit-panel')?.scrollIntoView({ behavior: 'smooth', block: 'center' });
      }, 250);
    } catch (e) {
      const friendly = friendlyError(e);
      setReviewError(friendly);
      if (e.status === 410) setQuote(null);
    } finally {
      setCreatingOrder(false);
    }
  }, [quote, buildLocalOrder, awardXp, addToast]);

  const handleDepositSent = useCallback((localId, txHash, txUrl) => {
    updateOrder(localId, { depositTx: txHash, depositTxUrl: txUrl ?? null });
    const record = ordersRef.current.find((o) => o.localId === localId);
    if (record) setTimeout(() => pollOrder(record.orderId), 4000);
  }, [updateOrder, pollOrder]);

  const handleAttachTx = useCallback(async (order, tx) => {
    try {
      const result = await findOrdersByDeposit(tx);
      const found = result?.orders ?? [];
      if (!found.length) {
        addToast({ type: 'info', message: 'Rift hasn\u2019t seen that transaction paying a deposit address yet — keep the tx handy, Swapper will keep looking when you poll. (A BTC fee-bump replaces the txid; attach the new one if that happens.)' });
        updateOrder(order.localId, { depositTx: tx, depositTxUrl: explorerTxUrl(order.fromId.split('.')[0], tx) });
        return true;
      }
      const match = found.find((o) => o.id === order.orderId) ?? found[0];
      if (match.id === order.orderId) {
        updateOrder(order.localId, { depositTx: tx, depositTxUrl: explorerTxUrl(order.fromId.split('.')[0], tx) });
        addToast({ type: 'success', message: 'Deposit transaction attached — tracking your order.' });
        pollOrder(order.orderId);
      } else {
        // A known deposit tx for a different order: track that one locally too.
        const local = buildLocalOrder(match, null);
        setOrders((prev) => [local, ...prev].slice(0, 50));
        setDetailLocalId(local.localId);
        setDepositOpen(true);
        addToast({ type: 'success', message: 'Found the order funded by that transaction — now tracking it.' });
        pollOrder(match.id);
      }
      return true;
    } catch (e) {
      const f = friendlyError(e);
      addToast({ type: 'error', message: `${f.title}: ${f.message}` });
      return false;
    }
  }, [buildLocalOrder, updateOrder, pollOrder, addToast]);

  /* ---------- derived UI state ---------- */
  const activeOrder = orders.find((o) => !isTerminalStatus(o.status)) ?? null;
  const detailOrder = orders.find((o) => o.localId === detailLocalId) ?? activeOrder ?? orders[0] ?? null;
  const detailFromAsset = detailOrder ? assetById(detailOrder.fromId) : null;
  const fromMode = depositModeFor(fromAsset);
  const expectedChainId = getEvmChain(fromAsset?.chain)?.id;

  const uncertainChainHint = (chain) => destinationHint(chain);

  const handleSelectAsset = (target, asset) => {
    if (target === 'from') {
      if (asset.id.toLowerCase() === toId.toLowerCase()) setToId(fromId);
      setFromId(asset.id);
    } else {
      if (asset.id.toLowerCase() === fromId.toLowerCase()) setFromId(toId);
      setToId(asset.id);
    }
    setQuote(null);
    setQuoteError(null);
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

  return (
    <div className="app-shell">
      {/* ---------- header ---------- */}
      <header className="topbar">
        <div className="logo-wrap">
          <div className="logo-sticker">SWAPPER</div>
          <div className="logo-sub">Swap anything.<br />Anywhere.</div>
        </div>
        <XpHud xp={game.xp} stats={stats} />
      </header>

      {/* ---------- marquee ---------- */}
      <div className="marquee" aria-hidden="true">
        <div className="marquee-track">
          {[0, 1].map((dup) => (
            <span key={dup}>
              {MARQUEE_ITEMS.map((item, i) => (
                <span key={i}>{item} ✦ </span>
              ))}
            </span>
          ))}
        </div>
      </div>

      {/* ---------- hero ---------- */}
      <div className="hero">
        <div className="hero-floaters" aria-hidden="true">
          <motion.span className="hero-floater" style={{ left: '6%', top: '18%' }} animate={{ y: [0, -14, 0], rotate: [-6, 4, -6] }} transition={{ repeat: Infinity, duration: 4 }}>
            <TokenBadge asset={assetById('ethereum.eth')} size={64} />
          </motion.span>
          <motion.span className="hero-floater" style={{ right: '7%', top: '10%' }} animate={{ y: [0, 12, 0], rotate: [5, -5, 5] }} transition={{ repeat: Infinity, duration: 5 }}>
            <TokenBadge asset={assetById('solana.sol')} size={64} />
          </motion.span>
          <motion.span className="hero-floater" style={{ left: '14%', bottom: '2%' }} animate={{ y: [0, -9, 0] }} transition={{ repeat: Infinity, duration: 3.4 }}>
            <TokenBadge asset={assetById('bitcoin.btc')} size={52} />
          </motion.span>
          <motion.span className="hero-floater" style={{ right: '15%', bottom: '0%' }} animate={{ y: [0, 10, 0] }} transition={{ repeat: Infinity, duration: 4.4 }}>
            <TokenBadge asset={assetById('base.usdc')} size={52} />
          </motion.span>
        </div>
        <h1>Swap <span className="hero-hl">anything.</span><br />Anywhere.</h1>
        <p>
          One quest, every chain. Get a live quote across 30+ venues, send one deposit,
          and Rift&apos;s execution engine delivers — BTC to stocks, stables to vaults, Solana to Base.
        </p>
        <div className="hazard-stripes" aria-hidden="true" />
      </div>

      {/* ---------- main ---------- */}
      <main className="main-grid">
        <section className="swap-card" aria-label="Swap">
          <div className="swap-card-glow" aria-hidden="true" />
          {/* FROM */}
          <div className="asset-field-label">
            <span><span className="sticker sticker-orange">YOU SEND</span></span>
            {balance?.value && balance.assetId === fromId ? (
              <span className="balance-chip">
                {balance.loading ? '…' : `${formatAmountDisplay(balance.value, 6)} ${fromAsset?.ticker} available`}
              </span>
            ) : null}
          </div>
          <div className="asset-field">
            <button type="button" className="asset-pick-btn" onClick={() => setPickerTarget('from')} aria-label={`Choose token to send, current: ${fromAsset?.ticker}`}>
              <TokenBadge asset={fromAsset} size={52} />
              <span className="asset-pick-text">
                <span className="asset-ticker">{fromAsset?.ticker} ▾</span>
                <span className="asset-chain-name"><NetworkBadge chain={fromAsset?.chain} size={16} /> {CHAIN_META[fromAsset?.chain]?.name}</span>
              </span>
            </button>
            <div className="amount-side">
              <input
                className="amount-input"
                value={amount}
                onChange={(e) => setAmount(sanitizeAmountInput(e.target.value))}
                placeholder="0.0"
                inputMode="decimal"
                aria-label={`Amount of ${fromAsset?.ticker} to send`}
              />
              {balance?.value && balance.assetId === fromId ? (
                <button type="button" className="max-btn" onClick={maxAmount}>MAX</button>
              ) : null}
            </div>
          </div>
          <div className="amount-presets" aria-label="Amount presets">
            {['0.01', '0.1', '1', '10', '100'].map((p) => (
              <button key={p} type="button" className="preset-chip" onClick={() => setAmount(p)}>{p}</button>
            ))}
          </div>

          {/* FLIP */}
          <div className="flip-row">
            <motion.button
              type="button"
              className="flip-btn"
              aria-label="Flip swap direction"
              onClick={() => { setFromId(toId); setToId(fromId); setQuote(null); setQuoteError(null); }}
              whileTap={{ rotate: 180, scale: 0.92 }}
            >
              ⇅
            </motion.button>
          </div>

          {/* TO */}
          <div className="asset-field-label">
            <span><span className="sticker sticker-lime">YOU RECEIVE ≈</span></span>
            <span className="balance-chip">{uncertainChainHint(toAsset?.chain)}</span>
          </div>
          <div className="asset-field">
            <button type="button" className="asset-pick-btn" onClick={() => setPickerTarget('to')} aria-label={`Choose token to receive, current: ${toAsset?.ticker}`}>
              <TokenBadge asset={toAsset} size={52} />
              <span className="asset-pick-text">
                <span className="asset-ticker">{toAsset?.ticker} ▾</span>
                <span className="asset-chain-name"><NetworkBadge chain={toAsset?.chain} size={16} /> {CHAIN_META[toAsset?.chain]?.name}</span>
              </span>
            </button>
            <span className={`est-out ${quote?.estimated_amount_out ? '' : 'est-out-empty'}`}>
              {quoteLoading ? '…' : quote?.estimated_amount_out ? formatAmountDisplay(quote.estimated_amount_out, 8) : '0.0'}
            </span>
          </div>

          {/* wallet strip (source-chain aware) */}
          <div className="wallet-strip">
            {fromMode === 'evm' ? (
              evmWallet?.address ? (
                <>
                  <NetworkBadge chain={fromAsset.chain} size={26} />
                  <span>
                    <strong>{fromAsset.ticker} wallet:</strong> <code>{evmWallet.address.slice(0, 6)}…{evmWallet.address.slice(-4)}</code>
                    {expectedChainId && evmWallet.chainId && evmWallet.chainId !== expectedChainId
                      ? <> · wrong network for {CHAIN_META[fromAsset.chain]?.name} — <button type="button" className="preset-chip" onClick={() => handleConnectEvm(fromAsset.chain)}>Switch</button></>
                      : null}
                  </span>
                </>
              ) : (
                <>
                  <span><strong>Send from an EVM wallet on {CHAIN_META[fromAsset.chain]?.name}.</strong> Connect once — deposits sign in-app.</span>
                  <button type="button" className="btn-brutal btn-small btn-primary" onClick={() => handleConnectEvm(fromAsset.chain)}>Connect EVM wallet</button>
                </>
              )
            ) : fromMode === 'solana' ? (
              solanaWallet?.address ? (
                <span><strong>Solana wallet:</strong> <code>{solanaWallet.address.slice(0, 6)}…{solanaWallet.address.slice(-4)}</code> ({solanaWallet.providerName})</span>
              ) : (
                <>
                  <span><strong>Send from a Solana wallet.</strong> Phantom/Solflare connect in one click.</span>
                  <button type="button" className="btn-brutal btn-small btn-primary" onClick={handleConnectSolana}>Connect Solana wallet</button>
                </>
              )
            ) : (
              <span>
                <strong>{CHAIN_META[fromAsset.chain]?.name} deposits are guided:</strong> Swapper shows a deposit address + QR and tracks the order — you send from your own {fromAsset.chain === 'bitcoin' ? 'Bitcoin' : 'Hyperliquid'} wallet.
              </span>
            )}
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
            onReview={() => { setReviewError(null); setReviewOpen(true); }}
            onRequoteOptimal={() => fetchQuote('optimal')}
            onRetry={() => setQuoteNonce((n) => n + 1)}
          />

          <div className="safety-note">
            <span aria-hidden="true">★</span>
            <span>
              <strong>House rules:</strong> Swapper never asks for your seed phrase or private key — wallets sign, keys stay yours.
              Deposits are irreversible, so the final send always gets an explicit confirmation. Quotes re-price at execution; there is no slippage knob.
            </span>
          </div>
        </section>

        {/* ---------- side column ---------- */}
        <div className="side-stack">
          <QuestTracker
            order={detailOrder}
            fromAsset={detailOrder ? assetById(detailOrder.fromId) : null}
            toAsset={detailOrder ? assetById(detailOrder.toId) : null}
            onOpenDeposit={(localId) => { setDetailLocalId(localId); setDepositOpen(true); }}
          />

          <AnimatePresence>
            {depositOpen && detailOrder ? (
              <DepositPanel
                key={detailOrder.localId}
                order={detailOrder}
                fromAsset={detailFromAsset}
                evmWallet={evmWallet}
                solanaWallet={solanaWallet}
                onConnectEvm={handleConnectEvm}
                onConnectSolana={handleConnectSolana}
                onDepositSent={handleDepositSent}
                onAttachTx={handleAttachTx}
                onPollNow={pollOrder}
                onToast={addToast}
                onClose={() => setDepositOpen(false)}
              />
            ) : null}
          </AnimatePresence>

          <HistoryList
            orders={orders}
            assetsById={assetById}
            onOpen={(localId) => { setDetailLocalId(localId); setDepositOpen(true); }}
          />

          <Achievements stats={stats} />
        </div>
      </main>

      <footer className="app-footer">
        <p className="footer-sticker-line">Swapper ★ Built on Rift — 0 added fees ★ Your keys, your coins</p>
        <p className="fine-print">
          Swapper is a front-end for the Rift Router API (api.rift.trade). Orders execute inside Rift&apos;s
          TEE execution engine across its integrated venues. Always confirm addresses before sending deposits —
          on-chain transfers cannot be reversed. XP and achievements are cosmetic and stored only in this browser.
        </p>
      </footer>

      {/* ---------- modals ---------- */}
      <AnimatePresence>
        {pickerTarget ? (
          <AssetPicker
            key={`picker-${pickerTarget}`}
            title={pickerTarget === 'from' ? 'You send — pick a fighter' : 'You receive — pick a prize'}
            assets={allAssets}
            selectedId={pickerTarget === 'from' ? fromId : toId}
            onSelect={(asset) => handleSelectAsset(pickerTarget, asset)}
            onClose={() => setPickerTarget(null)}
            onAddCustom={(asset) => setCustomAssets((prev) => [...prev.filter((a) => a.id.toLowerCase() !== asset.id.toLowerCase()), asset])}
          />
        ) : null}
        {reviewOpen && quote ? (
          <ReviewModal
            key={`review-${quote.id}`}
            quote={quote}
            fromAsset={fromAsset}
            toAsset={toAsset}
            amount={amount}
            defaultToAddress={defaultDestination()}
            defaultRefundAddress={defaultRefund()}
            onClose={() => setReviewOpen(false)}
            onConfirm={handleCreateOrder}
            creating={creatingOrder}
            error={reviewError}
          />
        ) : null}
      </AnimatePresence>

      {/* ---------- toasts ---------- */}
      <div className="toast-stack" aria-live="polite">
        <AnimatePresence>
          {toasts.map((t) => (
            <motion.div
              key={t.id}
              className={`toast toast-${t.type}`}
              initial={{ x: 120, opacity: 0, rotate: 3 }}
              animate={{ x: 0, opacity: 1, rotate: -1 }}
              exit={{ x: 120, opacity: 0 }}
              transition={{ type: 'spring', stiffness: 300, damping: 26 }}
            >
              {t.message}
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
    </div>
  );
}
