import React, { useEffect, useMemo, useState } from 'react';
import { CHAIN_META, getAssetById } from '../../lib/assets.js';
import { baseUnitsToDecimalString, formatAmountDisplay } from '../../lib/amount.js';
import { clock, money, rates } from '../../lib/market.js';
import { withTimeout } from '../../lib/payment.js';
import { loadMarkets } from '../../lib/perps/market.js';
import { newBook, paperKey, restoreBook } from '../../lib/perps/paper.js';
import { mainnetSnapshot, paperSnapshot, portfolioSnapshot } from '../../lib/portfolio.js';
import { dollars, picksKey, restorePicks } from '../../lib/predictions.js';
import { radarKey, shortMint } from '../../lib/radar.js';
import { radarPositions } from '../../lib/radarPaper.js';
import { symbols } from '../../lib/swappy.js';
import { LiveMode } from '../../lib/tradingMode.js';
import { TokenBadge } from '../Icon.jsx';
import { Coin } from '../perps/Coin.jsx';
import { Choices, useFeed, useLocal } from './Controls.jsx';
import './portfolio.css';

const usd = cents => cents == null ? '--' : money(cents);
const signed = cents => cents > 0n ? `+${money(cents)}` : usd(cents);

function Balance({ live, total, breakdown = [], caption, privateMode }) {
  const parts = breakdown.filter(row => row.cents > 0n);
  const sum = parts.reduce((n, row) => n + row.cents, 0n);
  let offset = 0;
  const slices = parts.map(({ label, cents }, i) => {
    const percent = Number(cents * 10000n / sum) / 100;
    const start = offset;
    offset += percent;
    return { label, percent, start, fill: `var(--ring-${i % 5})` };
  });
  return <section className="pf-hero" aria-label={live ? 'Live wallet balance' : 'Paper Perps balance'}>
    <div>
      <span className="pf-tag" data-live={live}>{live ? 'Live / Real funds' : 'Paper / Virtual'}</span>
      <strong className="pf-total">{privateMode ? 'Hidden' : usd(total)}</strong>
      <small>{caption}</small>
    </div>
    <div className="pf-rings">
      <svg viewBox="0 0 104 104" aria-hidden="true">
        <circle cx="52" cy="52" r="44" stroke="var(--line)" />
        {slices.map(({ label, percent, start, fill }) =>
          <circle key={label} cx="52" cy="52" r="44" pathLength="100" stroke={fill}
            strokeDasharray={`${percent - (slices.length > 1 ? Math.min(1, percent / 4) : 0)} 100`}
            strokeDashoffset={-start} transform="rotate(-90 52 52)" />)}
        <circle cx="52" cy="52" r="32" stroke="var(--line)" strokeWidth="2" />
      </svg>
      <img src="/swappyready.png" alt="" width="62" height="52" />
    </div>
    {!!slices.length && <div className="pf-key">{slices.map(({ label, percent, fill }) =>
      <span key={label}><i style={{ background: fill }} />{label} <b>{percent}%</b></span>)}</div>}
  </section>;
}

function Performance({ realized, unrealized, live, note }) {
  return <section className="pf-performance" aria-label="Profit and loss">
    {[['Realized P&L', realized], ['Unrealized P&L', unrealized]].map(([label, value], i) =>
      <div key={label}>
        <small>{label}</small>
        <strong data-sign={value > 0n ? 'gain' : value < 0n ? 'loss' : ''}>{signed(value)}</strong>
        <small>{i ? 'Open positions' : live ? 'Last 24 hours' : 'Since reset'}</small>
      </div>)}
    <small>{note}</small>
  </section>;
}

function Suggestion({ children, link = '#swappy', action = 'Ask Swappy' }) {
  return <aside className="pf-tip">
    <div><b>Swappy AI</b><p>{children}</p></div>
    <a href={link}>{action} <span aria-hidden="true">&rarr;</span></a>
  </aside>;
}

