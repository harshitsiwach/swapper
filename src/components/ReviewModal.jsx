import React, { useState } from 'react';
import { motion } from 'framer-motion';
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
  quote, fromAsset, toAsset, amount, defaultToAddress, defaultRefundAddress,
  onClose, onConfirm, creating, error,
}) {
  const [toAddress, setToAddress] = useState(defaultToAddress ?? '');
  const [refundAddress, setRefundAddress] = useState(defaultRefundAddress ?? '');
  const [touched, setTouched] = useState(false);

  const toValid = isValidDestination(toAsset.chain, toAddress.trim());
  const refundTrimmed = refundAddress.trim();
  const refundValid = refundTrimmed === '' || isValidDestination(fromAsset.chain, refundTrimmed);
  const canConfirm = toValid && refundValid && !creating;

  const submit = () => {
    setTouched(true);
    if (!canConfirm) return;
    onConfirm({
      to_address: toAddress.trim(),
      refund_address: refundTrimmed || undefined,
    });
  };

  return (
    <motion.div className="modal-backdrop" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
      <motion.div
        className="modal-card review-card"
        role="dialog"
        aria-modal="true"
        aria-label="Review swap"
        initial={{ y: 40, scale: 0.95, opacity: 0 }}
        animate={{ y: 0, scale: 1, opacity: 1 }}
        exit={{ y: 40, opacity: 0 }}
        transition={{ type: 'spring', stiffness: 260, damping: 26 }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="modal-head">
          <h2>Confirm the quest</h2>
          <button type="button" className="btn-brutal btn-icon" onClick={onClose} aria-label="Close review">✕</button>
        </div>

        <div className="review-summary">
          <div className="review-side">
            <TokenBadge asset={fromAsset} size={46} />
            <div>
              <strong>{formatAmountDisplay(quote.amount_in ?? amount, 8)} {fromAsset.ticker}</strong>
              <span><NetworkBadge chain={fromAsset.chain} size={16} /> {CHAIN_META[fromAsset.chain]?.name} · you send</span>
            </div>
          </div>
          <motion.span className="review-arrow" animate={{ x: [0, 6, 0] }} transition={{ repeat: Infinity, duration: 1.2 }}>
            →
          </motion.span>
          <div className="review-side">
            <TokenBadge asset={toAsset} size={46} />
            <div>
              <strong>≈ {formatAmountDisplay(quote.estimated_amount_out, 8)} {toAsset.ticker}</strong>
              <span><NetworkBadge chain={toAsset.chain} size={16} /> {CHAIN_META[toAsset.chain]?.name} · you receive</span>
            </div>
          </div>
        </div>

        <label className="field-label" htmlFor="review-to">
          Destination address — on {CHAIN_META[toAsset.chain]?.name}
          <span className="field-hint">{destinationHint(toAsset.chain)}. Rift delivers to exactly this address; transfers can&apos;t be reversed.</span>
        </label>
        <input
          id="review-to"
          className={`field-input ${touched && !toValid ? 'field-input-error' : ''}`}
          value={toAddress}
          onChange={(e) => setToAddress(e.target.value)}
          placeholder={destinationHint(toAsset.chain)}
          autoComplete="off"
          spellCheck={false}
        />
        {touched && !toValid ? <p className="field-error">That doesn&apos;t look like a valid {CHAIN_META[toAsset.chain]?.name} destination address.</p> : null}

        <label className="field-label" htmlFor="review-refund">
          Refund address — on {CHAIN_META[fromAsset.chain]?.name} <span className="optional-tag">optional</span>
          <span className="field-hint">Where funds return if the route fails. Blank = back to whoever sent the deposit{fromAsset.chain === 'bitcoin' ? ' (dangerous from exchanges — set this explicitly!)' : ''}.</span>
        </label>
        <input
          id="review-refund"
          className={`field-input ${touched && !refundValid ? 'field-input-error' : ''}`}
          value={refundAddress}
          onChange={(e) => setRefundAddress(e.target.value)}
          placeholder={destinationHint(fromAsset.chain)}
          autoComplete="off"
          spellCheck={false}
        />
        {touched && !refundValid ? <p className="field-error">Refund addresses must be on {CHAIN_META[fromAsset.chain]?.name}.</p> : null}

        {error ? (
          <div className="quote-error review-error">
            <strong>{error.title}</strong>
            <p>{error.message}</p>
          </div>
        ) : null}

        <p className="fine-print">
          Creating the order reserves a fresh deposit address and binds this quote to it (10-minute quote window).
          No funds move yet — you&apos;ll review once more before sending the deposit.
        </p>

        <div className="modal-actions">
          <button type="button" className="btn-brutal" onClick={onClose}>Not yet</button>
          <motion.button
            type="button"
            className="btn-brutal btn-primary btn-grow"
            disabled={!canConfirm}
            onClick={submit}
            whileTap={{ scale: 0.97 }}
          >
            {creating ? 'Creating order…' : 'Create order →'}
          </motion.button>
        </div>
      </motion.div>
    </motion.div>
  );
}
