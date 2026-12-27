import React, { useEffect, useMemo, useRef, useState } from 'react';
import { baseUnitsToDecimalString } from '../../lib/amount.js';
import {
  allocations, backtest, change, fastOptions, fee, lesson, openingCash, paperKey, paperLedger, paperTotal,
  recordFill, sizes, slowOptions, strategyRun, windows,
} from '../../lib/lab.js';
import { history, money, price, rates, stamp } from '../../lib/market.js';
import { Choices, ConfirmButton, ConfirmDialog, LoadState, MarketSelect, Series, useFeed, useLocal } from './Controls.jsx';

const modes = { compare: 'Backtest', trend: 'Moving average', paper: 'Paper trade' };
const options = (items, suffix = '') => Object.fromEntries(items.map(n => [n, n + suffix]));
const fillLabel = f => f.dollars ? `Buy ${sizes[f.dollars]} of ${f.symbol}` : `Sell all ${f.symbol}`;

export function ReplayControls({ plan, update, paper }) {
  return <div className="sw-row sw-replay-controls">
    <div><small>Market</small><MarketSelect symbol={plan.symbol} change={symbol => update({ symbol })} /></div>
    {!paper && <div><small>History window</small>
      <Choices label="History window" items={windows} value={plan.period} change={period => update({ period })} /></div>}
    <div><small>Virtual budget</small>
      <Choices label="Virtual budget" items={sizes} value={plan.size} change={size => update({ size })} /></div>
  </div>;
}

export function RuleEditor({ rule, setRule }) {
  return <div className="sw-rule">
    {[
      ['fast', 'Fast samples', options(fastOptions)], ['slow', 'Slow samples', options(slowOptions)],
      ['allocation', 'Cash per entry', options(allocations, '%')],
    ].map(([key, label, items]) => <div key={key} className="sw-row"><b>{label}</b>
      <Choices label={label} items={items} value={String(rule[key])} change={v => setRule({ ...rule, [key]: Number(v) })} />
    </div>)}
    <p>Buy when the fast average is above the slow one. Sell when it falls to or below it. Use the next sample for each fill.
      No borrowing or shorting.</p>
  </div>;
}

function Score({ name, run, start }) {
  return <div>
    <h3>{name}</h3><strong>{money(run.end)}</strong><b>{change(run.end, start)}</b>
    <span>Worst dip <b>{run.drawdown}</b></span>
    <span>Time invested <b>{run.exposure}</b></span>
    <span>Fees <b>{money(BigInt(run.entries.length + run.exits.length) * fee)}</b></span>
  </div>;
}

export function useReplay({ symbol, size, period }) {
  const reload = useRef(false);
  const { data, busy, retry } = useFeed(`${symbol}-${period}`, () => {
    // A valid chart can be too sparse for a replay. Bypass its cache only on explicit retry.
    const fresh = reload.current;
    reload.current = false;
    return history(symbol, period, fresh);
  });
  const result = useMemo(() => {
    if (!data) return null;
    try { return backtest(data.points, size, period, Date.now()); } catch { return null; }
  }, [data, size, period]);
  return { result, busy, retry: () => { reload.current = true; retry(); } };
}

