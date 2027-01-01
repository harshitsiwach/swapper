import React, { useLayoutEffect, useRef, useState } from 'react';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META } from '../lib/assets.js';
import { isValidDestination, destinationHint } from '../lib/addresses.js';
import { contacts } from '../lib/shortcuts.js';
import { STORAGE_KEYS } from '../lib/store.js';
import { useLocal } from '../lib/useLocal.js';
import { LiveMode } from '../lib/tradingMode.js';
import { AddressField } from './AddressField.jsx';
import { TokenBadge, NetworkBadge } from './Icon.jsx';
import { TradeRoute } from './TradeRoute.jsx';

/**
 * Final confirmation before POST /order binds the quote to addresses.
 * Nothing is sent on-chain here — order creation only reserves a deposit
 * address. The irreversible step (sending the deposit) happens afterwards
 * in the DepositPanel, with its own confirmation copy.
 */
export function ReviewModal({
  quote, fromAsset, toAsset, now, defaultToAddress, defaultRefundAddress,
  onClose, onConfirm, creating, error,
}) {
  const live = React.useContext(LiveMode);
  const [toAddress, setToAddress] = useState(defaultToAddress ?? '');
  const [refundAddress, setRefundAddress] = useState(defaultRefundAddress ?? '');
  const book = useLocal(STORAGE_KEYS.contacts, contacts, []);
  const dialog = useRef(null);
  useLayoutEffect(() => {
    const node = dialog.current;
    node.showModal();
    return () => node.close();
  }, []);

  const toValid = isValidDestination(toAsset.chain, toAddress.trim());
  const refundTrimmed = refundAddress.trim();
  const refundValid = refundTrimmed === '' || isValidDestination(fromAsset.chain, refundTrimmed);
  const seconds = Math.ceil((Date.parse(quote.expires_at) - now) / 1000);
  const canConfirm = toValid && refundValid && !creating && seconds > 0;

  const submit = () => {
    if (!canConfirm) return;
    onConfirm({
      to_address: toAddress.trim(),
      refund_address: refundTrimmed || undefined,
    });
  };

  return (
    <dialog ref={dialog} className="modal-card review-card" aria-label="Review swap" aria-busy={creating}
      onCancel={event => { event.preventDefault(); if (!creating && event.target === event.currentTarget) onClose(); }}>
        <div className="modal-head">
          <h2>Review swap</h2>
          <button type="button" className="btn-brutal btn-icon" disabled={creating} onClick={onClose} aria-label="Close review">✕</button>
        </div>

        <div className="review-summary">
          <div className="review-side">
            <TokenBadge asset={fromAsset} size={46} />
            <div>
              <strong>{formatAmountDisplay(quote.amount_in, 100)} {fromAsset.ticker}</strong>
              <span><NetworkBadge chain={fromAsset.chain} size={16} /> {CHAIN_META[fromAsset.chain]?.name} · you send</span>
            </div>
          </div>
          <span className="review-arrow" aria-hidden="true">&rarr;</span>
          <div className="review-side">
            <TokenBadge asset={toAsset} size={46} />
            <div>
              <strong>≈ {formatAmountDisplay(quote.estimated_amount_out, 100)} {toAsset.ticker}</strong>
              <span><NetworkBadge chain={toAsset.chain} size={16} /> {CHAIN_META[toAsset.chain]?.name} · you receive</span>
            </div>
          </div>
        </div>
        <div className="review-cost">
          <TradeRoute route={quote.route} to={quote.to} />
          <span>Execution cost: {formatAmountDisplay(quote.estimated_execution_cost, 100)} {toAsset.ticker} (already deducted).</span>
          {(fromAsset.custom || toAsset.custom) && <span>Check the custom pair: <code>{quote.from} to {quote.to}</code>.</span>}
        </div>
        {seconds > 0 ? <p className="fine-print">Optimal quote / {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, '0')} left.
          Rift re-prices at execution. Your wallet pays gas separately.</p> :
          <p role="alert" className="warning-text">Quote expired. Close review and get a fresh optimal quote.</p>}

        {!live ? <>
          <p>Paper preview only. Switch to Live in Profile &rarr; Settings for orders and deposits.</p>
          <button className="btn-brutal btn-primary" type="button" onClick={onClose}>Done</button>
        </> : <>
        <AddressField id="review-to" chain={toAsset.chain} value={toAddress} onChange={setToAddress}
          disabled={creating} book={book} invalid={!!toAddress && !toValid}
          error={`Check the ${CHAIN_META[toAsset.chain].name} destination address.`}>
          Destination address — on {CHAIN_META[toAsset.chain]?.name}
          <span className="field-hint">{destinationHint(toAsset.chain)}. Rift delivers to exactly this address; transfers can&apos;t be reversed.</span>
        </AddressField>

        <AddressField id="review-refund" chain={fromAsset.chain} value={refundAddress} onChange={setRefundAddress}
          disabled={creating} book={book} invalid={!refundValid}
          error={`Refund addresses must be on ${CHAIN_META[fromAsset.chain].name}.`}>
          Refund address — on {CHAIN_META[fromAsset.chain]?.name} <span className="optional-tag">optional</span>
          <span className="field-hint">Where funds return if the route fails. Blank = back to whoever sent the deposit{fromAsset.chain === 'bitcoin' ? ' (dangerous from exchanges — set this explicitly!)' : ''}.</span>
        </AddressField>

        {error ? (
          <div role="alert" className="quote-error review-error">
            <strong>{error.title}</strong>
            <p>{error.message}</p>
          </div>
        ) : null}

        <p className="fine-print">
          Creating the order reserves a fresh deposit address and binds this quote to it (10-minute quote window).
          No funds move yet — you&apos;ll review once more before sending the deposit.
        </p>

        <div className="modal-actions">
          <button type="button" className="btn-brutal" disabled={creating} onClick={onClose}>Not yet</button>
          <button
            type="button"
            className="btn-brutal btn-primary btn-grow"
            disabled={!canConfirm}
            onClick={submit}
          >
            {creating ? 'Creating order…' : <>Create order <span aria-hidden="true">&rarr;</span></>}
          </button>
        </div>
        </>}
    </dialog>
  );
}
