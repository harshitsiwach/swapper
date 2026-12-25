import React, { useMemo } from 'react';
import { change, fee, sizes, windows } from '../../lib/lab.js';
import { duration, money, price, stamp } from '../../lib/market.js';
import { forwardReport, intervalLabels, newTrack, restoreTracks, winLabel } from '../../lib/performance.js';
import { signedUSD } from '../../lib/perps/market.js';
import { pilotKey, pilotNet, plans, restorePilot } from '../../lib/perps/pilot.js';
import { readStrategy, strategyKey } from '../../lib/strategies.js';
import { Coin } from '../perps/Coin.jsx';
import { MarketIcon, Series, useLocal } from './Controls.jsx';
import { rules } from './StrategyMarket.jsx';
import { useTrackPrices } from './useTrackPrices.js';

const pnl = cents => (cents > 0n ? '+' : '') + money(cents);

function Journal({ report, plan }) {
  const { run, wins, net, realized, gaps, points } = report;
  const rule = rules[plan.rule.kind];
  const events = [...new Set([...run.entries, ...run.exits, ...gaps])].sort((a, b) => b - a);
  return <details>
    <summary>Risk &amp; decisions</summary>
    <div className="sw-stack">
      <div className="sw-line">Realised P&amp;L <b>{pnl(realized)}</b></div>
      <div className="sw-line">Open P&amp;L <b>{pnl(net - realized)}</b></div>
      <div className="sw-line">Win rate on exits <b>{winLabel(wins, run.exits.length)}</b></div>
      <p>{rule.explain(plan)} <b>Risk:</b> {rule.risk}</p>
      <small>Dip and trend signals fill at the next sample. Refreshing the spot price does not trigger a trade.</small>
      {!events.length && <p>No fills yet. The budget is still in cash.</p>}
      {events.map(i => {
        const buy = run.entries.includes(i), scheduled = plan.rule.kind === 'split';
        return <div className="sw-line" key={i}>
          <div>
            <small>{stamp(points[i].time)}</small>
            {gaps.includes(i) && <p>Price gap. Missed signals skipped.</p>}
            {(buy || run.exits.includes(i)) && <>
              {scheduled ? 'Scheduled buy' : buy ? 'Paper buy' : 'Paper exit'}
              {!scheduled && <small>{rule.name} signal at {price(points[i - 1].value)} on the previous sample.</small>}
            </>}
          </div>
          <b>{price(points[i].value)}</b>
        </div>;
      })}
    </div>
  </details>;
}

function ForwardCard({ item, report, begin, busy, openMarket }) {
  const plan = readStrategy(item.code);
  const { symbol, period, size, rule } = plan;
  const { name } = rules[rule.kind];
  const ended = item.since && Date.now() >= item.since + duration(period);
  const last = report?.points.at(-1);
  return <article className="sw-block sw-agent" aria-label={`${symbol} ${name}`}>
    <div className="sw-row">
      <div className="sw-actions">
        <MarketIcon symbol={symbol} size={40} />
        <div><h3>{name}</h3><small>{symbol} / {sizes[size]} / {windows[period]}</small></div>
      </div>
      <span className="sw-agent-status">{!item.since ? 'Undated' : ended ? 'Window ended' : report ? 'Tracking' : 'Awaiting prices'}</span>
    </div>
    {!item.since ? <>
      <p>This older copy has no saved start date. Start a new record without including past prices.</p>
      <button className="sw-primary" onClick={begin}>Track from today</button>
    </> : <>
      <small>Since {stamp(item.since)}{last && ` / ${item.mark ? 'Spot check' : 'Decision price'} ${price(last.value)} at ${stamp(last.time)}`}</small>
      {report ? <>
        <div className="sw-scores">
          {[[report.run, 'Copy'], [report.once, 'Buy once']].map(([run, label]) => <div key={label}>
            <span>{label}<b>{change(run.end, report.start)}</b></span>
            <strong>{money(run.end)}</strong>
            <small>{pnl(run.end - report.start)} net</small>
          </div>)}
        </div>
        {item.samples.length > 1 && <Series points={report.run.curve} secondary={report.once.curve}
          title="Copy equity" label="Buy once" format={money} />}
        <div className="sw-stats">
          <span>Worst drawdown<b>{report.run.drawdown}</b></span>
          <span>Closed trades<b>{report.run.exits.length}</b></span>
          <span>Fees<b>{money(BigInt(report.run.entries.length + report.run.exits.length) * fee)}</b></span>
        </div>
        <p className="sw-callout">{ended ? 'Tracking ended. Showing the last available value.' : report.decision}</p>
        {!ended && <small>Decision samples: {item.samples.length} / at least {intervalLabels[period]} apart.
          {item.samples.length === 1 && ' The chart needs a second scheduled price.'}</small>}
        {!!report.gaps.length && <p className="sw-agent-warning">Price gaps. Missed signals and scheduled buys are skipped.</p>}
        <Journal {...{ report, plan }} />
      </> : busy ? <div className="sw-loading" role="status">Checking Coinbase for the first price...</div> :
        <p>{ended ? 'Window ended without a recorded price.' : 'Waiting for the first post-copy price. Refresh when online.'}</p>}
    </>}
    <button onClick={() => openMarket({ plan, original: item.code })}>Inspect rules &amp; historical replay</button>
  </article>;
}