export function Replay({ plan }) {
  const { symbol, period, rule } = plan;
  const { result, busy, retry } = useReplay(plan);
  const other = useMemo(() => result && strategyRun(result, rule), [result, rule]);
  const label = rule.kind === 'trend' ? `SMA ${rule.fast}/${rule.slow}` : rule.kind === 'dip' ? `${rule.drop}% dip` : 'Four buys';
  if (!result) return <section className="sw-block">
    <LoadState busy={busy} retry={retry} title="Coinbase history" />
    {!busy && <small>Try another market or window. Missing or stale samples can invalidate a run.</small>}
  </section>;
  if (!other) return <p className="sw-block" role="status">Too few samples. Choose a shorter slow average or a different window.</p>;
  const { entries, exits, setback } = other;
  const trades = [...entries, ...exits].sort((a, b) => a - b);
  return <section className="sw-block">
    <div className="sw-row"><h3>Historical replay &middot; {symbol} {windows[period]}</h3>
      <small>Coinbase / {result.points.length} USD samples</small></div>
    <div className="sw-scores">
      <Score name="Buy once" run={result.once} start={result.start} />
      <Score name={label} run={other} start={result.start} />
    </div>
    <p>Starting with $10,000 in virtual cash, this plan would finish at <b>{money(openingCash - result.start + other.end)}</b> including
      the untouched cash. Returns above apply only to the {money(result.start)} budget.</p>
    <Series key={`${symbol}-${period}`} points={result.once.curve} title="Once" secondary={other.curve} label={label} format={money} />
    <div className="sw-lesson">
      <small>SWAPPY EXPLAINS</small>
      <p>{lesson(result, other, rule.kind)}</p>
      {setback && <p><b>Worst dip: {other.drawdown}.</b> The plan lost {money(setback.loss)} {setback.from === setback.to
        ? `at the first buy on ${stamp(setback.to)}.` : `from ${stamp(setback.from)} to ${stamp(setback.to)}.`}</p>}
    </div>
    <details>
      <summary>{label} &middot; {entries.length} {entries.length === 1 ? 'buy' : 'buys'}, {exits.length} {exits.length === 1 ? 'sale' : 'sales'}</summary>
      {!trades.length && <p>No entry signal. All funds stayed in cash.</p>}
      {trades.map(i => <div key={i} className="sw-line"><span>{entries.includes(i) ? 'Buy' : 'Sell'} / {stamp(result.points[i].time)}</span>
        <b>{price(result.points[i].value)}</b></div>)}
    </details>
    <small>{rule.kind === 'trend' ? 'Averages count observations, not days. Sampling intervals vary.' : rule.kind === 'dip'
      ? 'A signal uses the previous price. The next price can be very different.'
      : 'Four buys split the budget evenly, starting at the first price and then every quarter of the window.'}
      {' '}Both include unspent cash and $0.50 per trade. Open positions are valued without a final sale. No slippage. Not a forecast or a quote.</small>
  </section>;
}

function Performance({ book }) {
  const [all, setAll] = useState(false);
  const rows = book.equity.map(({ time, value }, i) => ({ time, value, label: fillLabel(book.fills[i]) })).reverse();
  return <section className="sw-block">
    <h3>Performance history</h3>
    <small>Portfolio value after each trade / return since the $10,000 start. Gaps mean a price was missing at the time.</small>
    {rows.slice(0, all ? undefined : 5).map((row, i) => <div key={`${row.time}-${i}`} className="sw-line">
      <span>{row.label}<small>{stamp(row.time)}</small></span>
      <b>{row.value == null ? 'Unavailable' : `${money(row.value)} / ${change(row.value, openingCash)}`}</b>
    </div>)}
    {rows.length > 5 && <button onClick={() => setAll(!all)}>{all ? 'Show recent' : 'Show all trades'}</button>}
  </section>;
}

