import React, { useState } from 'react';
import { formatAmountDisplay } from '../lib/amount.js';
import { compareRoutes, priceDifference } from '../lib/comparison.js';
import { clock, rates } from '../lib/market.js';
import { symbols } from '../lib/swappy.js';
import { LiveMode } from '../lib/tradingMode.js';
import { useFeed } from '../lib/useFeed.js';
import { assetLabel, TradeRoute } from './TradeRoute.jsx';

function timeLeft(expires, now) {
  const seconds = Math.ceil((expires - now) / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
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
  const live = React.useContext(LiveMode);
  const expiresAt = quote?.expires_at ? new Date(quote.expires_at).getTime() : null;
  const remainingMs = expiresAt ? expiresAt - now : 0;
  const expired = quote && remainingMs <= 0;
  const progress = expiresAt ? Math.max(0, Math.min(1, remainingMs / 600000)) : 0;

  return (
    <section className="quote-card" aria-label="Quote" aria-busy={loading}>
      {/* Never leave buttons from a superseded quote mounted during an exit animation. */}
        {!online ? <p className="quote-empty">Reconnect for a fresh quote. No order is queued.</p> : loading ? (
          <div role="status" className="quote-loading">
            <div className="quote-card-head"><strong>Route</strong>
              <span className="quote-mode-chip">{fromAsset.ticker} &rarr; {toAsset.ticker}</span>
            </div>
            <div className="route-placeholder" aria-hidden="true"><span /><span /></div>
            <p>{quoteMode === 'optimal' ? 'Comparing routes. This can take up to 10 seconds.' : 'Finding a route...'}</p>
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
              <strong>Route</strong>
              <span className="quote-mode-chip">{quoteMode === 'optimal' ? 'Optimal quote' : 'Fast estimate'}</span>
              <span className={expired ? 'expired-text' : 'quote-time'}>
                {expired ? 'Quote expired' : `Valid for ${timeLeft(expiresAt, now)}`}
              </span>
            </div>
            <TradeRoute route={quote.route} to={quote.to} />
            <div className="quote-actions">
              {quoteMode !== 'optimal' || expired ? (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onRequoteOptimal}>
                  Get optimal quote <span aria-hidden="true">&rarr;</span>
                </button>
              ) : (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onReview}>
                  {live ? 'Review & swap' : 'Review estimate'} <span aria-hidden="true">&rarr;</span>
                </button>
              )}
            </div>
            <div className="quote-expiry-bar" aria-hidden="true">
              <div className={`quote-expiry-fill ${expired ? 'expired' : ''}`} style={{ transform: `scaleX(${progress})` }} />
            </div>
            <details className="route-details">
              <summary>Fees &amp; amounts</summary>
              <div className="route-cost">
                <span>Send <b>{formatAmountDisplay(quote.amount_in, 100)} {fromAsset.ticker}</b></span>
                {quote.route.filter(step => step.type === 'venue').map((step, index) =>
                  <span key={index}>{step.venue.replaceAll('_', ' ')} <b>{formatAmountDisplay(step.amount_out, 100)} {assetLabel(step.to)}</b></span>)}
                <span>Before fees <b>{formatAmountDisplay(quote.route.at(-1).amount_in, 100)} {toAsset.ticker}</b></span>
                <span>Execution cost <b>{formatAmountDisplay(quote.estimated_execution_cost, 100)} {toAsset.ticker}</b></span>
                <span>Estimated receipt <b>{formatAmountDisplay(quote.estimated_amount_out, 100)} {toAsset.ticker}</b></span>
              </div>
              <p className="fine-print">Execution cost is already deducted. Your wallet pays the sending fee separately. Swapper adds no fee.</p>
              <a href="#explain">Ask Swappy to explain this quote</a>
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
