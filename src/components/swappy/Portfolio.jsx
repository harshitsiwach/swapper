import React, { useEffect, useMemo, useState } from 'react';
import { watchlist } from '../../lib/alerts.js';
import { ASSETS, CHAIN_META } from '../../lib/assets.js';
import { formatAmountDisplay } from '../../lib/amount.js';
import { clock, metric, money, periods, price, pulse, rates } from '../../lib/market.js';
import { withTimeout } from '../../lib/payment.js';
import { portfolioSnapshot } from '../../lib/portfolio.js';
import { STORAGE_KEYS } from '../../lib/store.js';
import { defaultBoard, symbols } from '../../lib/swappy.js';
import { TokenBadge } from '../Icon.jsx';
import { Choices, ConfirmButton, LoadState, MarketIcon, Series, useFeed, useLocal } from './Controls.jsx';

function startPair(from) {
  return { from, to: from === 'base.usdc' ? 'ethereum.eth' : 'base.usdc' };
}

function Holdings({ portfolio, request, spot, online, onReview, go }) {
  const now = Date.now();
  const [snapshot, setSnapshot] = useState(null);
  const [network, setNetwork] = useState('all');
  const [hideSmall, setHideSmall] = useState(false);
  const active = online && snapshot?.portfolio === portfolio && snapshot?.checked <= now && now - snapshot.checked < 90000;
  const pending = active && !snapshot.rows;
  const markets = symbols.filter(s => portfolio?.some(entry => entry.symbol === s));
  const day = useFeed(active && markets.join(','), () => pulse(markets, 'day'), 60000);
  useEffect(() => {
    const clear = () => setSnapshot(null);
    clear();
    document.addEventListener('visibilitychange', clear);
    window.addEventListener('pagehide', clear);
    return () => {
      document.removeEventListener('visibilitychange', clear);
      window.removeEventListener('pagehide', clear);
    };
  }, [portfolio, online]);
  async function check() {
    if (!portfolio?.length || pending || !navigator.onLine || document.hidden) return;
    const request = { portfolio, checked: Date.now() };
    setSnapshot(request);
    setNetwork('all');
    const rows = await Promise.all(portfolio.map(async ({ asset, read }) => {
      try { return { asset, amount: await withTimeout(read(), 15000) }; }
      catch { return { asset, amount: null }; }
    }));
    setSnapshot(current => current === request ? { ...request, rows } : current);
  }
  const networks = Object.fromEntries((portfolio ?? []).map(({ asset }) => [asset.chain, CHAIN_META[asset.chain].name]));
  const holdings = active && snapshot.rows && portfolioSnapshot(
    snapshot.rows.filter(({ asset }) => network === 'all' || asset.chain === network), spot, now, day.data);
  const visible = holdings && holdings.rows.filter(row => !hideSmall || row.cents === null || row.cents >= 100n);
  const title = request.symbol ? `${request.symbol} holdings` :
    request.scope === 'stable' ? 'My stablecoins' : request.scope === 'networks' ? 'Value by network' : 'Wallet holdings';
  return <section className="sw-block" aria-busy={!!pending}>
    <div className="sw-row"><h3>{title}</h3>
      {(request.scope || request.symbol) && <button onClick={() => go({ page: 'portfolio' })}>All holdings</button>}
    </div>
    {!portfolio ? <p>Balances are hidden. <a href="#swap">Show balances on Swap</a> to enable a check.</p> :
      !portfolio.length ? <p>{request.symbol || request.scope ? 'No matching connected assets. ' : ''}
        <a href="#wallets" aria-haspopup="dialog">Connect a wallet</a> to check the active EVM network or Solana token accounts.</p> :
      !online ? <p role="status">Reconnect to check balances.</p> : <>
        <p>Check registered tokens on {Object.values(networks).join(' and ')}. Their public RPCs will see your connected
          addresses. No signing or balance storage. Swappy does not send balances to a model.</p>
        <div className="sw-actions">
          <button className="sw-primary" disabled={!!pending} onClick={check}>
            {pending ? 'Checking balances...' : holdings ? 'Refresh balances' : 'Check balances'}
          </button>
          {active && <button onClick={() => setSnapshot(null)}>Hide balances</button>}
        </div>
        {holdings && <>
          {Object.keys(networks).length > 1 && <Choices label="Network" items={{ all: 'All networks', ...networks }}
            value={network} change={setNetwork} />}
          <div className="sw-callout" role="status">{holdings.total == null ?
            'Total unavailable. Some balances or prices could not be checked.' : `Supported holdings: ${money(holdings.total)}`}
            <small>Balances checked {clock(snapshot.checked)}. Not a full wallet valuation.</small>
          </div>
          {network === 'all' && (request.scope === 'networks' || holdings.breakdown.length > 1) &&
            holdings.breakdown.map(row => <div key={row.chain} className="sw-line">
              <span>{CHAIN_META[row.chain].name}</span><b>{money(row.cents)}</b>
            </div>)}
          <small>24h price effect uses today's units and sampled Coinbase prices, not your P&amp;L.
            Excludes trades, transfers and fees.</small>
          <label className="sw-check"><input type="checkbox" checked={hideSmall}
            onChange={e => setHideSmall(e.target.checked)} /> Hide under $1 (list only)</label>
          {!visible.length && <p>No holdings above this filter.</p>}
          {visible.map(({ asset, amount, cents, effect }) => <div className="sw-line" key={asset.id}>
            <div className="sw-actions">
              <TokenBadge asset={asset} size={32} />
              <div><b>{amount == null ? 'Unavailable' : formatAmountDisplay(amount, 77)} {asset.ticker}</b>
                <small>{CHAIN_META[asset.chain].name} / {cents == null ? 'No valuation' : money(cents)}</small>
                {cents > 0n && <small>24h effect: {effect == null ? day.busy ? 'Checking...' : 'Unavailable' :
                  `${effect > 0n ? '+' : ''}${money(effect)}`}</small>}
              </div>
            </div>
            <button aria-label={`Start swap from ${asset.ticker} on ${CHAIN_META[asset.chain].name}`}
              onClick={() => onReview(startPair(asset.id))}>Swap</button>
          </div>)}
          <small>Prices are Coinbase USD references, not executable quotes. Balances hide after 90 seconds or on leaving the app.</small>
        </>}
      </>}
  </section>;
}

