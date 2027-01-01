import React, { useLayoutEffect, useRef, useState } from 'react';
import { motion } from 'framer-motion';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META } from '../lib/assets.js';
import { recoveryReference } from '../lib/orders.js';
import { LiveMode } from '../lib/tradingMode.js';
import { TokenBadge } from './Icon.jsx';
import { OrderRoute } from './TradeRoute.jsx';

const STEPS = [
  { key: 'awaiting_deposit', label: 'Deposit', icon: '◎' },
  { key: 'funded', label: 'Funded', icon: '⬢' },
  { key: 'executing', label: 'Swapping', icon: '⚡' },
  { key: 'delivered', label: 'Delivered', icon: '★' },
];

const STATUS_LABEL = {
  awaiting_deposit: 'Waiting for deposit',
  funded: 'Deposit seen',
  underfunded: 'Underfunded',
  executing: 'Executing route',
  delivered: 'Delivered!',
  refunded: 'Refunded',
  expired: 'Expired',
  frozen: 'Frozen — needs support',
};

export function statusPill(status) {
  return STATUS_LABEL[status] ?? status;
}

function routeLabel(order, from, to) {
  const sent = `${formatAmountDisplay(order.amountIn, 6)} ${from?.ticker}`;
  if (order.status === 'refunded') {
    const refund = order.amountOut ? ` / ${formatAmountDisplay(order.amountOut, 6)} ${from?.ticker} returned` : '';
    return `${sent} → ${to?.ticker}${refund}`;
  }
  const received = order.amountOut ? `${formatAmountDisplay(order.amountOut, 6)} ` : '';
  return `${sent} → ${received}${to?.ticker}`;
}

export function QuestTracker({ order, fromAsset, toAsset, onOpenDeposit, online, busy, showRoute }) {
  const live = React.useContext(LiveMode);
  if (!order) {
    return (
      <section className="panel quest-panel" aria-label="Current quest">
        <h3 className="panel-title"><span className="sticker sticker-purple">CURRENT QUEST</span></h3>
        <p className="panel-empty">No active quest. Create a swap and it will appear here as a level map.</p>
      </section>
    );
  }

  const stepIdx = STEPS.findIndex((s) => s.key === order.status);
  const isBadEnd = ['refunded', 'expired', 'frozen', 'underfunded'].includes(order.status);

  return (
    <section className="panel quest-panel" aria-label="Current quest">
      <h3 className="panel-title"><span className="sticker sticker-purple">CURRENT QUEST</span></h3>
      <div className="quest-route">
        <TokenBadge asset={fromAsset} size={36} />
        <span className="quest-route-text">{routeLabel(order, fromAsset, toAsset)}</span>
        <TokenBadge asset={toAsset} size={36} />
      </div>

      <div className={`quest-status quest-${order.status}`} role="status">
        {statusPill(order.status)}
      </div>

      {showRoute && <OrderRoute order={order} />}
      <div className="quest-map" aria-hidden="true">
        {STEPS.map((s, i) => {
          const done = stepIdx >= i || order.status === 'delivered';
          const current = stepIdx === i;
          return (
            <React.Fragment key={s.key}>
              {i > 0 ? <span className={`quest-link ${done ? 'quest-link-done' : ''}`} /> : null}
              <motion.span
                className={`quest-node ${done ? 'quest-node-done' : ''} ${current ? 'quest-node-current' : ''}`}
                animate={current ? { scale: [1, 1.15, 1] } : { scale: 1 }}
                transition={current ? { repeat: Infinity, duration: 1.4 } : {}}
                title={s.label}
              >
                {s.icon}
                <span className="quest-node-label">{s.label}</span>
              </motion.span>
            </React.Fragment>
          );
        })}
      </div>

      {isBadEnd ? (
        <p className="fine-print">
          {order.status === 'underfunded' || order.status === 'frozen'
            ? 'Reach out to Rift support via rift.trade with this order id — Swapper cannot unfreeze it.'
            : 'This quest ended. Your history keeps the full story.'}
        </p>
      ) : order.status !== 'delivered' && (
        <p className="fine-print">{!online ? 'Last saved status. Reconnect to check with Rift.' : order.checkFailed ?
          'Waiting for a fresh status from Rift. Do not send funds yet.' : 'Checking with Rift. Progress is saved on this device.'}</p>
      )}

      <code className="quest-order-id" title={order.orderId}>order {order.orderId}</code>

      <button type="button" className="btn-brutal btn-small btn-grow" disabled={busy} onClick={() => onOpenDeposit(order.localId)}>
        {live && online && order.status === 'awaiting_deposit' && !order.trackingOnly && !order.submittedTx && !order.depositTx
          ? 'Open deposit panel' : 'View details'}
      </button>
    </section>
  );
}

