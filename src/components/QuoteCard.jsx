import React from 'react';
import { motion } from 'framer-motion';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META } from '../lib/assets.js';
import { TokenBadge, VenueBadge, NetworkBadge } from './Icon.jsx';

function routeVenues(route = []) {
  return route.filter((s) => s.type === 'venue');
}

/** Short display form for a Rift asset id: "ethereum.usdc" -> "USDC", raw addresses truncated. */
function shortAsset(id) {
  if (!id) return '—';
  const part = String(id).split('.').pop();
  if (/^[A-Za-z0-9]{2,12}$/.test(part)) return part.toUpperCase();
  return `${part.slice(0, 6)}…`;
}

function RouteConnector() {
  return (
    <span className="route-connector" aria-hidden="true">
      <span className="route-connector-line" />
      <span className="route-connector-arrow">›</span>
    </span>
  );
}

export function QuoteCard({
  quote, loading, error, fromAsset, toAsset, amount, quoteMode, now,
  onReview, onRequoteOptimal, onRetry, busy,
}) {
  const expiresAt = quote?.expires_at ? new Date(quote.expires_at).getTime() : null;
  const remainingMs = expiresAt ? expiresAt - now : 0;
  const expired = quote && remainingMs <= 0;
  const progress = expiresAt ? Math.max(0, Math.min(1, remainingMs / 600000)) : 0;
  const mm = Math.floor(Math.max(0, remainingMs) / 60000);
  const ss = Math.floor((Math.max(0, remainingMs) % 60000) / 1000);
  const venues = quote ? routeVenues(quote.route) : [];

  return (
    <section className="quote-card" aria-label="Quote">
      <div className="quote-card-head">
        <span className="sticker sticker-cyan">LIVE QUOTE</span>
        <span className="quote-mode-chip">{quoteMode === 'optimal' ? 'OPTIMAL · ~10s' : 'FAST · ~1.5s'}</span>
      </div>

      {/* Never leave buttons from a superseded quote mounted during an exit animation. */}
        {loading ? (
          <motion.div key="loading" role="status" className="quote-loading" initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
            <div className="bouncy-dots" aria-hidden="true"><span /><span /><span /></div>
            <p>Asking {30}+ venues who wants your business…</p>
          </motion.div>
        ) : error ? (
          <motion.div key="error" role="alert" className="quote-error" initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }}>
            <strong>{error.title}</strong>
            <p>{error.message}</p>
            {error.retryable && onRetry ? (
              <button type="button" className="btn-brutal btn-small" onClick={onRetry}>Try again</button>
            ) : null}
          </motion.div>
        ) : quote ? (
          <motion.div key={quote.id} className="quote-body" initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }}>
            <div className="quote-out">
              <span className="quote-out-label">You receive ≈</span>
              <span className="quote-out-amount">
                {formatAmountDisplay(quote.estimated_amount_out, 8)}
                <span className="quote-out-ticker"> {toAsset?.ticker}</span>
              </span>
              <span className="quote-out-sub">
                for {formatAmountDisplay(quote.amount_in ?? amount, 8)} {fromAsset?.ticker}
                {quote.estimated_execution_cost ? ` · exec cost ≈ ${formatAmountDisplay(quote.estimated_execution_cost, 8)} ${toAsset?.ticker}` : ''}
              </span>
            </div>

            {venues.length > 0 ? (
              <div
                className="route-flow-scroll"
                role="img"
                aria-label={`Route: ${venues.map((s) => String(s.venue).replace(/_/g, ' ')).join(' then ')}, then delivery to you`}
              >
                <div className="route-flow">
                  <motion.div
                    className="route-node route-node-source"
                    initial={{ opacity: 0, scale: 0.85 }}
                    animate={{ opacity: 1, scale: 1 }}
                    transition={{ type: 'spring', stiffness: 300, damping: 22 }}
                  >
                    <TokenBadge asset={fromAsset} size={38} />
                    <strong className="route-node-title">{formatAmountDisplay(quote.amount_in ?? amount, 6)} {fromAsset?.ticker}</strong>
                    <span className="route-node-sub">{CHAIN_META[fromAsset?.chain]?.name ?? fromAsset?.chain}</span>
                    <span className="route-node-tag">YOU SEND</span>
                  </motion.div>

                  {venues.map((step, i) => (
                    <React.Fragment key={`${step.venue}-${i}`}>
                      <RouteConnector />
                      <motion.div
                        className="route-node route-node-venue"
                        initial={{ opacity: 0, x: -14, scale: 0.9 }}
                        animate={{ opacity: 1, x: 0, scale: 1 }}
                        transition={{ delay: 0.12 * (i + 1), type: 'spring', stiffness: 280, damping: 22 }}
                      >
                        <span className="route-node-index">{i + 1}</span>
                        <VenueBadge venue={step.venue} size={38} />
                        <strong className="route-node-title">{String(step.venue).replace(/_/g, ' ')}</strong>
                        <span className="route-node-amount">
                          {formatAmountDisplay(step.amount_out, 6)} {shortAsset(step.to)}
                        </span>
                        <span className="route-node-sub" title={`${step.from} → ${step.to}`}>
                          {shortAsset(step.from)} → {shortAsset(step.to)}
                        </span>
                      </motion.div>
                    </React.Fragment>
                  ))}

                  <RouteConnector />
                  <motion.div
                    className="route-node route-node-delivery"
                    initial={{ opacity: 0, x: -14, scale: 0.9 }}
                    animate={{ opacity: 1, x: 0, scale: 1 }}
                    transition={{ delay: 0.12 * (venues.length + 1), type: 'spring', stiffness: 280, damping: 20 }}
                  >
                    <span className="route-node-index route-node-index-final">✓</span>
                    <NetworkBadge chain={toAsset?.chain} size={38} />
                    <strong className="route-node-title">Delivery</strong>
                    <span className="route-node-amount">
                      {formatAmountDisplay(quote.estimated_amount_out, 6)} {toAsset?.ticker}
                    </span>
                    <span className="route-node-sub">to your address · {CHAIN_META[toAsset?.chain]?.name ?? toAsset?.chain}</span>
                  </motion.div>
                </div>
              </div>
            ) : null}

            <div className="quote-expiry">
              <div className="quote-expiry-bar">
                <motion.div
                  className={`quote-expiry-fill ${expired ? 'expired' : ''}`}
                  animate={{ width: `${progress * 100}%` }}
                  transition={{ ease: 'linear', duration: 0.3 }}
                />
              </div>
              <span className={expired ? 'expired-text' : ''}>
                {expired ? 'Quote expired — re-quote to continue' : `Quote lives ${mm}:${String(ss).padStart(2, '0')}`}
              </span>
            </div>

            <div className="quote-actions">
              {quoteMode !== 'optimal' || expired ? (
                <button type="button" className="btn-brutal btn-cyan btn-grow" disabled={busy} onClick={onRequoteOptimal}>
                  Get optimal quote
                </button>
              ) : (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onReview}>
                  Review &amp; swap &rarr;
                </button>
              )}
            </div>
            <p className="fine-print">
              {quoteMode === 'fast' && 'Get an optimal quote before review. The route and estimate may change. '}
              Rift re-prices at execution. Your wallet pays the sending fee separately.
            </p>
          </motion.div>
        ) : (
          <motion.div key="empty" className="quote-empty" initial={{ opacity: 0 }} animate={{ opacity: 1 }}>
            <TokenBadge asset={fromAsset} size={54} />
            <p>{amount ? 'Dial in an amount to summon a quote.' : 'Type an amount and pick your fighter.'}</p>
          </motion.div>
        )}
    </section>
  );
}
