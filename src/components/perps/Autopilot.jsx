import React, { useEffect, useState } from 'react';
import { allocations, drops, fastOptions, sizes, slowOptions } from '../../lib/lab.js';
import { duration, percent, stamp } from '../../lib/market.js';
import { starterRules, strategyKey } from '../../lib/strategies.js';
import { restoreTracks, winLabel } from '../../lib/performance.js';
import { useLocal } from '../../lib/useLocal.js';
import { intervals, loadCandles, priceLabel, signedUSD, units, usd } from '../../lib/perps/market.js';
import { equity } from '../../lib/perps/paper.js';
import {
  advancePilot, finishPilot, horizons, lossLimits, pausePilot, pilotNet, plans, profitTargets, proposePilot, replayIntervals, replayPilot, resumePilot, startPilot,
} from '../../lib/perps/pilot.js';
import { Sheet } from '../Sheet.jsx';
import { Coin } from './Coin.jsx';
import { Journal, PaperPositions } from './Paper.jsx';
import { Facts, Segments } from './Ticket.jsx';

const options = (values, suffix) => Object.fromEntries(values.map(n => [n, `${n}${suffix}`]));

function summary({ rule, period }) {
  if (rule.kind === 'split') return `Go long in four equal installments over ${horizons[period]}. Skip missed buys.`;
  if (rule.kind === 'dip') return `Use half the cash to go long after a ${rule.drop}% drop from a high. Sell on recovery to that high.`;
  return `Go long with ${rule.allocation}% of cash when the ${rule.fast}-sample average exceeds the ${rule.slow}-sample average. Sell otherwise.`;
}

function Proposal({ apply, ready }) {
  const [prompt, setPrompt] = useState('Watch SOL with $500. Buy a 5% dip. Stop if I lose $50.');
  const [error, setError] = useState('');
  function propose(event) {
    event.preventDefault();
    if (!ready) return;
    try {
      const plan = proposePilot(prompt);
      apply(plan);
      setError('');
      const details = event.currentTarget.closest('details');
      details.open = false;
      details.querySelector('summary').focus();
    } catch (problem) { setError(problem.message); }
  }
  return <details className="pp-proposal">
    <summary>Write a plan or paste a code</summary>
    <form onSubmit={propose}>
      <label>Paper plan or SWAPPY1 code
        <textarea rows="3" maxLength={181} value={prompt} spellCheck={false} autoComplete="off" aria-invalid={!!error}
          aria-describedby={error ? 'pp-proposal-error' : undefined}
          onChange={event => { setPrompt(event.target.value); setError(''); }} />
      </label>
      <small>Use the example for a one-day plan, or paste a code from Strategy Market. Try &ldquo;Follow the trend&rdquo; or &ldquo;Make four buys&rdquo; instead of a dip. Nothing starts until you confirm.</small>
      {error && <p id="pp-proposal-error" role="alert">{error}</p>}
      {!ready && <small role="status">Waiting for the current list of markets. Your plan stays here.</small>}
      <button type="submit" disabled={!ready}>Fill in settings</button>
    </form>
  </details>;
}

function Replay({ plan, row, online }) {
  const [result, setResult] = useState(null);
  const [busy, setBusy] = useState(false);
  const interval = replayIntervals[plan.period];
  async function run() {
    setBusy(true);
    try {
      const count = duration(plan.period) / intervals[interval] + 2;
      const history = await loadCandles('mainnet', plan.coin, interval, count);
      setResult({ ...replayPilot(plan, row, history), time: history.checked });
    } catch { setResult({ error: 'Could not replay a complete window. Try a shorter run or another market.' }); }
    finally { setBusy(false); }
  }
  return <div className="pp-backtest">
    <button disabled={!row || !online || busy} onClick={run}>{busy ? 'Checking history...' : `Backtest ${horizons[plan.period]}`}</button>
    {result?.error ? <p role="alert">{result.error}</p> : result && <div role="status">
      <Facts rows={[
        ['Virtual balance', usd(result.end)], ['Net return', percent(result.end - units(plan.budget), units(plan.budget), true)],
        ['Worst drawdown', result.drawdown], ['Entries', result.entries],
      ]} />
      <p>{result.reason}</p>
      <small>As of {stamp(result.time)}. Uses {interval} closes, not live samples. Assumes 0.05% slippage and 0.045% fees per fill.
        Excludes funding and moves within candles. Not a forecast.</small>
    </div>}
  </div>;
}

