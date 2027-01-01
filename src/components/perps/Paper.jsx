import React, { useEffect, useState } from 'react';
import { haptic } from '../../lib/haptics.js';
import { stamp } from '../../lib/market.js';
import { fundingLabel, loadBook, loadMarkets, priceLabel, recent, reprice, signedUSD, ticket, units, usd } from '../../lib/perps/market.js';
import { equity, fillPaper, journal, liquidation, newBook, paperKey, pnl, restoreBook, settle } from '../../lib/perps/paper.js';
import { stillLive } from '../../lib/tradingMode.js';
import { useLocal } from '../../lib/useLocal.js';
import { Sheet } from '../Sheet.jsx';
import { PaperSlide, TradeActions, useTradeVisit } from '../TradeControls.jsx';
import { Coin } from './Coin.jsx';
import { MarketView, PaperMarkets } from './MarketView.jsx';
import { PaperTicket, QuoteFacts } from './Ticket.jsx';

export function Journal({ log }) {
  return <section className="pp-box pp-journal">
    <h2>Decision journal</h2>
    {log.length ? <ol>{log.map((item, i) => <li key={`${item.time}:${i}`}>
      <time dateTime={new Date(item.time).toISOString()}>{stamp(item.time)}</time><span>{item.text}</span>
    </li>)}</ol> : <p>Place a paper order to record the first simulated fill.</p>}
  </section>;
}

export function PaperPositions({ positions, rows, change }) {
  return <div className="pp-positions">
    {positions.map(p => {
      const mark = rows?.get(p.coin)?.mark;
      const net = mark && pnl(p, mark) + units(p.funding) - units(p.fees);
      const liq = liquidation(p);
      const closeToLimit = mark && (p.side === 'long' ? mark * 100n <= liq * 105n : mark * 100n >= liq * 95n);
      return <div className="pp-position" key={p.coin}>
        <div><b className="pp-contract"><Coin coin={p.coin} size={24} />{p.coin} {p.side} &middot; {p.leverage}x</b>
          <small>{p.size} {p.coin}</small></div>
        <div><small>Entry</small><b>{priceLabel(units(p.entry))}</b></div>
        <div><small>Est. liquidation</small><b>{priceLabel(liq)}</b>
          {closeToLimit && <strong className="pp-loss" role="alert">Near liquidation</strong>}</div>
        <div><small>Funding</small><b>{signedUSD(units(p.funding))}</b></div>
        <div><small>Net P&amp;L</small><b className={net < 0n ? 'pp-loss' : 'pp-gain'}>{mark ? signedUSD(net) : '--'}</b></div>
        {change && <button onClick={() => change(p.coin)}>View {p.coin}</button>}
      </div>;
    })}
  </div>;
}