function PilotCard() {
  const { value: pilot, error } = useLocal(pilotKey, restorePilot, null, true);
  const net = pilot && pilotNet(pilot);
  return <section className="sw-block sw-agent-pilot">
    <div className="sw-row"><h3>Swappy Autopilot</h3><span className="sticker sticker-pink">PAPER PERPS</span></div>
    {error ? <p role="alert">Can't verify the saved run. Check storage and reopen Autopilot.</p> : pilot ? <>
      <div className="sw-actions">
        <Coin coin={pilot.coin} /><b>{pilot.coin} / {plans[pilot.rule.kind]}</b>
        <span className="sw-agent-status">{pilot.status === 'finished' ? 'Finished' : 'Paused here'}</span>
      </div>
      <div className="sw-stats">
        <span>Net at last check<b>{net === null ? '--' : signedUSD(net)}</b></span>
        <span>Virtual budget<b>{sizes[pilot.budget]}</b></span>
        {pilot.score && <span>Win rate on exits<b>{winLabel(pilot.score.wins, pilot.score.closed)}</b></span>}
      </div>
      <small>Last check: {stamp(pilot.last)}</small>
      <p>{pilot.status === 'watching' ? 'Leaving Autopilot pauses this run. Review before resuming.' : pilot.reason}</p>
      <details>
        <summary>Decision journal</summary>
        {pilot.book.log.map(({ time, text }, i) => <div className="sw-line" key={i}><small>{stamp(time)}</small><p>{text}</p></div>)}
      </details>
    </> : <p>No run yet. Preview a rule against Hyperliquid prices, then review it before starting.</p>}
    <small>Separate virtual balance. Only runs in the foreground on the Autopilot screen. No wallet access.</small>
    <a href="#autopilot">Open Autopilot &rarr;</a>
  </section>;
}

export function AgentDashboard({ openMarket, online }) {
  const library = useLocal(strategyKey, restoreTracks, [], true);
  const tracks = library.value;
  const { busy, data, retry } = useTrackPrices(library);
  const reports = useMemo(() => tracks?.map(forwardReport) ?? [], [tracks]);
  const priced = reports.filter(Boolean);
  const wins = priced.reduce((n, r) => n + r.wins, 0);
  const closed = priced.reduce((n, r) => n + r.run.exits.length, 0);
  const active = tracks?.filter(t => t.since && Date.now() < t.since + duration(readStrategy(t.code).period)).length;
  function begin(item) {
    library.save(tracks.map(row => row === item ? newTrack(item.code, Date.now()) : row));
  }
  return <div className="sw-stack sw-agents">
    <section className="sw-block sw-agent-board">
      <div className="sw-row"><h2>Agent dashboard</h2><span className="sticker sticker-lime">PAPER ONLY</span></div>
      {library.error ? <p role="alert">Couldn't verify your copies. Check browser storage, then reopen the dashboard.</p> :
        tracks.length ? <>
          <div className="sw-agent-score">
            <div>
              <small>Spot copies / net P&amp;L</small>
              <strong>{priced.length ? pnl(priced.reduce((n, r) => n + r.net, 0n)) : '--'}</strong>
            </div>
            <div><small>Tracking</small><b>{active} / {tracks.length}</b></div>
            <div><small>Win rate on exits</small><b>{winLabel(wins, closed)}</b></div>
          </div>
          <small>{priced.length === tracks.length ? 'Each copy uses its own virtual budget and last available price.' :
            `${priced.length} of ${tracks.length} priced. Unpriced copies are excluded.`}</small>
          <div className="sw-actions">
            <button className="sw-primary" onClick={() => openMarket({ view: 'copies' })}>Manage copies</button>
            {tracks.some(item => item.since) && <button onClick={retry} disabled={busy || !online}>
              {busy ? 'Checking prices...' : 'Refresh prices'}
            </button>}
          </div>
          {!online ? <p role="status">Offline. Showing saved checks only.</p> :
            data?.partial && <p role="status">Some prices are unavailable. Refresh to retry.</p>}
        </> : <div className="sw-agent-empty">
          <img src="/swappyready.png" alt="" width="120" height="100" />
          <div>
            <h3>Your first agent</h3>
            <p>Copy a spot rule and see how it does from today against buying once. No wallet needed.</p>
            <button className="sw-primary" onClick={() => openMarket({})}>Copy a strategy &rarr;</button>
          </div>
        </div>}
    </section>
    {tracks?.map((item, i) => <ForwardCard key={item.code} item={item} report={reports[i]} busy={busy}
      begin={() => begin(item)} openMarket={openMarket} />)}
    {!!tracks?.length && <small>Coinbase USD prices since saving, not a historical backtest. Checks run on this screen.
      Each simulated fill costs $0.50. Open holdings are valued without an exit fee or slippage.</small>}
    <PilotCard />
  </div>;
}