export function Autopilot({ stored, coin, change, row, rows, book, now, online, foreground }) {
  const pilot = stored.value;
  const copies = useLocal(strategyKey, restoreTracks, []);
  const [config, configure] = useState({ rule: starterRules[1], budget: '500', period: 'day', leverage: 1, loss: 10, target: 0 });
  const [confirm, setConfirm] = useState('');
  const [error, setError] = useState('');
  // Permission to run is scoped to this visible screen. Never restore it from storage.
  const [armed, arm] = useState(false);
  const active = armed && pilot?.status === 'watching' && !stored.error;
  const available = online && foreground && !!row && !!book;
  const update = patch => configure(old => ({ ...old, ...patch }));
  const plan = pilot || { ...config, coin };
  const { rule, budget, period, leverage, loss, target = 0 } = plan;
  const updateRule = patch => update({ rule: { ...rule, ...patch } });
  const limit = units(budget) * BigInt(loss) / 100n;
  const value = pilot && equity(pilot.book, rows, now);
  useEffect(() => {
    if (!online || !foreground) { arm(false); setConfirm(''); }
    if (!active) return;
    let next = pilot;
    if (!available || document.hidden) next = pausePilot(pilot, Date.now(), 'Paused while away or without a fresh price.');
    else if (!confirm) next = advancePilot(pilot, row, book, Date.now());
    if (next !== pilot && (!stored.save(next) || next.status !== 'watching')) arm(false);
  }, [row, book, online, foreground, active, confirm]);
  function apply() {
    setError('');
    try {
      const time = Date.now();
      if (confirm === 'reset') {
        arm(false);
        stored.save(null);
      } else {
        if (document.hidden || !available) throw new Error('Wait for a fresh price first.');
        const next = confirm === 'start' ? startPilot(plan, row, book, time) :
          confirm === 'resume' ? resumePilot(pilot, row, book, time) : finishPilot(pilot, row, book, time);
        arm(stored.save(next) && next.status === 'watching');
      }
    } catch (problem) { setError(problem.message); arm(false); }
    setConfirm('');
  }
  function propose({ coin: symbol, ...settings }) {
    const matches = rows && [...rows.keys()].filter(c => c.toUpperCase() === symbol);
    if (matches?.length !== 1) throw new Error(`No supported ${symbol} perpetual right now. Choose another market.`);
    setError('');
    change(matches[0]);
    configure(settings);
  }
  function copy(code) {
    if (!code) return;
    try { propose(proposePilot(code)); }
    catch (problem) { setError(problem.message); }
  }
  const label = { start: 'Start paper Autopilot', resume: 'Resume paper run', stop: 'End paper run', reset: 'Clear paper run' };
  return <>
    <aside className="pp-box pp-ticket pp-pilot" aria-label="Autopilot controls">
      <div className="pp-row"><h2>{pilot ? plans[rule.kind] : 'Build a run'}</h2>
        <span className="pp-tag">{active ? 'Watching' : pilot ? pilot.status === 'finished' ? 'Finished' : 'Paused' : 'Paper only'}</span>
      </div>
      {!pilot && !stored.error && <>
        <Proposal apply={propose} ready={!!rows} />
        {copies.value?.length > 0 && <label>Start from My copies
          <select value="" disabled={!rows} onChange={event => copy(event.target.value)}>
            <option value="">Choose a saved rule</option>
            {copies.value.map(({ code }) => <option key={code} value={code}>{code.slice(8)}</option>)}
          </select>
        </label>}
        <label>Rule
          <select value={rule.kind} onChange={e => update({ rule: starterRules.find(v => v.kind === e.target.value) })}>
            {Object.entries(plans).map(([kind, name]) => <option key={kind} value={kind}>{name}</option>)}
          </select>
        </label>
        {rule.kind === 'dip' && <div className="pp-row">Buy after
          <Segments title="Drop from high" options={options(drops, '%')} value={rule.drop} change={v => updateRule({ drop: Number(v) })} />
        </div>}
        {rule.kind === 'trend' && <details>
          <summary>Averages and entry size</summary>
          {[['fast', 'Fast samples', fastOptions], ['slow', 'Slow samples', slowOptions], ['allocation', 'Cash per entry', allocations]]
            .map(([key, title, values]) => <div className="pp-row" key={key}>{title}
              <Segments title={title} options={options(values, key === 'allocation' ? '%' : '')}
                value={rule[key]} change={v => updateRule({ [key]: Number(v) })} />
            </div>)}
        </details>}
        <p><b className="pp-contract"><Coin coin={coin} size={24} />{coin}-PERP</b> / {summary(plan)}</p>
        <div><b>Virtual budget</b>
          <Segments title="Virtual budget" options={sizes} value={budget} change={v => update({ budget: v })} />
        </div>
        <div className="pp-row"><b>Leverage</b><Segments title="Leverage" options={options([1, 2, 3], 'x')}
          value={leverage} change={v => update({ leverage: Number(v) })} /></div>
        <div className="pp-row"><b>Stop at loss</b><Segments title="Loss limit" options={options(lossLimits, '%')}
          value={loss} change={v => update({ loss: Number(v) })} /></div>
        <div className="pp-row"><b>Take profit</b><Segments title="Take profit" options={{ ...options(profitTargets, '%'), 0: 'Off' }}
          value={target} change={v => update({ target: Number(v) })} /></div>
        <label>Run length<select value={period} onChange={e => update({ period: e.target.value })}>
          {Object.entries(horizons).map(([v, title]) => <option key={v} value={v}>{title}</option>)}
        </select></label>
        <Replay key={JSON.stringify(plan)} {...{ plan, row, online }} />
        <button className="pp-primary" disabled={!available} onClick={() => setConfirm('start')}>Review paper run <span aria-hidden="true">&rarr;</span></button>
      </>}
      {pilot && <>
        <p>{summary(pilot)}</p>
        <Facts rows={[
          ['Plan', <span className="pp-contract"><Coin coin={pilot.coin} size={22} />{pilot.coin} / {leverage}x long</span>],
          ['Start', sizes[budget]],
          ...(pilot.score ? [['Net at last check', signedUSD(pilotNet(pilot))],
            ['Win rate on exits', winLabel(pilot.score.wins, pilot.score.closed)]] : []),
          ['Virtual equity', value == null ? '--' : usd(value)], ['Stop at loss', usd(limit)],
          ['Take profit', target ? `+${target}%` : 'Off'],
          ['Observations', pilot.count], ['Last check', stamp(pilot.last)],
          [rule.kind === 'dip' ? 'Recovery high' : rule.kind === 'trend' ? 'Slow window' : 'Scheduled slots',
            rule.kind === 'dip' ? priceLabel(units(pilot.high)) : rule.kind === 'trend' ?
              `${Math.min(pilot.samples.length, rule.slow)} / ${rule.slow}` : `${pilot.parts} / 4`],
          ['Expiry', stamp(pilot.started + duration(period))],
        ]} />
        <p className="pp-callout" role="status">{!armed && pilot.status === 'watching' ?
          'Paused after leaving. Resume to start fresh observations.' : pilot.reason}</p>
        {pilot.status !== 'finished' && <>
          {active ? <button className="pp-primary" onClick={() => {
            arm(false); stored.save(pausePilot(pilot, Date.now()));
          }}>Pause Autopilot</button> :
            <button className="pp-primary" disabled={!available} onClick={() => setConfirm('resume')}>Resume Autopilot</button>}
          <button disabled={!available} onClick={() => setConfirm('stop')}>Stop and close paper position</button>
        </>}
      </>}
      {(pilot?.status === 'finished' || stored.error || (pilot && !active && !available)) &&
        <button onClick={() => setConfirm('reset')}>Clear paper run</button>}
      {(error || stored.error) && <p role="alert">{error || stored.error}</p>}
      <small>Only runs here, in the foreground. Pausing does not close a position. No wallet or live orders.</small>
      <a href="#agents">Agent dashboard &rarr;</a>
    </aside>
    {pilot?.book.positions.length > 0 && <section className="pp-box pp-wide">
      <h2>Autopilot position</h2><PaperPositions positions={pilot.book.positions} rows={rows} />
    </section>}
    {pilot && <Journal log={pilot.book.log} />}
    {confirm && <Sheet title={label[confirm]} onClose={() => setConfirm('')}>
      {confirm === 'reset' ? <p>Discard this simulation, any open paper position and its journal? This does not change real funds.</p> :
        confirm === 'stop' ? <p>End this run and simulate closing any open position against current market depth.</p> : <>
          <p>{summary(plan)}</p>
          <Facts rows={[['Market', <span className="pp-contract"><Coin coin={plan.coin} size={22} />{plan.coin} perpetual</span>],
            ['Virtual budget', sizes[budget]], ['Isolated long', `${leverage}x`],
            ['Stop at loss', usd(limit)], ['Take profit', target ? `+${target}%` : 'Off'], ['Duration', horizons[period]]]} />
          <p>Perpetual simulation, not the spot backtest. No real funds. Signals fill on the next observation, about every
            10 seconds. We reserve room for fees. Price gaps, liquidation and fees can exceed the loss limit.</p>
          <p>Keep Autopilot visible. Leaving pauses the run, not its clock. Missed signals are not replayed.</p>
        </>}
      <div className="pp-actions"><button onClick={() => setConfirm('')}>Cancel</button>
        <button className="pp-primary" onClick={apply} disabled={!available && confirm !== 'reset'}>{label[confirm]}</button>
      </div>
    </Sheet>}
  </>;
}