function Detail({ symbol, go, onReview, online }) {
  const [period, setPeriod] = useState('day');
  const assets = ASSETS.filter(a => a.ticker === symbol);
  const [from, setFrom] = useState(assets[0].id);
  const { data, retry, busy } = useFeed(`${symbol}-${period}`, () => pulse([symbol], period), 60000);
  const row = data?.rows[0];
  return <section className="sw-block">
    <div className="sw-row">
      <h3>{symbol} / USD</h3>
      <Choices label="Price window" items={periods} value={period} change={setPeriod} />
    </div>
    {row ? <>
      <Series key={period} title={symbol} points={row.points} format={price} />
      <div className="sw-stats">
        <span>Change<b>{metric(row, 'change')}</b></span>
        <span>Low<b>{price(row.low.value)}</b></span>
        <span>High<b>{price(row.high.value)}</b></span>
      </div>
      <small>Coinbase sampled prices, not exchange highs and lows.</small>
    </> : <LoadState title={`${symbol} chart`} retry={retry} busy={busy} />}
    <div className="sw-actions">
      <button onClick={() => go({ page: 'alerts', symbol })}>Set {symbol} alert</button>
      <button onClick={() => go({ page: 'research', symbol, period })}>Research {symbol}</button>
    </div>
    <div className="sw-actions">
      <label className="sw-market">Send from
        <select value={from} onChange={e => setFrom(e.target.value)}>
          {assets.map(a => <option key={a.id} value={a.id}>{CHAIN_META[a.chain].name}</option>)}
        </select>
      </label>
      <button className="sw-primary" disabled={!online} onClick={() => onReview(startPair(from))}>Swap {symbol}</button>
    </div>
    <small>Opens a blank amount on Swap. Nothing is sent.</small>
  </section>;
}

export function Portfolio({ request, go, portfolio, now, online, onReview, onTopic }) {
  const list = useLocal(STORAGE_KEYS.watchlist, watchlist, defaultBoard.symbols);
  const picks = list.value ?? defaultBoard.symbols;
  const [draft, setDraft] = useState(null);
  const [focus, setFocus] = useState(request.symbol ?? picks[0]);
  const selection = useMemo(() => portfolio && portfolio.filter(({ asset }) =>
    request.scope === 'stable' ? asset.kind === 'stable' : !request.symbol || request.symbol === asset.ticker
  ), [portfolio, request]);
  const { data, busy, retry } = useFeed('prices', rates, 60000);
  const spot = data?.checked <= Date.now() && now - data.checked < 90000 ? data : null;
  useEffect(() => { onTopic({ focus, symbols: [focus] }); }, [focus, onTopic]);
  return <div className="sw-stack">
    <h2>My portfolio</h2>
    <Holdings portfolio={selection} {...{ request, spot, online, onReview, go }} />
    <section className="sw-block">
      <div className="sw-row">
        <h3>Watchlist</h3>
        {!draft && <button disabled={!list.value} onClick={() => setDraft(picks)}>Edit watchlist</button>}
      </div>
      {draft ? <>
        <Choices label="Watchlist markets" value={draft} items={Object.fromEntries(symbols.map(s => [s, s]))}
          change={setDraft} multiple />
        <small>{draft.length ? `Order: ${draft.join(' / ')}` : 'Choose at least one market.'} Separate from Swappy Memory and token favorites.</small>
        <div className="sw-actions">
          <button className="sw-primary" disabled={!draft.length} onClick={() => {
            if (list.save(draft)) { setDraft(null); if (!draft.includes(focus)) setFocus(draft[0]); }
          }}>Save watchlist</button>
          <button onClick={() => { list.resetError(); setDraft(null); }}>Cancel</button>
        </div>
      </> : <>
        {picks.map(symbol => <button key={symbol} className="sw-ticker" aria-pressed={symbol === focus} onClick={() => setFocus(symbol)}>
          <MarketIcon symbol={symbol} /><b>{symbol}</b>
          <strong>{spot?.values[symbol] ? price(spot.values[symbol]) : busy ? 'Checking...' : 'Unavailable'}</strong>
          <span aria-hidden="true">&#8595;</span>
        </button>)}
        {spot && <small>Coinbase / USD / Checked {clock(spot.checked)}. Select a market to explore.</small>}
        {(!spot || spot.partial) && <LoadState title="complete prices" busy={busy} retry={retry} />}
      </>}
      {list.error && <p role="alert">{list.error}</p>}
      {!list.value && <ConfirmButton label="Reset watchlist" title="Reset watchlist?" action="Reset"
        onConfirm={() => list.save(null)}>
        Restore BTC, ETH and SOL on this device. Your alerts, saved pairs and token favorites will stay.
      </ConfirmButton>}
    </section>
    <Detail key={focus} symbol={focus} {...{ go, online, onReview }} />
  </div>;
}
