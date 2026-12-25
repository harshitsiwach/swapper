import React, { useEffect, useState } from 'react';
import { stamp } from '../../lib/market.js';
import { loadBook, loadMarkets, priceLabel, recent, reprice, signedUSD, ticket, units, usd } from '../../lib/perps/market.js';
import { equity, fillPaper, journal, liquidation, newBook, paperKey, pnl, restoreBook, settle } from '../../lib/perps/paper.js';
import { useLocal } from '../../lib/useLocal.js';
import { Sheet } from '../Sheet.jsx';
import { Coin } from './Coin.jsx';
import { QuoteFacts, Ticket } from './Ticket.jsx';

export function Journal({ log }) {
  return <section className="pp-box pp-journal">
    <h2>Decision journal</h2>
    {log.length ? <ol>{log.map((item, i) => <li key={`${item.time}:${i}`}>
      <time dateTime={new Date(item.time).toISOString()}>{stamp(item.time)}</time><span>{item.text}</span>
    </li>)}</ol> : <p>Place a paper order to record the first simulated fill.</p>}
  </section>;
}

export function PaperPositions({ positions, rows, coin, change, close }) {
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
        {close && (p.coin === coin ? <button onClick={() => close(p)}>Close {p.coin}</button> :
          <button onClick={() => change(p.coin)}>View {p.coin}</button>)}
      </div>;
    })}
  </div>;
}

export function Paper({ rows, coin, row, book, now, change, online, foreground }) {
  const stored = useLocal(paperKey, restoreBook, newBook());
  const account = stored.value;
  const [input, setInput] = useState({ side: 'long', budget: '100', leverage: 2 });
  const [review, setReview] = useState(null);
  const [pending, setPending] = useState(false);
  const [note, setNote] = useState('');
  const [reset, setReset] = useState(false);
  const positions = account?.positions ?? [];
  const position = positions.find(p => p.coin === coin);
  const total = account && equity(account, rows, now);
  useEffect(() => {
    if (!online || !foreground) { setReview(null); setPending(false); return; }
    if (!account || !rows || stored.error || review) return;
    const next = settle(account, rows, Date.now());
    if (next !== account) stored.save(next);
  }, [rows, online, foreground, review]);
  function close(p) {
    try { setReview(ticket(row, book, { side: p.side, leverage: p.leverage, closeSize: units(p.size) }, Date.now())); }
    catch (error) { setNote(error.message); }
  }
  useEffect(() => {
    if (!pending || !review || !online || !foreground) return;
    let cancelled = false;
    // The review is not a fill. Sample again after a short simulated delay.
    const timer = setTimeout(async () => {
      let current = account;
      try {
        const [market, depth] = await Promise.all([loadMarkets('mainnet'), loadBook('mainnet', coin)]);
        const time = Date.now();
        if (cancelled || document.hidden || !navigator.onLine) return;
        current = settle(account, market.rows, time);
        const fill = reprice(review, market.rows.get(coin), depth, time);
        if (depth.time === review.time) throw new Error('No newer book. Try again.');
        const updated = fillPaper(current, fill, time);
        if (stored.save(updated)) setNote(updated.log[0].text);
      } catch (error) {
        if (!cancelled) {
          const reason = `Paper order skipped. ${error.message}`;
          stored.save(journal(current, Date.now(), reason));
          setNote(reason);
        }
      } finally {
        if (!cancelled) { setReview(null); setPending(false); }
      }
    }, 500);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [pending, review, online, foreground, coin]);
  const unavailable = !account || !!stored.error;
  return <>
    <aside className="pp-box pp-ticket" aria-label="Paper order">
      <div className="pp-row">
        <h2 className="pp-contract"><Coin coin={coin} />{coin} order ticket</h2>
        <span className="pp-tag">Paper</span>
      </div>
      <div className="pp-row pp-balance"><span>Free virtual cash</span><b>{account ? usd(units(account.cash)) : '--'}</b></div>
      {position ? <>
        <h3>{position.coin} {position.side} &middot; {position.leverage}x</h3>
        <p>Close your current paper position before opening another one in this market.</p>
        <button className="pp-primary" disabled={unavailable || !row || !book} onClick={() => close(position)}>Review paper close</button>
      </> : <Ticket title="paper" {...{ row, book, now, input, setInput }} canReview={!unavailable}
        alert={q => q && account && q.margin + q.fee > units(account.cash) ? 'Not enough virtual cash for margin and fees.' : ''}
        review={setReview} />}
      <small>Simulated fills only. No wallet, deposits or real orders.</small>
      {note && <p className="pp-callout" role="status">{note}</p>}
      {stored.error && <p role="alert">{stored.error}</p>}
    </aside>
    <section className="pp-box pp-wide" aria-label="Paper portfolio">
      <div className="pp-row"><h2>Paper positions ({positions.length})</h2>
        <b>Equity {total == null ? '--' : usd(total)}</b>
        <button onClick={() => setReset(true)}>Reset paper account</button>
      </div>
      {!positions.length && account && <p>No open positions. Choose Long for a rise or Short for a fall, then review your margin.</p>}
      <PaperPositions {...{ positions, rows, coin, change, close }} />
      <details><summary>How paper fills work</summary>
        <p>Starts with $10,000 of virtual cash, separate from Strategy Lab. We use displayed book depth within 0.50% of mark
          and a 0.045% taker fee per fill. After confirmation we wait half a second, then check fresh depth.
          Price impact is included. A size that cannot fill in full is skipped.</p>
        <p>Positive funding costs longs and credits shorts. We estimate funding at observed hourly boundaries using the
          oracle. Liquidation forfeits isolated margin when observed equity falls to maintenance. We only check
          while this screen is open and online. Missed prices can hide liquidations.</p>
      </details>
    </section>
    {account && <Journal log={account.log} />}
    {review && <Sheet title="Review paper trade" onClose={() => setReview(null)} busy={pending}>
      <h3 className="pp-contract"><Coin coin={review.coin} />
        {review.closing ? 'Close' : 'Open'} {review.coin} {review.side} &middot; {review.leverage}x isolated</h3>
      <QuoteFacts quote={review} details />
      <p>Virtual funds only. A liquidation loses the simulated isolated margin.</p>
      {pending ? <p role="status">Checking a new order book...</p> :
        review.expires <= now && <p role="alert">Price expired. Close and review again.</p>}
      <div className="pp-actions">
        <button disabled={pending} onClick={() => setReview(null)}>Cancel</button>
        <button className="pp-primary" disabled={pending || review.expires <= now || !row || !book} onClick={() => {
          if (!document.hidden && recent(row?.checked, Date.now()) && review.expires > Date.now()) setPending(true);
        }}>
          {review.closing ? 'Close paper position' : 'Place paper trade'}
        </button>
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