export function Paper({ rows, coin, row, book, now, online, foreground, detail, choose, back, status, labels, retry, memePractice }) {
  const stored = useLocal(paperKey, restoreBook, newBook());
  const account = stored.value;
  const [input, setInput] = useState(null);
  const [review, setReview] = useState(null);
  const [pending, setPending] = useState(false);
  const [note, setNote] = useState('');
  const [portfolio, setPortfolio] = useState(false);
  const [reset, setReset] = useState(false);
  const { visit, revision } = useTradeVisit();
  const positions = account?.positions ?? [];
  const position = positions.find(p => p.coin === coin);
  const total = account && equity(account, rows, now);
  const active = online && foreground;
  useEffect(() => {
    if (!active || (review && review.visit !== visit) || (input && input.visit !== visit)) {
      setInput(null);
      setReview(null);
      setPending(false);
      return;
    }
    if (!account || !rows || stored.error || review) return;
    const next = settle(account, rows, Date.now());
    if (next !== account) stored.save(next);
  }, [rows, active, review, visit]);
  function prepare(quote) {
    if (!active || visit !== revision.current || document.hidden || !navigator.onLine || stillLive()) return;
    haptic('press');
    setReview({ ...quote, funding: row.funding, visit });
    setNote('');
  }
  function close(p) {
    try { prepare(ticket(row, book, { side: p.side, leverage: p.leverage, closeSize: units(p.size) }, Date.now(), true)); }
    catch (error) { setNote(error.message); }
  }
  useEffect(() => {
    if (!pending || !review || !online || !foreground) return;
    let cancelled = false;
    const currentVisit = () => !cancelled && review.visit === revision.current && !document.hidden && navigator.onLine && !stillLive();
    // The review is not a fill. Sample again after a short simulated delay.
    const timer = setTimeout(async () => {
      if (!currentVisit()) return;
      try {
        const [market, depth] = await Promise.all([loadMarkets('mainnet', true), loadBook('mainnet', coin, true)]);
        const time = Date.now();
        if (!currentVisit()) return;
        const fill = reprice(review, market.rows.get(coin), depth, time);
        if (depth.time === review.time) throw new Error('No newer book. Try again.');
        const updated = fillPaper(settle(account, market.rows, time), fill, time);
        haptic(stored.save(updated) ? 'success' : 'error');
      } catch (error) {
        if (currentVisit()) {
          const reason = `Paper order skipped. ${error.message}`;
          stored.save(journal(account, Date.now(), reason));
          haptic('error');
        }
      } finally {
        if (!cancelled) { setInput(null); setReview(null); setPending(false); }
      }
    }, 500);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [pending, review, online, foreground, coin]);
  const tradable = active && !!account && !stored.error && !!row && !!book;
  const canOpen = tradable && positions.length < 16;
  const canConfirm = tradable && review?.visit === visit && !pending && review.expires > now;
  const cash = account && units(account.cash);
  const last = account?.log[0]?.text;
  const balance = <div className="pp-cash">
    <span>Virtual cash <b>{account ? usd(cash) : '--'}</b></span>
    <button type="button" onClick={() => setPortfolio(true)}>Positions ({positions.length}) <span aria-hidden="true">&rsaquo;</span></button>
  </div>;
  return <>
    {memePractice && !detail && <p className="pp-notice">Paper only. These are listed perpetual contracts, not the Solana token.</p>}
    {stored.error && <p role="alert">{stored.error}</p>}
    <PaperMarkets {...{ rows, labels, retry }} status={status && <>
      {status}
      {!active ? <div className="pp-offline" aria-label="Examples of contract symbols">
        {(memePractice ? ['DOGE', 'kPEPE', 'kSHIB'] : ['BTC', 'ETH', 'SOL']).map(name =>
          <span className="pp-contract" key={name}><Coin coin={name} />{name}</span>)}
        <small>Examples only. No prices are saved offline.</small>
      </div> : <div className="pp-loading" aria-hidden="true" />}
    </>} choose={detail ? null : choose} initial={memePractice ? 'Memes' : 'All'}>{balance}</PaperMarkets>
    {detail && <div className="pp-detail">
      <MarketView network="mainnet" online={active} {...{ coin, row, book, status }} back={() => { setNote(''); back(); }} />
      <aside aria-label="Paper order" className="pp-order-panel">
        <h2>Paper trading</h2>
        {position && <PaperPositions positions={[position]} rows={rows} />}
        {!position && positions.length >= 16 && <p>Close a paper position to make space.</p>}
        {note || last?.startsWith('Paper order skipped') || last?.includes(coin) ?
          <p className="pp-callout" role="status">{note || last}</p> : null}
        <div className="pp-order-bar">
          {balance}
          {position ? <button className="pp-primary" disabled={!tradable} onClick={() => close(position)}>Review paper close</button> :
            <TradeActions canBuy={canOpen} canSell={canOpen} choose={buy => {
              setNote('');
              setInput({ side: buy ? 'long' : 'short', budget: '100', leverage: Math.min(2, row.max), visit });
            }} />}
        </div>
        <small>Virtual USDC only. Simulations use fresh order book depth and a 0.045% fee per fill.</small>
      </aside>
    </div>}
    {portfolio && <Sheet title="Paper account" className="pp-account" onClose={() => setPortfolio(false)}>
      <div className="pp-row"><h2>Paper positions ({positions.length})</h2>
        <b>Equity {total == null ? '--' : usd(total)}</b>
        <button onClick={() => setReset(true)}>Reset paper account</button>
      </div>
      {stored.error && <p role="alert">{stored.error}</p>}
      {!positions.length && account && <p>No open positions. Choose Long for a rise or Short for a fall, then review your margin.</p>}
      <PaperPositions {...{ positions, rows }} change={name => { setPortfolio(false); setNote(''); choose(name); }} />
      <details><summary>How paper fills work</summary>
        <p>Starts with $10,000 of virtual cash, separate from Strategy Lab. We use displayed book depth within 0.50% of mark
          and a 0.045% taker fee per fill. After confirmation we wait half a second, then check fresh depth.
          Price impact is included. A size that cannot fill in full is skipped.</p>
        <p>Positive funding costs longs and credits shorts. We estimate funding at observed hourly boundaries using the
          oracle. Liquidation forfeits isolated margin when observed equity falls to maintenance. We only check
          while this screen is open and online. Missed prices can hide liquidations.</p>
      </details>
      {account && <Journal log={account.log} />}
    </Sheet>}
    {active && input && !review && account && <PaperTicket {...{ coin, row, book, input, setInput, cash, now }}
      review={prepare} cancel={() => setInput(null)} />}
    {active && review && <Sheet title="Review paper trade" className="trade-sheet" onClose={() => setReview(null)} busy={pending}>
      <div className="trade-content">
        <h3 className="pp-contract"><Coin coin={review.coin} />
          {review.closing ? 'Close' : 'Open'} {review.coin} {review.side} &middot; {review.leverage}x isolated</h3>
        <div className="pp-row">
          <small>Mark {priceLabel(review.mark)}</small><small>Funding / 1h {fundingLabel(review.funding)}</small>
        </div>
        <QuoteFacts quote={review} details />
        <small>Virtual funds only. The next book must fill the full size within 0.50% of the reviewed mark.
          Liquidation loses the isolated margin.</small>
        {pending ? <p role="status">Checking a new order book...</p> : <>
          {canConfirm ? <b className="pp-expiry">Price valid for {Math.ceil((review.expires - now) / 1000)}s</b> :
            <p role="alert">Price expired. Go back and review again.</p>}
          <PaperSlide buy={review.buy} disabled={!canConfirm} confirm={() => {
            const time = Date.now();
            if (canConfirm && review.visit === revision.current && !document.hidden && navigator.onLine && recent(row.checked, time) &&
                recent(book.time, time) && review.expires > time) setPending(true);
          }} />
          <button className="trade-cancel" onClick={() => setReview(null)}>Cancel</button>
        </>}
      </div>
    </Sheet>}
    {reset && <Sheet title="Reset paper account?" onClose={() => setReset(false)}>
      <p>This removes only the manual perps positions and journal on this device. Start again with $10,000 virtual cash.</p>
      <div className="pp-actions">
        <button onClick={() => setReset(false)}>Cancel</button>
        <button onClick={() => { if (stored.save(null)) { setNote(''); setReset(false); } }}>Reset to $10,000</button>
      </div>
    </Sheet>}
  </>;
}
