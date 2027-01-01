import { LiveMode, stillLive } from '../lib/tradingMode.js';
import React, { useLayoutEffect, useRef, useState } from 'react';
import { compact, stamp } from '../lib/market.js';
import { haptic } from '../lib/haptics.js';
import { appendMidpoint, categories, cents, checkPrediction, dollar, dollars, historyRanges, isLive, loadPredictions, marketLink, movement, odds,
  openAt, picksKey, predictionDepth, predictionHistory, predictionScenario, pricePick, recordPick, restorePicks, roundMinutes, roundSeries, roundTick, settlePick,
  sharesLabel, shareSizes, venueAccess, verifyPick } from '../lib/predictions.js';
import { useFeed } from '../lib/useFeed.js';
import { useLocal } from '../lib/useLocal.js';
import { OddsPlot } from './MarketChart.jsx';
import { Sheet } from './Sheet.jsx';
import { PaperSlide, TradeWheel, useTradeVisit } from './TradeControls.jsx';
import './predictions.css';

function timer(ms) {
  const seconds = Math.max(0, Math.ceil(ms / 1000));
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`;
}

function Timing({ m, now }) {
  if (!openAt(m, now)) return 'Window ended';
  if (m.game) return <b className="pm-live">In play</b>;
  if (isLive(m, now)) return <b className="pm-live">{roundMinutes(m)} min &middot; {timer(m.ends - now)} left</b>;
  return <>Ends {stamp(m.ends)}</>;
}

function Icon({ market }) {
  return <span className="pm-icon" aria-hidden="true">{(market.topic ?? 'PM').slice(0, 2).toUpperCase()}
    {market.icon && <img key={market.icon} loading="lazy" src={market.icon} referrerPolicy="no-referrer" alt="" width="44" height="44"
      onLoad={event => { event.currentTarget.dataset.loaded = 'true'; }}
      onError={event => { event.currentTarget.hidden = true; }} />}
  </span>;
}

const question = m => m.context ? `${m.context}: ${m.question}` : m.question;

function MarketRow({ m, now, select }) {
  return <button type="button" className="pm-row" onClick={() => { if (openAt(m, Date.now())) select(m); }}>
    <Icon market={m} />
    <span className="pm-question">{question(m)}</span>
    <span className="pm-info"><span>{m.topic}{m.volume != null && <> &middot; {compact(m.volume)} 24h</>}</span>
      {m.liquidity != null && <span className="pm-stat">{compact(m.liquidity)} liquidity</span>}
      {m.change != null && <span className="pm-stat">{m.names[0]} {movement(m.change)} 24h</span>}
      <span><Timing {...{ m, now }} /></span></span>
    <span className="pm-split" aria-hidden="true">
      <span style={{ width: odds(m.prices[0]) }} />
    </span>
    <span className="pm-prices">{m.names.map((label, i) =>
      <span key={label}><span>{label}</span> <b>{odds(m.prices[i])}</b></span>)}</span>
  </button>;
}

function Filters({ category, change, hasMinute }) {
  const group = useRef(null);
  useLayoutEffect(() => {
    const container = group.current;
    const current = container.querySelector('[aria-pressed=true]');
    const rect = current.getBoundingClientRect(), parent = container.getBoundingClientRect();
    if (rect.left < parent.left || rect.right > parent.right) container.scrollLeft += (rect.left + rect.right - parent.left - parent.right) / 2;
  }, [category, hasMinute]);
  return <div className="pm-filters" role="group" aria-label="Prediction categories" ref={group}>
    {categories.filter(label => label !== '1 min' || hasMinute || category === label).map(label =>
      <button type="button" key={label} aria-pressed={category === label} onClick={() => change(label)}>
      {label}
    </button>)}
  </div>;
}

function Board({ category, change, search, setSearch, now, select, main, quick, retry, online }) {
  const duration = category === '5 min' ? 5 : category === '1 min' ? 1 : 0;
  const term = search.trim().toLowerCase();
  const includeQuick = duration || ['All', 'Live', 'Crypto'].includes(category);
  const feeds = [!duration && main, includeQuick && quick].filter(Boolean);
  const busy = feeds.some(f => f.busy);
  const failed = feeds.some(f => !f.data && !f.busy);
  const loaded = feeds.flatMap(f => f.data?.rows ?? []);
  const unique = new Map(loaded.map(m => [m.id, m]));
  const matches = [...unique.values()].filter(m => openAt(m, now) && (!duration || roundMinutes(m) === duration) &&
    (category !== 'Live' || isLive(m, now)) && (!term || [question(m), m.slug, m.topic, ...m.names].some(t => t.toLowerCase().includes(term))));
  const home = category === 'All' && !term;
  const trending = home ? matches.filter(m => !isLive(m, now)).slice(0, 3) : [];
  const live = home ? matches.filter(m => isLive(m, now)).sort((a, b) => Number(a.game) - Number(b.game)) : [];
  const firstGame = live.findIndex(m => m.game);
  if (firstGame > 1) live.splice(1, 0, ...live.splice(firstGame, 1));
  const rest = matches.filter(m => !trending.includes(m) && !live.includes(m));
  const market = m => <MarketRow key={m.id} {...{ m, select, now }} />;
  return <>
    <div className="pm-discover">
      <Filters {...{ category, change }} hasMinute={loaded.some(m => roundMinutes(m) === 1 && openAt(m, now))} />
      <label className="pm-search">
        <svg aria-hidden="true" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2">
          <circle cx="10" cy="10" r="7" /><path d="M15 15l6 6" />
        </svg>
        <span>Search</span>
        <input type="search" placeholder="this feed" maxLength={80} autoComplete="off" spellCheck={false}
          value={search} onChange={e => setSearch(e.target.value)} />
      </label>
    </div>
    {!online ? <p role="status">Reconnect for Polymarket prices. Your paper picks are still here.</p> :
      failed && <div role="status" className="pm-note">{loaded.length ? 'Some markets are unavailable.' : 'Could not load markets.'}
        <button type="button" onClick={retry} disabled={busy}>Retry</button></div>}
    {!!trending.length && <section>
      <div className="pm-heading"><h2>Trending</h2><small>By 24h volume</small></div>
      <div className="pm-strip">{trending.map(market)}</div>
    </section>}
    {home && !!loaded.length && <section>
      <div className="pm-heading"><h2 className="pm-live">Live now</h2>
        <button type="button" onClick={() => change('Live')}>See live markets &rarr;</button></div>
      {live.length ? <div className="pm-strip pm-live-strip">{live.map(market)}</div> :
        <p role="status">{busy ? 'Checking live events...' : 'No live events in this feed.'}</p>}
    </section>}
    {!!rest.length && <section>
      <div className="pm-heading"><h2>{home ? 'More markets' : term ? 'Matches' : `${category} markets`}</h2>
        <small>{rest.length} {rest.length === 1 ? 'market' : 'markets'}</small></div>
      <div className="pm-list">{rest.map(market)}</div>
    </section>}
    {!matches.length && online && (busy ? <div role="status" className="pm-skeleton">Loading Polymarket markets...</div> :
      !failed && <div className="pm-empty" role="status">
        <p>{term ? 'Nothing matches this search in the current feed.' :
          duration ? `No live ${duration}-minute price contracts found on Polymarket.` : 'No open markets in this category.'}</p>
        <button type="button" onClick={() => { change(!term && duration === 1 ? '5 min' : 'All'); setSearch(''); }}>
          {!term && duration === 1 ? 'Check 5 min markets' : 'Show all markets'}
        </button>
      </div>)}
  </>;
}

function OddsChart({ m, side, active, book }) {
  const token = m.assets[side];
  const timed = [1, 5].includes(roundMinutes(m));
  const [range, choose] = useState(timed ? 'Round' : '1H');
  const round = timed && range === 'Round';
  const key = `${token}:${range}`;
  const feed = useFeed(active && key, () => predictionHistory(token, round ? '1H' : range), 30000, 60000);
  const sample = useFeed(round && active && book && token, () => roundTick(m, side), 1250, 4000);
  const [trail, setTrail] = useState({ token, points: [] });
  useLayoutEffect(() => {
    setTrail(prev => {
      const current = prev.token === token ? prev.points : [];
      const now = Date.now();
      const first = appendMidpoint(current, m, token, book, now);
      const points = appendMidpoint(first, m, token, sample.data?.book, now);
      return prev.token === token && points === current ? prev : { token, points };
    });
  }, [token, m, book, sample.data]);
  const ticks = trail.token === token ? trail.points : [];
  const history = feed.data?.points ?? [];
  const points = round ? roundSeries(m, history, ticks) : history;
  const latest = ticks.at(-1);
  return <div className="market-chart">
    {active && points.length ? <OddsPlot key={key} points={points} range={range} format={odds} sampleStep={round ? 60000 : historyRanges[range] * 1000} /> :
      <div className="chart-state" role="status">{!active ? 'Reconnect for chart history.' :
        feed.busy ? 'Loading odds...' : <><span>{round ? 'Waiting for a two-sided book.' : 'No history for this range.'}</span>
          <button type="button" onClick={feed.retry}>Retry chart</button></>}</div>}
    <div className="chart-controls" role="group" aria-label="Odds history">
      {[...(timed ? ['Round'] : []), ...Object.keys(historyRanges)].map(label =>
        <button type="button" key={label} aria-pressed={range === label} onClick={() => { haptic(); choose(label); }}>{label}</button>)}
    </div>
    {round && active && <small>{latest && book && Date.now() - latest.time < 5000 ? 'Book midpoint' : 'Midpoint paused'}
      {history.length && points.length > ticks.length ? ' + minute history' : ''} &middot; Not an executable price</small>}
  </div>;
}

function MarketRead({ pick, book, m, side, now }) {
  const [chance, setChance] = useState(null);
  const { bid, ask } = book ?? {};
  const scenario = pick && predictionScenario(pick, chance ?? 50);
  const runningOut = m.start && m.ends - now < 30000;
  return <aside className="pm-insight">
    <div><img src="/swappyhello.png" alt="" width="36" height="30" /><strong>Swappy AI</strong> &middot; Market read</div>
    {!openAt(m, now) ? <p>Window closed. Check the official result before counting a payout.</p> :
      !book ? <p>No current book to assess. Wait for a fresh price.</p> : <>
        {pick && <p>{pick.buying ? 'Break-even after fees' : 'Hold vs. sell threshold'} for {m.names[side]}: <b>{odds(scenario.threshold)}</b>.
          {' '}{pick.buying ? `You risk ${dollars(pick.amount)} if wrong.` : `Selling now would return about ${dollars(pick.amount)}.`}</p>}
        <p>{!ask ? 'No ask. There is no entry price.' : !bid ? 'No bid. An early exit may be impossible.' :
          `Spread ${cents(ask.price - bid.price)}. ${sharesLabel(bid.size)} at the best bid.`}
          {pick?.buying && bid && bid.size < BigInt(pick.shares) * dollar && ' The bid cannot cover a full exit.'}
          {runningOut ? ' Under 30 seconds left. A review may expire.' : ''}</p>
        {pick && <details>
          <summary>Test your probability</summary>
          <label>Your chance of {m.names[side]}: {chance == null ? 'choose a value' : `${chance}%`}
            <input type="range" min="0" max="100" step="1" value={chance ?? 50}
              onChange={e => setChance(e.target.valueAsNumber)} /></label>
          {chance != null && <p>Expected {pick.buying ? 'net P&L' : 'difference vs. selling'} at {chance}%: <b>{dollars(scenario.difference)}</b>.</p>}
          <small>Based on your assumption and a $1 winning payout, not a forecast. Check the resolution rules.</small>
        </details>}
      </>}
  </aside>;
}

function Terms({ pick, held }) {
  const gross = BigInt(pick.shares) * dollar;
  return <dl className="pm-terms">
    <div><dt>{pick.buying ? 'Ask' : 'Bid'} per share</dt><dd>{cents(pick.price)}</dd></div>
    <div><dt>Minimum</dt><dd>{sharesLabel(pick.minimum)}</dd></div>
    <div><dt>Est. taker fee</dt><dd>{dollars(pick.fee)}</dd></div>
    <div><dt>{pick.buying ? 'Stake incl. fee' : 'After fee'}</dt><dd>{dollars(pick.amount)}</dd></div>
    {pick.buying && <div><dt>Payout if correct</dt><dd>{dollars(gross)}</dd></div>}
    <div><dt>{pick.buying ? 'Profit if correct' : 'Paper P/L'}</dt>
      <dd>{dollars(pick.buying ? gross - pick.amount : pick.amount - BigInt(held.cost))}</dd></div>
  </dl>;
}

function VenueSheet({ m, now, access, close, retry }) {
  function fresh() {
    const at = Math.max(Date.now(), now);
    return stillLive() && access.available && at >= access.checked && at - access.checked < 15000 && openAt(m, at);
  }
  return <Sheet title="Leave Swapper?" onClose={close} className="trade-sheet">
    <div className="trade-content">
      <h3>{question(m)}</h3>
      {m.restricted && <strong>Polymarket marks this market as restricted.</strong>}
      <p>Polymarket checks your account and handles any real trade. Choose the outcome and check the current price, fees and rules there. You can lose your entire stake.</p>
      <p>Only the market link opens. Swapper sends no wallet, amount or order.</p>
      {!openAt(m, Date.now()) ? <p role="status">This window has ended.</p> :
        access.pending ? <p role="status">Checking market and region...</p> :
        access.available === false ? <p role="status">This market is closed or unavailable in your region. Paper only.</p> :
        !fresh() ? <><p role="status">{access.error ? 'Could not check the market or your region. Paper only.' : 'Availability check expired.'}</p>
          <button type="button" onClick={retry}>Check availability again</button></> :
          <a className="pm-action" href={marketLink(m)} target="_blank" rel="noopener noreferrer"
            onClick={event => { if (!fresh()) event.preventDefault(); close(); }}>Continue to Polymarket &#8599;</a>}
      <button type="button" className="trade-cancel" onClick={close}>Cancel</button>
    </div>
  </Sheet>;
}

function Ticket({ m, held, save, now, active, disabled }) {
  const live = React.useContext(LiveMode);
  const [side, choose] = useState(held?.side ?? 0);
  const [shares, resize] = useState(held?.shares ?? 10);
  const [review, setReview] = useState(null);
  const [external, setExternal] = useState(false);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState('');
  const { visit, revision } = useTradeVisit();
  const action = useRef(0);
  const token = m.assets[side];
  const open = openAt(m, now);
  const depth = useFeed(active && open && !review && !busy && !external && token, () => predictionDepth(m, side), 5000, 10000);
  const end = review && Math.ceil((review.expires - Math.max(now, Date.now())) / 1000);
  const quote = depth.data;
  const at = Date.now();
  const fresh = quote && openAt(m, at) && at >= quote.time && at - quote.time < 15000;
  const listing = fresh ? quote.listing : m;
  let preview, issue;
  if (fresh) {
    try { preview = pricePick(m, side, shares, !held, quote, at); }
    catch (error) { issue = error.message; }
  }
  function cancel() {
    action.current++;
    setReview(null);
    setExternal(false);
    setBusy(false);
  }
  useLayoutEffect(() => {
    cancel();
    return () => { action.current++; };
  }, [visit, active]);
  async function leave() {
    if (!live || !stillLive() || !active || busy || revision.current !== visit || !openAt(m, Date.now())) return;
    const run = ++action.current;
    setExternal({ pending: true });
    const result = await venueAccess(m).catch(() => ({ error: true }));
    if (run === action.current && revision.current === visit) setExternal(result);
  }
  async function prepare(confirming) {
    if (live || stillLive() || busy || !active || disabled || revision.current !== visit) return;
    if (!confirming) haptic('press');
    const run = ++action.current;
    setBusy(true);
    setProblem('');
    try {
      const latest = await predictionDepth(m, side);
      if (run !== action.current || revision.current !== visit || document.hidden || !navigator.onLine) return;
      if (!confirming) {
        setReview(pricePick(m, side, shares, !held, latest, Date.now()));
      } else {
        const confirmedAt = Date.now();
        verifyPick(review, latest, confirmedAt);
        save(review, confirmedAt);
        setReview(null);
      }
    } catch (error) {
      if (run !== action.current) return;
      haptic('error');
      setReview(null);
      setProblem(error.message || 'Could not check the latest price. Try again.');
    } finally {
      if (run === action.current) setBusy(false);
    }
  }
  return <div className="pm-detail">
    <section className="pm-panel">
      <div className="pm-title"><Icon market={m} /><h2>{question(m)}</h2></div>
      <div className="pm-info"><span>Polymarket &middot; {m.names[side]}</span><span><Timing {...{ m, now }} /></span></div>
      {open && active && <div className="pm-book">
        {fresh ? <>
          <small>Book {new Date(quote.time).toLocaleTimeString()}</small>
          <b>Bid {cents(quote.bid?.price)}</b><b>Ask {cents(quote.ask?.price)}</b>
        </> : <small>{depth.busy || busy || review || external ? 'Checking the book...' : 'No fresh book'}</small>}
      </div>}
      <OddsChart {...{ m, side, active }} book={fresh ? quote : null} />
      {(listing.liquidity != null || listing.change != null) && <dl className="pm-terms">
        {listing.change != null && <div><dt>24h change</dt><dd>{movement(side ? -listing.change : listing.change)}</dd></div>}
        {listing.liquidity != null && <div><dt>Liquidity</dt><dd>{compact(listing.liquidity)}</dd></div>}
      </dl>}
      {listing.rules && <details><summary>Resolution rules</summary><p>{listing.rules}</p></details>}
      <small>Source: {m.source || 'Polymarket market rules'}</small>
    </section>
    <section className="pm-panel pm-ticket">
      <h2>{live ? 'Live estimate' : held ? 'Your paper position' : 'Paper prediction'}</h2>
      {held ? <strong>{m.names[side]} &middot; {shares} shares for {dollars(BigInt(held.cost))}</strong> :
        <div className="pm-outcomes" role="group" aria-label="Select outcome">
          {m.names.map((name, i) => <button key={name} type="button" disabled={busy}
            onClick={() => { haptic(); choose(i); setProblem(''); }} aria-pressed={side === i}>
            <span>{name}</span><b>{odds(listing.prices[i])}</b></button>)}
        </div>}
      {!held && <><small>Indicative odds &middot; review uses the current ask</small>
        <b>Shares</b>
        <div inert={busy}>
          <TradeWheel values={shareSizes} value={shares} label="shares" change={n => { resize(n); setProblem(''); }} />
        </div>
      </>}
      {preview ? <Terms pick={preview} held={held} /> : <div className="pm-note" role="status">
        {!open ? 'This window has ended. Check My picks for results.' : !active ? 'Reconnect for current prices.' :
          busy || review || external || depth.busy && !quote ? 'Checking current prices...' : issue || 'No fresh order book. Trading may be paused.'}
        {open && active && !review && !busy && !external && !depth.busy && <button type="button" onClick={depth.retry}>Refresh</button>}
      </div>}
      {problem && <p role="alert">{problem}</p>}
      {!live ? <>
      <button type="button" className="pm-action" aria-busy={busy} disabled={disabled || !preview || busy} onClick={() => prepare(false)}>
        {busy ? 'Checking price...' : held ? 'Review paper sale' : 'Review paper prediction'}
      </button>
      <small>Virtual only. {held ? 'Sell all shares or wait for a result.' : 'If wrong, you lose the paper stake.'}</small>
      </> : <>
      <small>Real funds. Review and confirm on Polymarket. Only the market link is shared.</small>
      <button type="button" className="pm-action" disabled={busy || !active || !open} onClick={leave}>
        Open on Polymarket &#8599;
      </button>
      </>}
      <MarketRead key={token} pick={preview} book={fresh ? quote : null} {...{ m, side, now }} />
    </section>
    {external && <VenueSheet m={m} now={now} access={external} close={cancel} retry={leave} />}
    {review && <Sheet className="trade-sheet" title="Review paper prediction" onClose={cancel}>
      <div className="trade-content">
        <h3>{question(m)}</h3>
        <b>{review.buying ? 'Buy' : 'Sell'} {review.shares} {review.market.names[review.side]} shares</b>
        <Terms pick={review} held={held} />
        <p>Polymarket &middot; <Timing {...{ m, now }} /> &middot; {busy ? 'Checking the price...' : end > 0 ? `Price valid for ${end}s` : 'Review expired. Go back for a new price.'}</p>
        <small>Source: {m.source || 'Polymarket market rules'}</small>
        <small>Virtual only. {held ? '' : 'A loss pays $0. '}Price changes or insufficient depth cancel this review.</small>
        <PaperSlide buy={!held} disabled={busy || !active || end <= 0} confirm={() => prepare(true)} />
        <button type="button" className="trade-cancel" onClick={cancel}>Go back</button>
      </div>
    </Sheet>}
  </div>;
}

function Position({ row, select, settle, now, active }) {
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const m = row.market;
  const revision = useRef(0);
  useLayoutEffect(() => () => { revision.current++; }, [active]);
  async function check() {
    const version = revision.current;
    setMessage('');
    setBusy(true);
    try {
      const { winner } = await checkPrediction(m);
      if (revision.current !== version) return;
      if (winner == null) setMessage('No confirmed winner yet. Check again later.');
      else settle(winner);
    } catch { setMessage('Could not verify a result. No change to your position.'); }
    finally { setBusy(false); }
  }
  return <article className="pm-panel pm-position">
    <h3>{question(m)}</h3>
    <span>{m.names[row.side]} &middot; {row.shares} shares &middot; {dollars(BigInt(row.cost))} staked</span>
    {row.entryPrice != null && <small>Entry {cents(BigInt(row.entryPrice))} per share &middot; {dollars(BigInt(row.entryFee))} fee</small>}
    <small>{stamp(row.opened)} &middot; {row.result || (m.game ? 'Check for a result' : <Timing {...{ m, now }} />)}</small>
    {row.result ? <strong>Returned {dollars(BigInt(row.returned))} &middot; P/L {dollars(BigInt(row.returned) - BigInt(row.cost))}</strong> :
      <div className="pm-tools">
        {openAt(m, now) && <button type="button" disabled={!active || busy} onClick={() => select(m)}>Paper exit</button>}
        <button type="button" disabled={!active || busy} onClick={check}>{busy ? 'Checking...' : 'Check result'}</button>
      </div>}
    {!row.result && message && <small role="status">{message}</small>}
  </article>;
}

export default function Predictions({ online, foreground, now }) {
  const live = React.useContext(LiveMode);
  const [category, change] = useState('All');
  const [search, setSearch] = useState('');
  const [ticket, setTicket] = useState(null);
  const selected = ticket?.market;
  const [positions, show] = useState(false);
  const [notice, setNotice] = useState('');
  const store = useLocal(picksKey, restorePicks, []);
  const rows = live ? [] : store.value ?? [];
  const active = online && foreground;
  const listing = active && !positions && !selected;
  const main = useFeed(listing && !category.endsWith(' min') && category, () => loadPredictions(category), 30000, 45000);
  const quick = useFeed(listing && ['All', 'Live', 'Crypto', '5 min', '1 min'].includes(category) &&
    `rounds-${category === '1 min' ? 1 : 5}-${Math.floor(now / 60000)}`, () => loadPredictions(category, true), 15000, 20000);
  const heading = useRef(null);
  const previous = useRef(null);
  const firstVisit = useRef(true);
  function select(m) {
    previous.current = document.activeElement;
    const held = rows.find(p => p.market.id === m.id && !p.result);
    setTicket({ market: held ? { ...m, ...held.market } : m, held });
    setNotice('');
  }
  useLayoutEffect(() => {
    if (firstVisit.current) { firstVisit.current = false; return; }
    if (!selected && previous.current?.isConnected) previous.current.focus();
    else {
      window.scrollTo(0, 0);
      heading.current.focus({ preventScroll: true });
    }
  }, [selected, positions]);
  function save(review, at) {
    if (live || stillLive()) return;
    if (store.save(recordPick(rows, review, at))) {
      haptic('success');
      setTicket(null);
      show(true);
      setNotice(review.buying ? 'Paper prediction saved.' : 'Sold on paper.');
    } else haptic('error');
  }
  return <main className="predictions">
    <div className="pm-heading">
      <div><h1 ref={heading} tabIndex={-1}>{positions && !selected ? 'My picks' : 'Predictions'}</h1>
        <small>Polymarket &middot; {live ? 'Live via Polymarket' : 'Paper trading'}</small></div>
      {selected || positions ?
        <button type="button" onClick={() => { if (selected) setTicket(null); else show(false); setNotice(''); }}>
          &larr; {selected && positions ? 'My picks' : 'Markets'}
        </button> :
        !live && <button type="button" onClick={() => show(true)}>My picks{rows.length ? ` (${rows.filter(r => !r.result).length})` : ''}</button>}
    </div>
    {!live && store.error && <p role="alert">{store.error}</p>}
    {notice && <p className="pm-note" role="status">{notice} No real funds moved.</p>}
    {selected ? <Ticket key={selected.id} m={selected} held={ticket.held}
      {...{ active, save, now }} disabled={!!store.error} /> :
      positions ? <>
        <p>Virtual stakes on this device only. Check results against Polymarket after resolution.</p>
        {!rows.length && <p>No paper picks yet. Open a market to review one.</p>}
        <div className="pm-positions">{rows.map(row => <Position key={`${row.market.id}:${row.opened}`}
          {...{ row, select, now, active }} settle={winner => store.save(settlePick(rows, row, winner))} />)}</div>
      </> : <Board {...{ category, change, search, setSearch, select, now, main, quick, online }}
        retry={() => { main.retry(); quick.retry(); }} />}
  </main>;
}
