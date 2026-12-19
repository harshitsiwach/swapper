import React, { useLayoutEffect, useRef, useState } from 'react';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META } from '../lib/assets.js';
import { isValidDestination, destinationHint } from '../lib/addresses.js';
import { TokenBadge, NetworkBadge } from './Icon.jsx';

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
  const [toAddress, setToAddress] = useState(defaultToAddress ?? '');
  const [refundAddress, setRefundAddress] = useState(defaultRefundAddress ?? '');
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
    <dialog ref={dialog} className="modal-card review-card" aria-label="Review swap"
      onCancel={event => { event.preventDefault(); if (!creating) onClose(); }}>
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
        {seconds > 0 ? <p className="fine-print">Optimal quote / {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, '0')} left.
          Rift re-prices at execution. Your wallet pays gas separately.</p> :
          <p role="alert" className="warning-text">Quote expired. Close review and get a fresh optimal quote.</p>}

        <label className="field-label" htmlFor="review-to">
          Destination address — on {CHAIN_META[toAsset.chain]?.name}
          <span className="field-hint">{destinationHint(toAsset.chain)}. Rift delivers to exactly this address; transfers can&apos;t be reversed.</span>
        </label>
        <input
          id="review-to"
          className={`field-input ${toAddress && !toValid ? 'field-input-error' : ''}`}
          disabled={creating}
          aria-invalid={!!toAddress && !toValid}
          autoCapitalize="off"
          value={toAddress}
          onChange={(e) => setToAddress(e.target.value)}
          placeholder={destinationHint(toAsset.chain)}
          autoComplete="off"
          spellCheck={false}
        />
        {toAddress && !toValid ? <p className="field-error">Check the {CHAIN_META[toAsset.chain]?.name} destination address.</p> : null}

        <label className="field-label" htmlFor="review-refund">
          Refund address — on {CHAIN_META[fromAsset.chain]?.name} <span className="optional-tag">optional</span>
          <span className="field-hint">Where funds return if the route fails. Blank = back to whoever sent the deposit{fromAsset.chain === 'bitcoin' ? ' (dangerous from exchanges — set this explicitly!)' : ''}.</span>
        </label>
        <input
          id="review-refund"
          className={`field-input ${!refundValid ? 'field-input-error' : ''}`}
          disabled={creating}
          aria-invalid={!refundValid}
          autoCapitalize="off"
          value={refundAddress}
          onChange={(e) => setRefundAddress(e.target.value)}
          placeholder={destinationHint(fromAsset.chain)}
          autoComplete="off"
          spellCheck={false}
        />
        {!refundValid ? <p className="field-error">Refund addresses must be on {CHAIN_META[fromAsset.chain]?.name}.</p> : null}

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
            {creating ? 'Creating order…' : 'Create order →'}
          </button>
        </div>
    </dialog>
  );
}
