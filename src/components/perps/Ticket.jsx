import React, { useState } from 'react';
import { decimal, leverages, priceLabel, ticket, usd } from '../../lib/perps/market.js';
import { liquidation } from '../../lib/perps/paper.js';
import { TokenBadge } from '../Icon.jsx';
import { Sheet } from '../Sheet.jsx';
import { TradeWheel } from '../TradeControls.jsx';
import { Coin } from './Coin.jsx';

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

function liquidationLabel(quote) {
  const liq = liquidation({
    side: quote.side, entry: decimal(quote.price), size: decimal(quote.size), margin: decimal(quote.margin),
    max: quote.max, funding: '0',
  });
  return liq ? priceLabel(liq) : 'Near zero';
}

export function QuoteFacts({ quote, details = false }) {
  return <Facts rows={[
    ['Quantity', `${decimal(quote.size)} ${quote.coin}`],
    ['Position value', usd(quote.notional)],
    [quote.closing ? 'Est. exit' : 'Est. entry', priceLabel(quote.price)],
    ...(details ? [[quote.buy ? 'Max buy price' : 'Min sell price', `$${decimal(quote.limit)}`],
      ...(!quote.closing ? [['Est. margin', usd(quote.margin)]] : [])] : []),
    ...(!quote.closing ? [['Est. liquidation', liquidationLabel(quote)]] : []),
    ['Est. taker fee', usd(quote.fee)],
  ]} />;
}

function preview(row, book, input, now) {
  if (!row || !book) return { error: 'Wait for a fresh mark and order book.' };
  try { return { quote: ticket(row, book, input, now, true) }; }
  catch (error) { return { error: error.message }; }
}

function Leverage({ row, book, input, now, save, cancel }) {
  const [leverage, setLeverage] = useState(Math.min(input.leverage, row.max));
  const values = Array.from({ length: row.max }, (_, i) => i + 1);
  const { quote, error } = preview(row, book, { ...input, leverage }, now);
  return <Sheet className="trade-sheet" title="Leverage" onClose={cancel}>
    <div className="trade-content">
      <p>Higher leverage magnifies gains and losses. A smaller price move can liquidate your paper margin.</p>
      <TradeWheel label="leverage" values={values} value={leverage} change={setLeverage} suffix="x" />
      {quote ? <Facts rows={[['Position value', usd(quote.notional)], ['Est. liquidation', liquidationLabel(quote)]]} /> :
        <small role="status">{error}</small>}
      <button className="trade-main" onClick={() => save(leverage)}>Save {leverage}x</button>
      <button className="trade-cancel" onClick={cancel}>Cancel</button>
    </div>
  </Sheet>;
}

export function PaperTicket({ coin, row, book, input, setInput, cash, now, review, cancel }) {
  const [wheel, setWheel] = useState(false);
  const { side, budget, leverage } = input;
  const { quote, error } = preview(row, book, input, now);
  const warning = error || (quote.margin + quote.fee > cash && 'Reduce margin to fit your virtual cash and fees.');
  function edit(value) { setInput({ ...input, budget: value.replace(',', '.') }); }
  return <Sheet title={`${coin} order ticket`} className="trade-sheet" onClose={cancel}>
    <form className="trade-content pp-order" onSubmit={event => {
      event.preventDefault();
      if (!warning && quote && Date.now() < quote.expires) review(quote);
    }}>
      <div className="pp-row">
        <b className={`pp-contract ${side === 'long' ? 'pp-gain' : 'pp-loss'}`}>
          <Coin coin={coin} size={34} />Paper {side} / Isolated
        </b>
        {row && <b>{priceLabel(row.mark)}</b>}
      </div>
      <label>Virtual margin in USDC
        <input type="text" inputMode="decimal" maxLength={10} placeholder="100" value={budget}
          autoComplete="off" spellCheck={false} aria-invalid={!!warning} onChange={e => edit(e.target.value)} />
      </label>
      <button type="button" className="pp-multiple" disabled={!row} aria-haspopup="dialog" onClick={() => setWheel(true)}>
        <svg aria-hidden="true" viewBox="0 0 20 20" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2">
          <path d="m5 7 5-5 5 5M5 13l5 5 5-5" />
        </svg>
        {leverage}x leverage
      </button>
      <div className="pp-presets" role="group" aria-label="Margin presets">
        {['25', '100', '500', '1000'].map(amount => <button key={amount} type="button" aria-pressed={amount === budget}
          onClick={() => edit(amount)}>${amount}</button>)}
      </div>
      <div className="pp-row"><small>Free virtual cash</small><b>{usd(cash)}</b></div>
      {quote && <QuoteFacts quote={quote} />}
      {warning && <p className="pp-warning" role="status">{warning}</p>}
      <button type="submit" className="trade-main" disabled={!quote || !!warning}>Review paper {side}</button>
      <small>Use $10 to $1,000 of virtual margin. No wallet or real order.</small>
    </form>
    {wheel && (row ? <Leverage key={row.max} {...{ row, book, input, now }}
      save={value => { setInput({ ...input, leverage: value }); setWheel(false); }}
      cancel={() => setWheel(false)} /> : <p role="alert">Prices expired. Wait for fresh prices.</p>)}
  </Sheet>;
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