function PaperHoldings({ online, foreground }) {
  const book = useLocal(paperKey, restoreBook, newBook(), true);
  const radar = useLocal(`${radarKey}:paper`, radarPositions, [], true);
  const picks = useLocal(picksKey, restorePicks, [], true);
  const open = picks.value?.filter(p => !p.result) ?? [];
  const closed = picks.value?.filter(p => p.result) ?? [];
  const marks = useFeed(online && foreground && !!book.value?.positions.length && 'portfolio-marks',
    () => loadMarkets('mainnet', true), 10000, 15000);
  const snapshot = book.value && paperSnapshot(book.value, marks.data?.rows, Date.now());
  const exposed = snapshot?.positions.length > 0;
  const missing = snapshot?.total == null;
  return <>
    <Balance {...snapshot} live={false} caption="Manual Perps equity in virtual USD" />
    <Performance {...snapshot} note="Paper Perps only. Realized includes fees and observed funding. Not a forecast." />
    {book.error && <p role="alert">Paper history unavailable. Check the Perps account before continuing.</p>}
    {missing && exposed && <div className="sw-row" role="status">
      {marks.busy ? 'Checking open positions...' : 'Missing fresh marks. Equity is unknown.'}
      <button onClick={marks.retry} disabled={!online || marks.busy}>Refresh marks</button>
    </div>}
    <section className="pf-list">
      <div className="sw-row"><h3>Holdings</h3><small>Hyperliquid / Paper</small></div>
      {snapshot && <div className="pf-holding">
        <TokenBadge asset={getAssetById('base.usdc')} size={38} />
        <div><b>USDC</b><small>Virtual cash / Hyperliquid</small></div>
        <div><b>{money(snapshot.available)}</b><small>Available</small></div>
      </div>}
      {snapshot?.positions.map(p => <div className="pf-holding" key={p.coin}>
        <Coin coin={p.coin} size={38} /><div><b>{p.coin} / {p.side} {p.leverage}x</b>
          <small>{p.size} contracts / Hyperliquid</small></div>
        <div><b>{usd(p.cents)}</b><small>Isolated equity</small></div>
      </div>)}
    </section>
    {(open.length > 0 || !!closed.length || !!radar.value?.length || picks.error || radar.error) && <section className="pf-list">
      <h3>Other paper positions</h3>
      <small>Separate simulations. Entry costs are not current values or part of the Perps balance.</small>
      {(picks.error || radar.error) && <p role="alert">Some local positions could not be read.</p>}
      {radar.value?.map(p => <a className="pf-position" key={p.mint} href="#meme-radar">
        <div><b>{p.symbol} / Solana</b><small>{baseUnitsToDecimalString(BigInt(p.units), p.decimals)} / {shortMint(p.mint)}</small></div>
        <div>${p.size}<small>Entry</small></div></a>)}
      {open.map(p => <a className="pf-position" key={p.market.id} href="#predictions">
        <div><b>{p.market.question}</b><small>Polymarket / {p.shares} {p.market.names[p.side]} shares</small></div>
        <div>{dollars(BigInt(p.cost))}<small>Entry</small></div></a>)}
      {!!closed.length && <small>Last {closed.length} closed predictions / Net {dollars(closed.reduce((n, p) =>
        n + BigInt(p.returned) - BigInt(p.cost), 0n))}</small>}
    </section>}
    <Suggestion link="#perps" action={exposed ? 'Review positions' : 'Explore Perps'}>
      {missing ? 'Wait for a complete balance before comparing risk.' : exposed ?
        `You have ${snapshot.positions.length} open. Check isolated margin and liquidation levels before increasing leverage.` :
        'No open Perps. Try a small position on paper and compare the fee with your planned exit.'}
    </Suggestion>
  </>;
}

function startPair(from) {
  return { from, to: from === 'base.usdc' ? 'ethereum.eth' : 'base.usdc' };
}

