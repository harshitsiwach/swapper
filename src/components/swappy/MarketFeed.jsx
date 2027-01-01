import React, { useState } from 'react';
import { haptic } from '../../lib/haptics.js';
import { feedCoins, recentTrades, tradeLifetime } from '../../lib/marketFeed.js';
import { decimal, priceLabel, usd } from '../../lib/perps/market.js';
import { Coin } from '../perps/Coin.jsx';
import { Intel } from './Boards.jsx';
import { Choices, LoadState, useFeed } from './Controls.jsx';
import './marketFeed.css';

const tickers = Object.fromEntries(feedCoins.map(coin => [coin, coin]));
const time = new Intl.DateTimeFormat(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });

function TradeTape({ coin, choose, now, compact }) {
  const { data, busy, retry } = useFeed(`public:${coin}`, () => recentTrades(coin), 15000, 30000);
  const at = Math.max(now, data?.checked ?? 0);
  const trades = data?.trades.filter(row => at - row.time < tradeLifetime).slice(0, compact ? 3 : 10);
  return <section className="sw-block market-tape">
    <div className="sw-row"><h3>Public trades</h3><Coin coin={coin} size={36} /></div>
    <Choices label="Perp contract" items={tickers} value={coin} change={choose} />
    <small>Hyperliquid mainnet &middot; {coin} perpetual &middot; USD notional</small>
    {!data ? <LoadState busy={busy} title="public trades" retry={retry} /> :
      !trades.length ? <div className="sw-row" role="status">No fills in the last minute.
        <button disabled={busy} onClick={retry}>Check again</button>
      </div> :
      <ol aria-label="Latest fills">
        {trades.map(row => <li key={row.id}>
          <b data-buy={row.buy}>{row.buy ? 'Buy' : 'Sell'}</b>
          <div><strong>{decimal(row.size)} {coin}</strong><small>at {priceLabel(row.price)}</small></div>
          <div><strong>{usd(row.notional)}</strong><small>{time.format(row.time)}</small></div>
        </li>)}
      </ol>}
    <small>Sampled every 15 seconds. These are exchange fills, not Swapper user activity or trade recommendations.</small>
  </section>;
}

export function MarketFeed({ now, online, foreground }) {
  const [tab, setTab] = useState('all');
  const [coin, setCoin] = useState('BTC');
  return <div className="sw-stack">
    <div className="sw-row">
      <h2>Market feed</h2>
      <Choices label="Feed content" items={{ all: 'All', news: 'News', trades: 'Trades' }} value={tab}
        change={next => { if (next !== tab) { haptic(); setTab(next); } }} />
    </div>
    {!online || !foreground ? <p className="sw-block" role="status">Reconnect and keep the feed open for news and public trades.</p> :
      <div className={`feed-columns feed-${tab}`}>
        {tab !== 'news' && <TradeTape {...{ coin, now }} compact={tab === 'all'}
          choose={next => { if (next !== coin) { haptic(); setCoin(next); } }} />}
        {tab !== 'trades' && <Intel section="news" limit={tab === 'all' ? 6 : 16} />}
      </div>}
  </div>;
}
