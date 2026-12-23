import React, { useState } from 'react';
import { motion, useReducedMotion } from 'framer-motion';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META } from '../lib/assets.js';
import { compareRoutes, priceDifference } from '../lib/comparison.js';
import { clock, rates } from '../lib/market.js';
import { symbols } from '../lib/swappy.js';
import { useFeed } from '../lib/useFeed.js';
import { TokenBadge, VenueBadge, NetworkBadge } from './Icon.jsx';

function routeVenues(route = []) {
  return route.filter((s) => s.type === 'venue');
}

function timeLeft(expires, now) {
  const seconds = Math.ceil((expires - now) / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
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

function Comparison({ quote, now, fromAsset, toAsset }) {
  const [open, setOpen] = useState(false);
  const { rows, gap } = compareRoutes(quote, now);
  const supported = [fromAsset, toAsset].every(asset => !asset.custom && symbols.includes(asset.ticker));
  const { data, busy, retry } = useFeed(open && supported && 'prices', rates, 60000);
  const difference = priceDifference(quote, data, now);
  const ticker = toAsset.ticker;
  return <details className="route-details route-comparison" onToggle={event => setOpen(event.currentTarget.open)}>
    <summary>{rows.length > 1 ? `Compare ${rows.length} routes` : 'Price comparison'} <span>Net output</span></summary>
    {open && <>
      <div className="route-cost">
        <span>vs. Coinbase <b role="status">{difference ?? (busy ? 'Checking...' : 'Unavailable')}</b></span>
        <p className="fine-print">{difference ? `USD prices checked ${clock(data.checked)}. ` :
          !supported ? 'No reference for this pair. ' : ''}
          Net value after route costs, before wallet fees. This is not slippage.</p>
        {supported && !busy && difference == null &&
          <button type="button" className="btn-brutal btn-small" onClick={retry}>Retry reference</button>}
      </div>
      {rows.length > 1 ? <>
        <p>{gap === '0' ? 'Highest estimates tied.' : !rows[0].selected ?
          'Another estimate was higher. Only the Rift pick can be reviewed.' :
          `Rift pick: ${formatAmountDisplay(gap, 100)} ${ticker} more than the next estimate.`}</p>
        <ol>
          {rows.map(row => <li key={JSON.stringify([row.venues, row.via])}>
            <span>{row.venues.join(' / ').replaceAll('_', ' ')}
              {row.via.length > 0 && <small>Via {row.via.join(' / ')}</small>}
              <small>Valid for {timeLeft(row.expires, now)}</small></span>
            {row.selected && <span className="sticker sticker-lime">RIFT PICK</span>}
            <b>{formatAmountDisplay(row.output, 100)} {ticker}</b>
          </li>)}
        </ol>
        <p className="fine-print">Comparison only. Review always uses the Rift pick.</p>
      </> : <p className="fine-print">No other current route to compare.</p>}
    </>}
  </details>;
}

export function QuoteCard({
  quote, loading, error, fromAsset, toAsset, amount, quoteMode, now,
  onReview, onRequoteOptimal, onRetry, busy, online,
}) {
  const [expanded, setExpanded] = useState(null);
  const reduced = useReducedMotion();
  const expiresAt = quote?.expires_at ? new Date(quote.expires_at).getTime() : null;
  const remainingMs = expiresAt ? expiresAt - now : 0;
  const expired = quote && remainingMs <= 0;
  const progress = expiresAt ? Math.max(0, Math.min(1, remainingMs / 600000)) : 0;
  const venues = quote ? routeVenues(quote.route) : [];

  return (
    <section className="quote-card" aria-label="Quote" aria-busy={loading}>
      {/* Never leave buttons from a superseded quote mounted during an exit animation. */}
        {!online ? <p className="quote-empty">Reconnect for a fresh quote. No order is queued.</p> : loading ? (
          <div role="status" className="quote-loading">
            <div className="bouncy-dots" aria-hidden="true"><span /><span /><span /></div>
            <p>{quoteMode === 'optimal' ? 'Comparing routes. This can take up to 10 seconds.' : 'Getting a fast estimate...'}</p>
          </div>
        ) : error ? (
          <div id="quote-error" role="alert" className="quote-error">
            <strong>{error.title}</strong>
            <p>{error.message}</p>
            {error.retryable && onRetry ? (
              <button type="button" className="btn-brutal btn-small" onClick={onRetry}>Try again</button>
            ) : null}
          </div>
        ) : quote ? (
          <div key={quote.id} className="quote-body">
            <div className="quote-card-head">
              <span className="quote-mode-chip">{quoteMode === 'optimal' ? 'Optimal quote' : 'Fast estimate'}</span>
              <span className={expired ? 'expired-text' : 'quote-time'}>
                {expired ? 'Quote expired' : `Valid for ${timeLeft(expiresAt, now)}`}
              </span>
            </div>
            <div className="quote-actions">
              {quoteMode !== 'optimal' || expired ? (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onRequoteOptimal}>
                  Get optimal quote <span aria-hidden="true">&rarr;</span>
                </button>
              ) : (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onReview}>
                  Review &amp; swap <span aria-hidden="true">&rarr;</span>
                </button>
              )}
            </div>
            <div className="quote-expiry-bar" aria-hidden="true">
              <div className={`quote-expiry-fill ${expired ? 'expired' : ''}`} style={{ transform: `scaleX(${progress})` }} />
            </div>
            <details className="route-details" onToggle={event => setExpanded(event.currentTarget.open ? quote.id : null)}>
              <summary>Route &amp; fees <span>{venues.length ? `${venues.length} ${venues.length === 1 ? 'venue' : 'venues'}` : 'Direct'}</span></summary>
              <div className="route-cost">
                <span>Send <b>{formatAmountDisplay(quote.amount_in, 100)} {fromAsset.ticker}</b></span>
                <span>Before fees <b>{formatAmountDisplay(quote.route.at(-1).amount_in, 100)} {toAsset.ticker}</b></span>
                <span>Execution cost <b>{formatAmountDisplay(quote.estimated_execution_cost, 100)} {toAsset.ticker}</b></span>
                <span>Estimated receipt <b>{formatAmountDisplay(quote.estimated_amount_out, 100)} {toAsset.ticker}</b></span>
              </div>
              <p className="fine-print">Execution cost is already deducted. Your wallet pays the sending fee separately. Swapper adds no fee.</p>
              <a href="#explain">Ask Swappy to explain this quote</a>
            {venues.length > 0 && expanded === quote.id ? (
              <div
                className="route-flow-scroll"
                tabIndex={0}
                role="img"
                aria-label={`Route: ${venues.map((s) => String(s.venue).replace(/_/g, ' ')).join(' then ')}, then delivery to you`}
              >
                <div className="route-flow">
                  <motion.div
                    className="route-node route-node-source"
                    initial={reduced ? false : { opacity: 0, scale: 0.85 }}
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
                        initial={reduced ? false : { opacity: 0, x: -14, scale: 0.9 }}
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
                    initial={reduced ? false : { opacity: 0, x: -14, scale: 0.9 }}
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

            </details>
            {quoteMode === 'optimal' && !expired && <Comparison {...{ quote, now, fromAsset, toAsset }} />}
            <p className="fine-print">
              {quoteMode === 'fast' && 'Compare routes before review (up to 10s). '}
              Rift re-prices at execution. Wallet fees are separate.
            </p>
          </div>
        ) : (
          <div className="quote-empty">
            <p>{amount ? 'Ready to check this route.' : `Enter a ${fromAsset.ticker} amount to get a quote.`}</p>
          </div>
        )}
    </section>
  );
}
