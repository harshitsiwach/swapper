import React, { useState } from 'react';
import { useFeed } from '../../lib/useFeed.js';
import { useLocal } from '../../lib/useLocal.js';
import { freshness, loadBook, loadMarkets, recent } from '../../lib/perps/market.js';
import { pilotKey, restorePilot } from '../../lib/perps/pilot.js';
import { Autopilot } from './Autopilot.jsx';
import { Instruments, MarketView } from './MarketView.jsx';
import { Paper } from './Paper.jsx';
import './perps.css';

const Exchange = React.lazy(() => import('./Exchange.jsx').catch(() => ({
  default: () => <p className="pp-box" role="alert">Reconnect and reload to open wallet trading. No order submitted.</p>,
})));

async function snapshot(network, coin) {
  const [market, book] = await Promise.all([
    loadMarkets(network), loadBook(network, coin).catch(() => null),
  ]);
  return { ...market, book };
}

export default function Perps({ pilot, online, foreground, now, ...session }) {
  const stored = useLocal(pilotKey, restorePilot, null);
  const [selected, select] = useState('BTC');
  const [mode, setMode] = useState('paper');
  const coin = (pilot && stored.value?.coin) || selected;
  const network = mode === 'testnet' ? 'testnet' : 'mainnet';
  const enabled = online && foreground;
  const locked = session.trading || session.connecting;
  function switchMode(next) {
    if (locked) return;
    if (next !== 'paper' && !['BTC', 'ETH', 'SOL'].includes(coin)) select('BTC');
    setMode(next);
  }
  const feed = useFeed(enabled && `${network}:${coin}`, () => snapshot(network, coin), 10000, freshness);
  const rows = recent(feed.data?.checked, now) ? feed.data.rows : null;
  const row = rows?.get(coin);
  const book = row && recent(feed.data.book?.time, now) ? feed.data.book : null;
  const market = { rows, row, coin, book, online, foreground, now, change: select };
  const loading = feed.busy && !feed.data;
  return <main className="perps" aria-label="Hyperliquid perpetuals">
    <div className="pp-heading">
      <div>
        <span className="pp-venue">Hyperliquid <span aria-hidden="true">/</span>
          {pilot ? 'Paper agent' : mode === 'paper' ? 'Perpetuals' : mode === 'testnet' ? 'Testnet' : 'Mainnet'}</span>
        <h1>{pilot ? 'Swappy Autopilot' : 'Perps'}</h1>
      </div>
      <button className="pp-jump" onClick={() => document.querySelector('.pp-ticket')?.scrollIntoView({ block: 'start' })}>
        {pilot ? 'Run settings' : 'Order ticket'} &darr;
      </button>
      <nav aria-label="Trading mode" className="pp-modes">
        {pilot ? <a href="#perps"><span aria-hidden="true">&larr;</span> Paper</a> :
          Object.entries({ paper: 'Paper', testnet: 'Testnet', mainnet: 'Live' }).map(([id, title]) =>
            <button key={id} disabled={locked} className={`pp-${id}`} aria-pressed={mode === id}
              onClick={() => switchMode(id)}>{title}</button>)}
        <a href="#autopilot" aria-disabled={locked} onClick={event => { if (locked) event.preventDefault(); }}
          aria-current={pilot ? 'page' : undefined}>
          <img src="/swappyready.png" alt="" width="44" height="37" />Autopilot
        </a>
      </nav>
    </div>
    <Instruments rows={rows} coin={coin} change={select} locked={locked || (pilot && !!stored.value)} />
    {!book && <div className="pp-row pp-callout" role="status">
      {!enabled ? 'Prices paused. Reconnect and keep this tab visible.' : loading ? 'Checking Hyperliquid prices...' :
        <><span>{rows && !row ? `No current ${coin} market.` : 'No fresh prices. Check your connection and clock.'}</span>
          <button onClick={feed.retry}>Refresh prices</button></>}
    </div>}
    <div className="pp-desk">
      <MarketView {...{ coin, row, book, network, online: enabled }} />
      {pilot ? <Autopilot {...market} stored={stored} /> : mode === 'paper' ? <Paper {...market} /> :
        <React.Suspense fallback={<div className="pp-box" role="status">Checking trading availability...</div>}>
          <Exchange key={network} {...market} {...session} network={network} switchMode={switchMode} />
        </React.Suspense>}
    </div>
  </main>;
}
