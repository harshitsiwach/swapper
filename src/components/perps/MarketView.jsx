import React, { useCallback, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { MarketChart } from '../MarketChart.jsx';
import { Sheet } from '../Sheet.jsx';
import { chartWindows, clock, compact, percent, scale } from '../../lib/market.js';
import { decimal, fundingLabel, loadCandles, marketClasses, matchesClass, priceLabel, xyzCoin } from '../../lib/perps/market.js';
import { Coin } from './Coin.jsx';

const majors = ['BTC', 'ETH', 'SOL', 'HYPE'];

function Change({ row }) {
  if (!row) return <span>--</span>;
  return <strong className={row.mark < row.previous ? 'pp-loss' : 'pp-gain'}>
    {percent(row.mark - row.previous, row.previous, true)}
  </strong>;
}

export function Instruments({ rows, coin, change, locked }) {
  const [open, setOpen] = useState(false);
  const [search, setSearch] = useState('');
  const featured = majors.filter(code => !rows || rows.has(code));
  if (!featured.includes(coin)) featured.splice(3, 1, coin);
  const visible = open && rows ? [...rows.values()]
    .filter(row => row.coin.toLowerCase().includes(search.trim().toLowerCase()))
    .sort((a, b) => a.volume === b.volume ? 0 : a.volume > b.volume ? -1 : 1) : [];
  return <div className="pp-instruments" role="group" aria-label="Perpetual markets">
    {featured.map(code => <button key={code} disabled={locked} aria-pressed={coin === code}
      onClick={() => change(code)} aria-label={`Select ${code} perpetual`}>
      <Coin coin={code} /><b>{code}</b><Change row={rows?.get(code)} />
    </button>)}
    <button className="pp-browse" disabled={locked || !rows} onClick={() => { setSearch(''); setOpen(true); }}>
      All markets <span aria-hidden="true">&#8599;</span>
    </button>
    {open && <Sheet title="Perpetual markets" onClose={() => setOpen(false)}>
      <label>Search by symbol
        <input type="search" value={search} onChange={e => setSearch(e.target.value)} maxLength={16}
          autoComplete="off" spellCheck={false} placeholder="BTC, SOL, HYPE..." />
      </label>
      <small>By 24h volume &middot; mark price / 24h change</small>
      <div className="pp-universe">
        {visible.map(row => <button key={row.coin} onClick={() => { change(row.coin); setOpen(false); }}
          aria-pressed={coin === row.coin}>
          <Coin coin={row.coin} size={32} /><b>{row.coin}</b><span>{priceLabel(row.mark)}</span><Change row={row} />
        </button>)}
        {!visible.length && <p role="status">{rows ? 'No matching market. Try another symbol.' : 'Quotes expired. Close and refresh.'}</p>}
      </div>
    </Sheet>}
  </div>;
}

function Cap({ max }) {
  return <span className="pp-cap" aria-label={`Venue maximum leverage ${max}x`}>{max}x</span>;
}

function Classes({ value, change }) {
  const group = useRef(null);
  useLayoutEffect(() => {
    const el = group.current.querySelector('[aria-pressed=true]');
    const { left, right } = group.current.getBoundingClientRect();
    const rect = el.getBoundingClientRect();
    if (rect.left < left || rect.right > right) group.current.scrollLeft += (rect.left + rect.right - left - right) / 2;
  }, [value]);
  function move(event) {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    if (!step && event.key !== 'Home' && event.key !== 'End') return;
    event.preventDefault();
    const count = marketClasses.length;
    const next = step ? (marketClasses.indexOf(value) + step + count) % count : event.key === 'Home' ? 0 : count - 1;
    change(marketClasses[next]);
    group.current.children[next].focus();
  }
  return <div ref={group} className="pp-classes" role="group" aria-label="Market category" onKeyDown={move}>
    {marketClasses.map(item => <button type="button" key={item} tabIndex={value === item ? 0 : -1}
      aria-pressed={value === item} onClick={() => change(item)}>{item}</button>)}
  </div>;
}

const MarketRows = React.memo(function MarketRows({ rows, choose }) {
  return rows.map(row => <button type="button" className="pp-market-row" id={`contract-${row.coin}`} key={row.coin}
    onClick={() => choose(row.coin)}>
    <Coin coin={row.coin} size={44} />
    <span className="pp-symbol">
      <span><b>{row.coin.split(':').at(-1)}</b><Cap max={row.max} /></span>
      <small>{xyzCoin(row.coin) && 'xyz / '}{compact(row.volume)} Vol</small>
    </span>
    <span className="pp-column">{compact(row.interest * row.mark / scale)}</span>
    <span className="pp-column">{fundingLabel(row.funding)}</span>
    <span className="pp-last"><b>{priceLabel(row.mark)}</b><Change row={row} /></span>
  </button>);
});

export function PaperMarkets({ rows, labels, initial, choose, children, status, retry }) {
  const [search, setSearch] = useState('');
  const [category, setCategory] = useState(initial);
  const [limit, setLimit] = useState(30);
  const restore = useRef(null);
  const filter = useRef(null);
  const visible = useMemo(() => rows && choose ? [...rows.values()]
    .filter(row => matchesClass(row.coin, category, labels.data?.names) && row.coin.toLowerCase().includes(search.trim().toLowerCase()))
    .sort((a, b) => a.volume === b.volume ? a.coin.localeCompare(b.coin) : a.volume > b.volume ? -1 : 1) : [],
  [rows, category, search, labels.data, choose]);
  const shown = useMemo(() => visible.slice(0, limit), [visible, limit]);
  const open = useCallback(coin => { restore.current = coin; choose(coin); }, [choose]);
  useLayoutEffect(() => {
    if (!rows || !restore.current || !filter.current) return;
    const item = document.getElementById(`contract-${restore.current}`) || filter.current;
    item.focus({ preventScroll: true });
    item.scrollIntoView({ block: 'nearest' });
    restore.current = null;
  }, [rows, choose]);
  // Retain the current search, category and place in the list while reading a chart.
  if (!choose) return null;
  const needLabels = !['All', 'Crypto', 'Memes'].includes(category);
  const noBuilders = rows && ![...rows.keys()].some(xyzCoin);
  return <section className="pp-board" aria-label="Perpetual markets">
    <div className="pp-tools">
      <label className="pp-search">
        <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
          <circle cx="10" cy="10" r="7" /><path d="m15 15 6 6" />
        </svg>
        <input type="search" aria-label="Search markets" ref={filter} placeholder="Search markets" maxLength={30}
          autoComplete="off" spellCheck={false} value={search} onChange={e => { setSearch(e.target.value); setLimit(30); }} />
      </label>
      <Classes value={category} change={next => { setCategory(next); setLimit(30); }} />
      {children}
    </div>
    <div className="pp-markets">
      <div className="pp-market-row pp-columns">
        <span>Contract / 24h volume</span>
        <span className="pp-column">Open interest</span><span className="pp-column">Funding / 1h</span>
        <span>Mark / 24h</span>
      </div>
      {status || (needLabels && labels.busy && !labels.data ? <p role="status">Loading categories...</p> :
        needLabels && (!labels.data?.names.size || noBuilders) ? <p role="status">
          Category data unavailable. Try All or <button onClick={retry}>Refresh markets</button>
        </p> : visible.length ? <>
          <MarketRows rows={shown} choose={open} />
          {visible.length > limit && <button onClick={() => setLimit(limit + 30)}>Show more markets</button>}
        </> : <p role="status">No matches. Try another symbol or category.</p>)}
    </div>
  </section>;
}

function Depth({ book, coin }) {
  const levels = [book.bids.slice(0, 5), book.asks.slice(0, 5)];
  const maximum = levels.flat().reduce((v, level) => v > level.size ? v : level.size, 0n);
  return <details className="pp-depth">
    <summary>Order book depth</summary>
    <div>{levels.map((side, i) => <div key={i}>
      <small>{i ? 'Asks' : 'Bids'} / Size in {coin}</small>
      {side.map(({ px, size }) => <div key={px} className={i ? 'pp-loss' : 'pp-gain'}
        style={{ '--level': `${size * 100n / maximum}%` }}><b>{priceLabel(px)}</b> <span>{decimal(size)}</span></div>)}
    </div>)}</div>
  </details>;
}

export function MarketView({ coin, row, book, network, online, back, status }) {
  const top = useRef(null);
  useLayoutEffect(() => {
    if (!top.current) return;
    top.current.focus({ preventScroll: true });
    window.scrollTo(0, 0);
  }, [coin]);
  return <section className={`${back ? 'pp-detail-chart' : 'pp-box'} pp-market`} aria-label={`${coin} market`}>
    <div className="pp-row">
      <div className="pp-pair">
        {back && <button ref={top} onClick={back} aria-label="Back to markets">&larr;</button>}
        <Coin coin={coin} size={back ? 44 : 38} />
        <div>
          <div className="pp-contract">
            <h2>{coin}<span>-PERP</span></h2>
            {back && row && <Cap max={row.max} />}
          </div>
          {back && <small>Hyperliquid / Paper only</small>}
        </div>
      </div>
      {!back && <div className="pp-mark"><b>{row ? priceLabel(row.mark) : '--'}</b><Change row={row} /></div>}
    </div>
    {back && <div className="pp-row pp-detail-price">
      <div><b>{row ? priceLabel(row.mark) : '--'}</b><Change row={row} /> <small>24h</small></div>
      <div><b>{row ? compact(row.interest * row.mark / scale) : '--'}</b><small>Open interest</small></div>
    </div>}
    {status}
    <MarketChart source={`${network}:${coin}`} active={online} format={priceLabel} load={range => {
      const { interval, count } = chartWindows[range];
      return loadCandles(network, coin, interval, count);
    }} />
    <div className="pp-ticker">
      <div><small>Oracle</small><b>{row ? priceLabel(row.oracle) : '--'}</b></div>
      <div><small>24h volume</small><b>{row ? compact(row.volume) : '--'}</b></div>
      {!back && <div><small>Open interest</small><b>{row ? compact(row.interest * row.mark / scale) : '--'}</b></div>}
      <div><small>Funding / 1h</small><b>{row ? fundingLabel(row.funding) : '--'}</b></div>
    </div>
    <div className="pp-quotes">
      <span>Bid <b className="pp-gain">{book ? priceLabel(book.bids[0].px) : '--'}</b></span>
      <span>Ask <b className="pp-loss">{book ? priceLabel(book.asks[0].px) : '--'}</b></span>
    </div>
    {book && <Depth book={book} coin={coin} />}
    <small>{row ? `Mark checked ${clock(row.checked)}` : 'No current mark'}</small>
  </section>;
}
