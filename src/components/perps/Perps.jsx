import React, { useCallback, useState } from 'react';
import { useFeed } from '../../lib/useFeed.js';
import { useLocal } from '../../lib/useLocal.js';
import { LiveMode } from '../../lib/tradingMode.js';
import { freshness, info, loadBook, loadMarkets, parseCategories, recent } from '../../lib/perps/market.js';
import { pilotKey, restorePilot } from '../../lib/perps/pilot.js';
import { Autopilot } from './Autopilot.jsx';
import { Instruments, MarketView } from './MarketView.jsx';
import { Paper } from './Paper.jsx';
import './perps.css';
import './paper.css';

const Exchange = React.lazy(() => import('./Exchange.jsx').catch(() => ({
  default: () => <p className="pp-box" role="alert">Reconnect and reload to open wallet trading. No order submitted.</p>,
})));

async function snapshot(network, coin, paper) {
  const [market, book] = await Promise.all([
    loadMarkets(network, paper), coin ? loadBook(network, coin, paper).catch(() => null) : null,
  ]);
  return { ...market, book };
}

export default function Perps({ pilot, memePractice, online, foreground, now, ...session }) {
  const live = React.useContext(LiveMode);
  const stored = useLocal(pilotKey, restorePilot, null);
  const [selected, select] = useState('BTC');
  const [network, setNetwork] = useState(live ? 'testnet' : 'mainnet');
  const [detail, setDetail] = useState(false);
  const manual = !live && network === 'mainnet' && !pilot;
  const mode = manual || pilot ? 'paper' : network;
  const coin = (pilot && stored.value?.coin) || selected;
  const enabled = online && foreground && !(live && (pilot || memePractice));
  const locked = session.trading || session.connecting;
  const choose = useCallback(symbol => { select(symbol); setDetail(true); }, []);
  function switchMode(next) {
    if (locked || memePractice) return;
    if (!['BTC', 'ETH', 'SOL'].includes(coin)) select('BTC');
    setDetail(false);
    setNetwork(next);
  }
  const contract = manual && !detail ? null : coin;
  const feed = useFeed(enabled && `${mode}:${contract}`, () => snapshot(network, contract, manual), 10000, freshness);
  const labels = useFeed(enabled && manual && 'perpCategories', async () => ({
    checked: Date.now(), names: parseCategories(await info('mainnet', { type: 'perpCategories' })),
  }));
  const rows = recent(feed.data?.checked, now) ? feed.data.rows : null;
  const row = rows?.get(coin);
  const book = row && recent(feed.data.book?.time, now) ? feed.data.book : null;
  const market = { rows, row, coin, book, online, foreground, now, change: select };
  const retry = () => { feed.retry(); if (manual) labels.retry(); };
  if (live && (pilot || memePractice)) return <main className="perps">
    <section className="pp-box">
      <h1>{pilot ? 'Swappy Autopilot' : 'Meme perps'}</h1>
      <p>This is a paper-only tool. Switch to Paper in Profile &rarr; Settings. No position will move between modes.</p>
      <a href="#perps">Go to wallet Perps</a>
    </section>
  </main>;
  const status = !(contract ? book : rows) && <div className="pp-row pp-callout" role="status">
    {!enabled ? 'Prices paused. Reconnect and keep this tab visible.' : feed.busy ? 'Checking Hyperliquid prices...' :
      <><span>{rows && !row ? `No current ${coin} market.` : 'No fresh prices. Check your connection and clock.'}</span>
        <button onClick={retry}>Refresh prices</button></>}
  </div>;
  return <main className="perps" aria-label="Hyperliquid perpetuals" data-detail={manual && detail}>
    <div className="pp-heading">
      <div>
        <span className="pp-venue">Hyperliquid <span aria-hidden="true">/</span>
          {pilot ? 'Paper agent' : !live ? 'Paper trading' : network === 'testnet' ? 'Test funds' : 'Real funds'}</span>
        <h1>{pilot ? 'Swappy Autopilot' : memePractice ? 'Meme perps' : 'Perps'}</h1>
      </div>
      {!manual && <button className="pp-jump" onClick={() => document.querySelector('.pp-ticket')?.scrollIntoView({ block: 'start' })}>
        {pilot ? 'Run settings' : 'Order ticket'} &darr;
      </button>}
      {memePractice ? <a className="pp-to-radar" href="#meme-radar">&larr; Meme Radar</a> :
      pilot ? <a className="pp-to-radar" href="#perps"><span aria-hidden="true">&larr;</span> Paper</a> :
        <div className="pp-network">
          {!live && <a href="#autopilot" className="pp-agent-link" aria-label="Autopilot">
            <img src="/swappyready.png" alt="" width="36" height="32" />Autopilot
          </a>}
          <nav aria-label="Perps network" className="pp-modes">
            {Object.entries({ testnet: 'Testnet', mainnet: 'Mainnet' }).map(([id, title]) =>
              <button key={id} disabled={locked} className={live ? `pp-${id}` : ''} aria-pressed={network === id}
                onClick={() => switchMode(id)}>{title}</button>)}
          </nav>
        </div>}
    </div>
    {manual ? <Paper {...market} {...{ detail, choose, labels, status, retry, memePractice }} back={() => setDetail(false)} /> : <>
      <Instruments rows={rows} coin={coin} change={select} locked={locked || (pilot && !!stored.value)} />
      {status}
      <div className="pp-desk">
        <MarketView {...{ coin, row, book, network, online: enabled }} />
        {pilot ? <Autopilot {...market} stored={stored} /> : !live ?
          <aside className="pp-box pp-ticket"><h2>Testnet prices</h2>
            <p>Paper mode never signs. Practice on mainnet prices or switch to Live in Settings for wallet access with test funds.</p>
            <button onClick={() => switchMode('mainnet')}>Back to paper</button>
          </aside> :
          <React.Suspense fallback={<div className="pp-box" role="status">Checking trading availability...</div>}>
            <Exchange key={network} {...market} {...session} network={network} switchMode={switchMode} />
          </React.Suspense>}
      </div>
    </>}
  </main>;
}
