import React from 'react';
import { decimal, leverages, priceLabel, ticket, usd } from '../../lib/perps/market.js';
import { liquidation } from '../../lib/perps/paper.js';
import { TokenBadge } from '../Icon.jsx';

export function Segments({ title, options, value, change }) {
  return <div className="pp-group" role="group" aria-label={title}>
    {Object.entries(options).map(([v, label]) => <button key={v} aria-pressed={String(value) === v}
      className={`pp-${v}`} type="button" onClick={() => change(v)}>{label}</button>)}
  </div>;
}

export function Facts({ rows }) {
  return <dl className="pp-facts">
    {rows.map(([name, value]) => <div key={name}><dt>{name}</dt><dd>{value}</dd></div>)}
  </dl>;
}

export function QuoteFacts({ quote, details = false }) {
  const liq = !quote.closing && liquidation({
    side: quote.side, entry: decimal(quote.price), size: decimal(quote.size), margin: decimal(quote.margin),
    max: quote.max, funding: '0',
  });
  return <Facts rows={[
    ['Quantity', `${decimal(quote.size)} ${quote.coin}`],
    ['Position value', usd(quote.notional)],
    [quote.closing ? 'Est. exit' : 'Est. entry', priceLabel(quote.price)],
    ...(details ? [[quote.buy ? 'Max buy price' : 'Min sell price', `$${decimal(quote.limit)}`],
      ...(!quote.closing ? [['Est. margin', usd(quote.margin)]] : [])] : []),
    ...(!quote.closing ? [['Est. liquidation', liq ? priceLabel(liq) : 'Near zero']] : []),
    ['Est. taker fee', usd(quote.fee)],
  ]} />;
}

export function Ticket({ title, row, book, now, input, setInput, alert, canReview = true, rate, review, children, max = 5 }) {
  const { side, budget, leverage } = input;
  const update = patch => setInput({ ...input, ...patch });
  let quote, error;
  if (row && book) {
    try { quote = ticket(row, book, { ...input, rate }, now); }
    catch (problem) { error = problem.message; }
  }
  const warning = error || alert?.(quote);
  return <>
    <Segments title="Position direction" options={{ long: 'Long', short: 'Short' }} value={side} change={side => update({ side })} />
    <label>Margin <span className="pp-field">
      <input aria-label="Margin in USDC" type="text" inputMode="decimal" autoComplete="off" spellCheck={false}
        placeholder="10 to 1,000" maxLength={10} value={budget} aria-invalid={!!error}
        onChange={e => update({ budget: e.target.value })} />
      <b className="pp-contract" aria-hidden="true"><TokenBadge asset={{ ticker: 'USDC' }} size={24} />USDC</b>
    </span></label>
    <div className="pp-row">
      <b>Isolated leverage</b>
      <Segments title="Leverage" options={Object.fromEntries(leverages.filter(v => v <= max && (!row || v <= row.max)).map(v => [v, `${v}x`]))}
        value={leverage} change={v => update({ leverage: Number(v) })} />
    </div>
    {children}
    {quote ? <QuoteFacts quote={quote} /> : !error && <small>Waiting for a fresh mark and order book.</small>}
    {warning && <p className="pp-warning" role="status">{warning}</p>}
    {canReview && <button className="pp-primary" disabled={!quote || !!warning} onClick={() => review(quote)}>
      Review {title} {side} <span aria-hidden="true">&rarr;</span>
    </button>}
  </>;
}
