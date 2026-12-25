import React, { useState } from 'react';
import { Sheet } from '../Sheet.jsx';
import { clock, compact, percent, scale, stamp } from '../../lib/market.js';
import { decimal, fundingLabel, intervals, loadCandles, priceLabel } from '../../lib/perps/market.js';
import { useFeed } from '../../lib/useFeed.js';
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

function Candles({ candles, interval }) {
  const [index, setIndex] = useState(null);
  const last = candles.length - 1;
  const focus = Math.min(index ?? last, last), current = candles[focus];
  const min = candles.reduce((n, c) => c.low < n ? c.low : n, candles[0].low);
  const max = candles.reduce((n, c) => c.high > n ? c.high : n, candles[0].high);
  const peak = candles.reduce((n, c) => c.volume > n ? c.volume : n, 1n);
  const step = intervals[interval], span = candles[last].time - candles[0].time + step;
  const slot = 640 * step / span;
  const x = c => slot / 2 + (c.time - candles[0].time) * 640 / span;
  const y = v => max === min ? 100 : 190 - Number((v - min) * 18000n / (max - min)) / 100;
  const quote = `O ${priceLabel(current.open)}  H ${priceLabel(current.high)}  L ${priceLabel(current.low)}  C ${priceLabel(current.close)}`;
  function inspect(event) {
    const bounds = event.currentTarget.getBoundingClientRect();
    const target = (event.clientX - bounds.left) * 640 / bounds.width;
    setIndex(candles.reduce((i, c, n) => Math.abs(x(c) - target) < Math.abs(x(candles[i]) - target) ? n : i, 0));
  }
  return <figure className="pp-candles">
    <figcaption><b>{stamp(current.time)}</b><span>{quote}</span></figcaption>
    <div className="pp-plot">
      <div className="pp-graph">
        <svg viewBox="0 0 640 230" preserveAspectRatio="none" role="img"
          aria-label={`${candles.length} ${interval} candles. Low ${priceLabel(min)}, high ${priceLabel(max)}. Volume bars underneath.`}>
          {[10, 70, 130, 190].map(h => <path key={h} d={`M0 ${h}H640`} stroke="currentColor" opacity=".2" strokeDasharray="3 5" />)}
          {candles.map(c => {
            const mid = x(c), top = y(c.high), bottom = y(c.low);
            const height = Number(c.volume * 2800n / peak) / 100;
            return <g key={c.time} className={c.open > c.close ? 'pp-bear' : 'pp-bull'}>
              <path d={`M${mid} ${top}V${bottom}`} stroke="currentColor" strokeWidth="1.45" />
              <rect x={mid - slot * .35} y={Math.min(y(c.open), y(c.close))} width={slot * .7}
                height={Math.max(1.5, Math.abs(y(c.open) - y(c.close)))} stroke="currentColor" />
              <rect x={mid - slot * .35} y={230 - height} width={slot * .7} height={height} opacity=".65" />
            </g>;
          })}
          <path d={`M${x(current)} 0V230 M0 ${y(current.close)}H640`} fill="none" stroke="currentColor" strokeDasharray="4 3" />
          <circle cx={x(current)} cy={y(current.close)} r="3.5" fill="currentColor" />
        </svg>
        <input type="range" aria-label="Inspect candle" min="0" max={last} value={focus}
          aria-valuetext={`${stamp(current.time)}, ${quote}`} onPointerMove={inspect} onPointerDown={inspect}
          onChange={event => setIndex(event.target.valueAsNumber)} onPointerLeave={() => setIndex(null)} />
      </div>
      <div className="pp-axis" aria-hidden="true">
        {[3n, 2n, 1n, 0n].map(t => <span key={t}>{priceLabel(min + (max - min) * t / 3n)}</span>)}
      </div>
    </div>
    <div className="pp-row"><small>{stamp(candles[0].time)}</small><small>{stamp(candles[last].time)}</small></div>
  </figure>;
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

export function MarketView({ coin, row, book, network, online }) {
  const [interval, select] = useState('15m');
  const key = `${network}:${coin}:${interval}`;
  const feed = useFeed(online && key, () => loadCandles(network, coin, interval), 60000, 75000);
  return <section className="pp-box pp-market" aria-label={`${coin} market`}>
    <div className="pp-row">
      <div className="pp-pair"><Coin coin={coin} size={38} /><h2>{coin}<span>-PERP</span></h2></div>
      <div className="pp-mark"><b>{row ? priceLabel(row.mark) : '--'}</b><Change row={row} /></div>
    </div>
    <div className="pp-ticker">
      <div><small>Oracle</small><b>{row ? priceLabel(row.oracle) : '--'}</b></div>
      <div><small>24h volume</small><b>{row ? compact(row.volume) : '--'}</b></div>
      <div><small>Open interest</small><b>{row ? compact(row.interest * row.mark / scale) : '--'}</b></div>
      <div><small>Funding / 1h</small><b>{row ? fundingLabel(row.funding) : '--'}</b></div>
    </div>
    <div className="pp-row pp-intervals">
      <div className="pp-group" role="group" aria-label="Candle interval">
        {Object.keys(intervals).map(value => <button key={value} aria-pressed={interval === value}
          onClick={() => select(value)}>{value}</button>)}
      </div>
      <small>{row ? `Mark checked ${clock(row.checked)}` : 'No current mark'}</small>
    </div>
    {feed.data ? <Candles key={key} candles={feed.data.candles} interval={interval} /> :
      <div className="pp-placeholder" role="status">
        {!online ? 'Reconnect for chart prices.' : feed.busy ? 'Loading candles...' :
          <button onClick={feed.retry}>Retry candle history</button>}
      </div>}
    <div className="pp-quotes">
      <span>Bid <b className="pp-gain">{book ? priceLabel(book.bids[0].px) : '--'}</b></span>
      <span>Ask <b className="pp-loss">{book ? priceLabel(book.asks[0].px) : '--'}</b></span>
    </div>
    {book && <Depth book={book} coin={coin} />}
  </section>;
}
