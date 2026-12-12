import React from 'react';
import { motion } from 'framer-motion';
import { formatAmountDisplay } from '../lib/amount.js';
import { TokenBadge } from './Icon.jsx';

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

export function QuestTracker({ order, fromAsset, toAsset, onOpenDeposit }) {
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
        <span className="quest-route-text">
          {formatAmountDisplay(order.amountIn, 6)} {fromAsset?.ticker}
          {' → '}
          {order.amountOut ? `${formatAmountDisplay(order.amountOut, 6)} ` : '≈ '}
          {toAsset?.ticker}
        </span>
        <TokenBadge asset={toAsset} size={36} />
      </div>

      <div className={`quest-status quest-${order.status}`} role="status">
        {statusPill(order.status)}
      </div>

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
      ) : (
        <p className="fine-print">Polling Rift every few seconds. Keep this tab open or come back anytime — progress is saved locally.</p>
      )}

      <code className="quest-order-id" title={order.orderId}>order {order.orderId}</code>

      <button type="button" className="btn-brutal btn-small btn-grow" onClick={() => onOpenDeposit(order.localId)}>
        {order.status === 'awaiting_deposit' ? 'Open deposit panel' : 'View details'}
      </button>
    </section>
  );
}

export function HistoryList({ orders, assetsById, onOpen }) {
  if (!orders?.length) {
    return (
      <section className="panel history-panel" aria-label="Swap history">
        <h3 className="panel-title"><span className="sticker sticker-yellow">QUEST LOG</span></h3>
        <p className="panel-empty">Your finished and in-flight swaps will be stamped here.</p>
      </section>
    );
  }
  return (
    <section className="panel history-panel" aria-label="Swap history">
      <h3 className="panel-title"><span className="sticker sticker-yellow">QUEST LOG</span></h3>
      <ul className="history-list">
        {orders.map((o) => {
          const from = assetsById(o.fromId);
          const to = assetsById(o.toId);
          return (
            <li key={o.localId}>
              <button type="button" className="history-item" onClick={() => onOpen(o.localId)}>
                <span className="history-icons">
                  <TokenBadge asset={from} size={30} />
                  <span aria-hidden="true">→</span>
                  <TokenBadge asset={to} size={30} />
                </span>
                <span className="history-main">
                  <strong>
                    {formatAmountDisplay(o.amountIn, 6)} {from?.ticker} → {o.amountOut ? `${formatAmountDisplay(o.amountOut, 6)} ` : '≈ '}{to?.ticker}
                  </strong>
                  <span>{new Date(o.createdAt).toLocaleString()}</span>
                </span>
                <span className={`status-pill status-${o.status}`}>{statusPill(o.status)}</span>
              </button>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