function Paper({ symbol, choose, size, now, storageKey }) {
  const storage = useLocal(storageKey, data => paperLedger(data).fills, []);
  const book = useMemo(() => storage.value && paperLedger(storage.value), [storage.value]);
  const { data, busy, retry } = useFeed('paper', rates, 45000);
  const [pending, setPending] = useState(null);
  const [message, setMessage] = useState('');
  const total = book && paperTotal(book, data, now);
  const available = data?.checked <= Date.now() && now - data.checked <= 60000 && data.values[symbol];
  function preview(dollars) {
    setMessage('');
    setPending({ fill: { symbol, dollars, time: data.checked, value: String(available) }, snapshot: data });
  }
  function confirm() {
    try {
      if (!navigator.onLine) throw new Error('Reconnect for a fresh paper price.');
      const updated = recordFill(book.fills, pending.fill, pending.snapshot, Date.now());
      if (storage.save(updated)) setMessage('Paper trade recorded. No real funds moved.');
    } catch (error) { setMessage(error.message); }
    setPending(null);
  }
  return <>
    <section className="sw-block">
      {storage.error && <p role="alert">{storage.error}</p>}
      {book && <>
        <div className="sw-paper">
          <small>PAPER VALUE</small><h2>{total == null ? 'Unavailable' : money(total)}</h2>
          {total == null ? <p>Every open position needs a fresh price.</p> : <b>{change(total, openingCash)} since start</b>}
          <div className="sw-line">Cash <b>{money(book.cash)}</b></div>
          {!Object.keys(book.positions).length && <p>No coins yet. Choose a market and budget to practice.</p>}
          {Object.entries(book.positions).map(([held, units]) =>
            <button key={held} onClick={() => choose(held)}>{baseUnitsToDecimalString(units, 12)} {held}</button>)}
        </div>
        {available ? <>
          <div className="sw-row"><h3>{symbol} {price(available)}</h3><small>Coinbase / {stamp(data.checked)}</small></div>
          <div className="sw-actions">
            <button className="sw-primary" disabled={book.cash < BigInt(size) * 100n} onClick={() => preview(size)}>Paper buy {symbol}</button>
            {!!book.positions[symbol] && <button onClick={() => preview(null)}>Paper sell all {symbol}</button>}
            {total == null && <button onClick={retry}>Refresh prices</button>}
          </div>
          {book.cash < BigInt(size) * 100n && <p>Not enough virtual cash. Choose a smaller amount or sell a position.</p>}
        </> : <LoadState title="Coinbase prices" busy={busy} retry={retry} />}
      </>}
      <span role="status">{message}</span>
      <small>Starts with $10,000 virtual cash. Each paper trade costs $0.50, without slippage.
        The simulated trades and their prices stay in this browser.</small>
      {(!book || !!book.fills.length) && <ConfirmButton label="Reset paper portfolio" title="Reset paper portfolio?"
        action="Reset" onConfirm={() => { if (storage.save(null)) setMessage('Paper portfolio reset.'); }}>
        Erase all simulated trades and restart with $10,000 in virtual cash. Your wallets and orders won't change.
      </ConfirmButton>}
    </section>
    {pending && <ConfirmDialog title="Confirm paper trade" action="Record paper trade"
      onConfirm={confirm} onCancel={() => setPending(null)}>
      <p className="sw-callout">{fillLabel(pending.fill)} at {price(BigInt(pending.fill.value))} per coin.</p>
      <p>Coinbase / {stamp(pending.fill.time)}. Includes a $0.50 simulated fee. Only your virtual balance changes.</p>
    </ConfirmDialog>}
    {!!book?.fills.length && <Performance book={book} />}
  </>;
}

export function StrategyLab({ request, favorites, onTopic, now, openMarket, storageKey = paperKey }) {
  const [mode, setMode] = useState(request.mode || 'compare');
  const [settings, setSettings] = useState({ symbol: request.symbol || favorites[0],
    period: request.period || 'month', size: request.size || '500' });
  const [rule, setRule] = useState({ kind: 'trend', fast: 5, slow: 20, allocation: 100 });
  const { symbol, size } = settings;
  const update = patch => setSettings({ ...settings, ...patch });
  const plan = { ...settings, rule: mode === 'trend' ? rule : { kind: 'split' } };
  useEffect(() => { onTopic({ symbols: [symbol], focus: symbol, period: 'week' }); }, [onTopic, symbol]);
  return <div className="sw-stack">
    <section className="sw-block">
      <div className="sw-row"><h2>Strategy Lab</h2><span className="sticker sticker-pink">SIMULATION ONLY</span></div>
      <Choices label="Simulation" items={modes} value={mode} change={setMode} />
      <ReplayControls plan={settings} update={update} paper={mode === 'paper'} />
      {mode === 'trend' && <RuleEditor {...{ rule, setRule }} />}
      <div className="sw-row"><small>No wallet, quotes or real funds.</small>
        {mode !== 'paper' && openMarket && <button onClick={() => openMarket({ plan })}>Review in Strategy Market</button>}
      </div>
    </section>
    {mode === 'paper' ? <Paper {...{ symbol, size, now, storageKey }} choose={symbol => update({ symbol })} /> : <Replay plan={plan} />}
  </div>;
}