function Holdings({ portfolio, request, online, foreground, onReview, go, readPerps }) {
  const now = Date.now();
  const [snapshot, setSnapshot] = useState(null);
  const [account, setAccount] = useState(null);
  const [network, setNetwork] = useState('all');
  const [hideSmall, setHideSmall] = useState(false);
  const active = online && foreground && snapshot?.portfolio === portfolio && snapshot?.checked <= now && now - snapshot.checked < 90000;
  const pending = active && !snapshot.rows;
  const spot = useFeed(active && 'prices', rates, 60000, 90000);
  const current = foreground && online && readPerps && account?.read === readPerps ? account : null;
  const performance = mainnetSnapshot(current?.result, now);
  useEffect(() => {
    const clear = () => { setSnapshot(null); setAccount(null); };
    clear();
    document.addEventListener('visibilitychange', clear);
    window.addEventListener('pagehide', clear);
    return () => {
      document.removeEventListener('visibilitychange', clear);
      window.removeEventListener('pagehide', clear);
    };
  }, [portfolio, online, foreground, readPerps]);
  async function checkPerps() {
    if (!readPerps || !online || !foreground || current?.busy) return;
    const request = { read: readPerps, busy: true };
    setAccount(request);
    let result;
    try { result = await readPerps(); } catch { /* Unavailable, not zero. */ }
    setAccount(old => old === request ? { read: readPerps, result } : old);
  }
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
  const holdings = active && snapshot.rows ? portfolioSnapshot(
    snapshot.rows.filter(({ asset }) => network === 'all' || asset.chain === network), spot.data, now) : null;
  const visible = holdings && holdings.rows.filter(row => !hideSmall || row.cents === null || row.cents >= 100n);
  const title = request.symbol ? `${request.symbol} holdings` :
    request.scope === 'stable' ? 'My stablecoins' : request.scope === 'networks' ? 'Value by network' : 'Holdings';
  const breakdown = holdings?.breakdown.filter(row => row.cents > 0n).map(row => ({ ...row, label: CHAIN_META[row.chain].name }));
  const lead = breakdown?.[0];
  return <>
    <Balance live total={holdings?.total} breakdown={breakdown} privateMode={!portfolio}
      caption={`${network === 'all' ? title : networks[network]} / USD${pending ? ' / Checking...' :
        holdings ? ` / ${clock(snapshot.checked)}` : ''}`} />
    <Performance live {...performance} note={performance ? `Hyperliquid mainnet / ${usd(performance.equity)} account equity, separate from wallet value. Net of fees and funding.` :
      'P&L covers Hyperliquid mainnet only. Wallet balances alone do not show cost basis.'} />
    {readPerps && <div className="sw-row">
      <small>Read your Privy Ethereum address on Hyperliquid. No signing.</small>
      <button onClick={checkPerps} disabled={!online || !!current?.busy}>{current?.busy ? 'Checking Perps...' : 'Check Perps P&L'}</button>
      {current && !current.busy && (!performance || performance.realized == null) &&
        <small role="status">{current.result?.unavailable ?? 'Incomplete or expired history. Refresh before comparing.'}</small>}
    </div>}
    <section className="pf-list" aria-busy={!!pending}>
    <div className="sw-row"><h3>{title}</h3>
      {(request.scope || request.symbol) && <button onClick={() => go({ page: 'portfolio' })}>All holdings</button>}
    </div>
    {!portfolio ? <p>Balances are hidden. Choose Show balances in Profile to enable a check.</p> :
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
          {holdings.total == null && <p role="status">{spot.busy ? 'Checking USD prices...' :
            'Total unavailable. Some balances or prices could not be checked.'}</p>}
          {network === 'all' && request.scope === 'networks' && breakdown.map(row =>
            <div className="sw-row" key={row.chain}><b>{row.label}</b>{usd(row.cents)}</div>)}
          <label className="sw-check"><input type="checkbox" checked={hideSmall}
            onChange={e => setHideSmall(e.target.checked)} /> Hide under $1 (list only)</label>
          {!visible.length && <p>No holdings above this filter.</p>}
          {visible.map(({ asset, amount, cents }) => <div className="pf-holding" key={asset.id}>
            <TokenBadge asset={asset} size={38} />
            <div><b>{asset.ticker}</b><small>{CHAIN_META[asset.chain].name}</small></div>
            <div><b>{usd(cents)}</b><small>{amount == null ? 'Unavailable' : formatAmountDisplay(amount, 77)} {asset.ticker}</small></div>
            <div className="pf-actions">
            {symbols.includes(asset.ticker) && <button onClick={() => go({ page: 'alerts', symbol: asset.ticker })}>Set {asset.ticker} alert</button>}
            <button aria-label={`Start swap from ${asset.ticker} on ${CHAIN_META[asset.chain].name}`}
              onClick={() => onReview(startPair(asset.id))}>Swap</button>
            </div>
          </div>)}
          <small>Prices are Coinbase USD references, not executable quotes. Balances hide after 90 seconds or on leaving the app.</small>
        </>}
      </>}
    </section>
    <Suggestion>{lead ? `${lead.label} is your largest visible network at ${money(lead.cents)}. Keep some native gas available before moving tokens.` :
      holdings?.total === 0n ? 'No supported balances here. Check the connected network before sending funds.' :
        'Check connected holdings before comparing networks. Missing prices stay unknown.'}</Suggestion>
  </>;
}

export function Portfolio({ request, go, portfolio, online, foreground, onReview, readPerps }) {
  const live = React.useContext(LiveMode);
  const selection = useMemo(() => portfolio && portfolio.filter(({ asset }) =>
    request.scope === 'stable' ? asset.kind === 'stable' : !request.symbol || request.symbol === asset.ticker
  ), [portfolio, request]);
  return <div className="sw-stack pf-board">
    <h2>My portfolio</h2>
    {live ? <Holdings portfolio={selection} {...{ request, online, foreground, onReview, go, readPerps }} /> :
      <PaperHoldings {...{ online, foreground }} />}
  </div>;
}