function RecoveryDialog({ onLookup, onTrack, onClose, online }) {
  const dialog = useRef(null);
  const lookup = useRef(null);
  const [input, setInput] = useState('');
  const [busy, setBusy] = useState(false);
  const [matches, setMatches] = useState(null);
  const [error, setError] = useState('');
  const reference = recoveryReference(input);
  useLayoutEffect(() => {
    const node = dialog.current;
    node.showModal();
    return () => { lookup.current?.abort(); node.close(); };
  }, []);

  async function search(event) {
    event.preventDefault();
    if (!online || lookup.current || !reference) return;
    const controller = new AbortController();
    lookup.current = controller;
    setBusy(true);
    setMatches(null);
    setError('');
    try {
      const rows = await onLookup(reference, controller.signal);
      if (!controller.signal.aborted) setMatches(rows);
    } catch (problem) {
      if (!controller.signal.aborted) setError(problem.status === 404 ? 'No order found. Check the ID.' :
        problem.status == null && problem.name === 'Error' ? problem.message : 'Could not check Rift. Try again.');
    } finally {
      lookup.current = null;
      if (!controller.signal.aborted) setBusy(false);
    }
  }

  function track(row) {
    try {
      onTrack(row);
      onClose();
    } catch (problem) { setError(problem.message); }
  }

  return (
    <dialog ref={dialog} className="modal-card review-card recovery-card" aria-labelledby="recover-title"
      onCancel={event => { event.preventDefault(); onClose(); }}>
      <div className="modal-head">
        <h2 id="recover-title">Recover a swap</h2>
        <button type="button" className="btn-brutal btn-icon" aria-label="Close recovery" onClick={onClose}>&times;</button>
      </div>
      <p>Look up a swap on Rift. Choose a result to save it here for tracking only. Recovery never requests a payment.</p>
      {!online && <p role="status">Reconnect to check this reference.</p>}
      <form onSubmit={search} aria-busy={busy}>
        <label className="field-label" htmlFor="recover-id">Order ID or deposit transaction</label>
        <input id="recover-id" className="field-input" type="text" value={input} autoComplete="off" autoCapitalize="off"
          spellCheck={false} disabled={busy} maxLength={100} aria-invalid={!!input && !reference} aria-describedby="recover-hint"
          onChange={event => { setInput(event.target.value); setError(''); setMatches(null); }} />
        <p id="recover-hint" className={input && !reference ? 'field-error' : 'field-hint'}>
          Enter the full order ID, EVM hash, Bitcoin txid or Solana signature.
        </p>
        <div className="modal-actions">
          <button type="button" className="btn-brutal" onClick={onClose}>Cancel</button>
          <button type="submit" disabled={!reference || busy || !online} className="btn-brutal btn-primary btn-grow">
            {busy ? 'Checking Rift...' : 'Find swap'}
          </button>
        </div>
      </form>
      {error && <p className="field-error" role="alert">{error}</p>}
      {matches && <p role="status">{matches.length ? 'Check the pair, date and full recipient. Track only the order you recognize.' :
        'Not seen yet. Check the reference and try again later. Do not send another deposit.'}</p>}
      {matches?.map(row => <div key={row.id} className="recovery-match">
        <strong>{formatAmountDisplay(row.amount_in, 100)} {row.from} &rarr; {row.to}</strong>
        <span>{statusPill(row.status)} / {new Date(row.created_at).toLocaleString()}</span>
        <span>Recipient: <code>{row.to_address}</code></span>
        <span>Order: <code>{row.id}</code></span>
        <button type="button" className="btn-brutal btn-cyan" disabled={!online} onClick={() => track(row)}>Track this swap</button>
      </div>)}
    </dialog>
  );
}

export function HistoryList({ orders, assetsById, onOpen, busy, online, onLookup, onTrack, compact }) {
  const [recovering, setRecovering] = useState(false);
  const recovery = <>
    <button type="button" className={compact ? 'recover-link' : 'btn-brutal btn-small'}
      disabled={busy || !online} onClick={() => setRecovering(true)}>Recover a swap</button>
    {recovering && <RecoveryDialog online={online} onLookup={onLookup} onTrack={onTrack} onClose={() => setRecovering(false)} />}
  </>;
  if (compact) return <aside className="swap-links" aria-label="Swap shortcuts">
    <a href="#practice">Try a practice swap</a>
    {recovery}
  </aside>;
  return (
    <section className="panel history-panel" aria-label="Swap history">
      <div className="panel-head-row">
        <h3 className="panel-title">Swap history</h3>
        {recovery}
      </div>
      {!orders?.length ? <p className="panel-empty">Create a swap or recover one with its order ID.</p> :
      <ul className="history-list">
        {orders.map((o) => {
          const from = assetsById(o.fromId);
          const to = assetsById(o.toId);
          return (
            <li key={o.localId}>
              <button type="button" className="history-item" disabled={busy} onClick={() => onOpen(o.localId)}>
                <span className="history-icons">
                  <TokenBadge asset={from} size={30} />
                  <span aria-hidden="true">→</span>
                  <TokenBadge asset={to} size={30} />
                </span>
                <span className="history-main">
                  <strong>{routeLabel(o, from, to)}</strong>
                  <span>{CHAIN_META[from.chain].name} &rarr; {CHAIN_META[to.chain].name}</span>
                  {o.trackingOnly && <span>Tracking only</span>}
                  <span>{new Date(o.createdAt).toLocaleString()}</span>
                </span>
                <span className={`status-pill status-${o.status}`}>{statusPill(o.status)}</span>
              </button>
            </li>
          );
        })}
      </ul>}
    </section>
  );
}
