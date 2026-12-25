import React, { useEffect, useMemo, useRef, useState } from 'react';
import { change, drops, fee, sizes, strategyRun, windows } from '../../lib/lab.js';
import { money, stamp } from '../../lib/market.js';
import { copyLimit, readStrategy, starterRules, strategyCode, strategyKey } from '../../lib/strategies.js';
import { newTrack, restoreTracks } from '../../lib/performance.js';
import { useTrackPrices } from './useTrackPrices.js';
import { Choices, ConfirmButton, LoadState, MarketIcon, useLocal } from './Controls.jsx';
import { Replay, ReplayControls, RuleEditor, useReplay } from './StrategyLab.jsx';

const views = { explore: 'Explore', copies: 'My copies', code: 'Use a code' };
export const rules = {
  split: {
    name: 'Steady buys', style: 'Scheduled',
    explain: ({ size }) => `Make four equal buys of ${money(BigInt(size) * 100n / 4n)}, evenly spaced. Hold to the end.`,
    risk: 'The full budget is exposed by buy four.',
  },
  trend: {
    name: 'Follow the trend', style: 'Momentum',
    explain: ({ rule: r }) => `Buy with ${r.allocation}% of cash when the last ${r.fast} prices average more than the last ${r.slow}. Sell all otherwise.`,
    risk: 'Frequent reversals add fees.',
  },
  dip: {
    name: 'Dip and rebound', style: 'Recovery',
    explain: ({ rule }) => `Use half the cash after a ${rule.drop}% drop. Sell if the price returns to the previous high.`,
    risk: 'No stop-loss. The price may never recover.',
  },
};
const ruleNames = Object.fromEntries(Object.entries(rules).map(([kind, rule]) => [kind, rule.name]));
const dropOptions = Object.fromEntries(drops.map(n => [n, `${n}%`]));

// Keep all three charts on the same time and equity axes, including unspent cash.
function compare(result) {
  const runs = starterRules.map(rule => strategyRun(result, rule));
  let low = result.start, high = result.start;
  for (const run of runs) {
    if (!run) continue;
    for (const { value } of run.curve) {
      if (value < low) low = value;
      if (value > high) high = value;
    }
  }
  const first = result.points[0].time, span = result.points.at(-1).time - first;
  const y = value => high === low ? 26 : 48 - Number((value - low) * 4400n / (high - low)) / 100;
  return runs.map(run => run && ({
    run, baseline: y(result.start),
    points: run.curve.map(p => `${((p.time - first) * 200 / span).toFixed(2)},${y(p.value)}`).join(' '),
  }));
}

function Comparison({ plan, openMarket }) {
  const { result, busy, retry } = useReplay(plan);
  const charts = useMemo(() => result && compare(result), [result]);
  return <>
    <div className="sw-replay-info">
      {result ? <>
        <div className="sw-row">
          <b>Historical replay &middot; {plan.symbol}/USD</b>
          <span>Buy once <b>{change(result.once.end, result.start)}</b> / worst dip <b>{result.once.drawdown}</b></span>
        </div>
        <small>Coinbase &middot; {result.points.length} samples &middot; {stamp(result.points[0].time)} to {stamp(result.points.at(-1).time)}</small>
      </> : <>
        <LoadState busy={busy} title="Coinbase history" retry={retry} />
        {!busy && <small>Try another market or window. You can still review and copy the rules without prices.</small>}
      </>}
    </div>
    <div className="sw-plan-grid">
      {starterRules.map((rule, index) => {
        const { name, style, explain, risk } = rules[rule.kind];
        const chart = charts?.[index], run = chart?.run;
        const fills = run && run.entries.length + run.exits.length;
        return <article key={rule.kind} className={`sw-plan sw-plan-${rule.kind}`} aria-label={name}>
          <div className="sw-plan-cover">
            <small>0{index + 1} / {style}</small><h3>{name}</h3>
            {chart && <svg aria-hidden="true" viewBox="0 0 200 52" preserveAspectRatio="none">
              <line x1="0" x2="200" y1={chart.baseline} y2={chart.baseline} stroke="currentColor" strokeDasharray="4 4" />
              <polyline points={chart.points} stroke="currentColor" strokeWidth="2.4" strokeLinejoin="round"
                vectorEffect="non-scaling-stroke" fill="none" />
            </svg>}
          </div>
          <div className="sw-plan-body">
            {run ? <>
              <div className="sw-row sw-plan-numbers">
                <span><small>Net return</small>{change(run.end, result.start)}</span>
                <span><small>Worst dip</small>{run.drawdown}</span>
              </div>
              <small>{fills ? `${fills} ${fills === 1 ? 'trade' : 'trades'}` : 'Stayed in cash'} &middot; {money(BigInt(fills) * fee)} fees</small>
            </> : <small>{busy ? 'Loading replay...' : result ? 'Too few samples. Try a shorter average.' : 'No replay available'}</small>}
            <p>{explain({ ...plan, rule })}</p>
            <p><b>Risk:</b> {risk}</p>
            <button onClick={() => openMarket({ plan: { ...plan, rule } })} aria-label={`Review plan: ${name}`}>
              Review plan <span aria-hidden="true">&rarr;</span>
            </button>
          </div>
        </article>;
      })}
    </div>
    <small>Swapper spot rules. Returns include unspent budget and $0.50 per trade, without slippage.
      Signals fill at the next sample. The dashed line is the starting budget. Not a forecast.</small>
  </>;
}

function CodeEntry({ openMarket }) {
  const input = useRef(null);
  const [error, setError] = useState('');
  function submit(event) {
    event.preventDefault();
    try { openMarket({ plan: readStrategy(input.current.value) }); }
    catch (problem) { setError(problem.message); input.current.focus(); }
  }
  return <form className="sw-stack" onSubmit={submit}>
    <label>Strategy code
      <textarea ref={input} rows={2} autoComplete="off" spellCheck={false} autoCapitalize="off"
        aria-invalid={!!error} aria-describedby={error ? 'sw-code-error' : 'sw-code-hint'}
        onChange={() => setError('')} placeholder="SWAPPY1:SOL:1W:100:DIP:5" required />
    </label>
    {error && <p id="sw-code-error" role="alert">{error}</p>}
    <small id="sw-code-hint">Paste a Swappy code from web, iPhone or Android. Previewing doesn't save anything. Never paste wallet secrets.</small>
    <button type="submit" className="sw-primary">Preview code</button>
  </form>;
}

function ShareCode({ code }) {
  const [message, setMessage] = useState('');
  async function copy() {
    try {
      await navigator.clipboard.writeText(code);
      setMessage('Code copied. Paste it into Ask Swappy on web, iPhone or Android.');
    } catch { setMessage('Select the code above and copy it manually.'); }
  }
  return <details className="sw-share-code">
    <summary>Share code</summary>
    <small>Only the rules, market, window and virtual budget. No results or account details.</small>
    <div className="sw-row"><code>{code}</code><button onClick={copy}>Copy code</button></div>
    {message && <p role="status">{message}</p>}
  </details>;
}

function Editor({ plan, update, library, original, show, openAgents }) {
  const [editing, setEditing] = useState(original);
  const [seed, setSeed] = useState(null);
  const { rule } = plan, { name, explain, risk } = rules[rule.kind];
  const code = strategyCode(plan);
  const copies = library.value;
  const saved = copies?.find(item => item.code === code);
  const full = !editing && copies?.length >= copyLimit;
  const missing = editing && !copies?.some(item => item.code === editing);
  useTrackPrices(library, seed === code && !saved?.samples.length ? code : null);
  function save() {
    if (library.save([newTrack(code, Date.now()), ...copies.filter(item => item.code !== editing)])) {
      setEditing(code);
      setSeed(code);
    }
  }
  return <>
    <section className="sw-block">
      <div className="sw-row">
        <button onClick={() => show('explore')}>&larr; Strategy Market</button>
        <span className="sticker sticker-pink">PAPER ONLY</span>
      </div>
      <h2>{name}</h2>
      <p>{explain(plan)} {rule.kind !== 'split' && 'Trade at the next sample.'}</p>
      <p className="sw-strategy-risk"><b>Risk:</b> {risk}</p>
      <ReplayControls {...{ plan, update }} />
      <details>
        <summary>Customize rules</summary>
        <div className="sw-stack">
          <Choices label="Strategy rule" items={ruleNames} value={rule.kind}
            change={kind => { if (kind !== rule.kind) update({ rule: starterRules.find(r => r.kind === kind) }); }} />
          {rule.kind === 'trend' && <RuleEditor rule={rule} setRule={rule => update({ rule })} />}
          {rule.kind === 'dip' && <div className="sw-row sw-rule">
            <b>Drop from high</b>
            <Choices label="Drop from high" items={dropOptions} value={String(rule.drop)}
              change={v => update({ rule: { ...rule, drop: Number(v) } })} />
          </div>}
        </div>
      </details>
      <div className="sw-actions">
        {copies && !saved && !full && !missing && <button className="sw-primary" onClick={save}>
          {editing ? 'Save changes' : 'Copy strategy'}
        </button>}
        {saved && <button className="sw-primary" onClick={openAgents}>View performance</button>}
        <button onClick={() => show('copies')}>My copies</button>
      </div>
      {library.error && <p role="alert">{library.error}</p>}
      {saved && <p role="status">{editing && editing !== code
        ? 'Another copy uses these settings. Your original is unchanged.' : 'Saved in My copies.'}</p>}
      {saved && <a href="#autopilot">Try a saved rule in paper Autopilot &rarr;</a>}
      {missing && <p role="alert">The original changed. Reopen My copies to check.</p>}
      {!saved && full && <p role="status">Remove a copy to make space.</p>}
      <small>{editing && !saved ? 'Saving changes starts a new performance record.' :
        'Track results locally from the time you copy.'} No wallet, real trades or changes to your paper portfolio.</small>
      <ShareCode key={code} code={code} />
    </section>
    <Replay plan={plan} />
  </>;
}

function Copies({ library, openMarket, show, openAgents }) {
  return <>
    {library.error && <p role="alert">{library.error}</p>}
    {library.value?.length ? <>
      <small>{library.value.length} of {copyLimit} saved in this browser. Open a copy to edit, replay or share its rules.</small>
      <button className="sw-primary" onClick={openAgents}>View performance</button>
      {library.value.map(({ code }) => {
        const plan = readStrategy(code), { symbol, period, size, rule } = plan;
        const { name, explain } = rules[rule.kind];
        const summary = `${symbol} / ${windows[period]} / ${sizes[size]}`;
        return <article key={code} className="sw-saved-plan">
          <div className="sw-actions"><MarketIcon symbol={symbol} /><h3>{name}</h3><b>{summary}</b></div>
          <p>{explain(plan)}</p>
          <div className="sw-actions">
            <button className="sw-primary" onClick={() => openMarket({ plan, original: code })}>Open copy</button>
            <ConfirmButton label="Remove" title="Remove this copy?" action="Remove copy"
              onConfirm={() => library.save(library.value.filter(item => item.code !== code))}>
              {name} &middot; {summary}. This removes its performance record, not your paper portfolio.
            </ConfirmButton>
          </div>
        </article>;
      })}
    </> : <>
      <p>{library.value ? 'No copies yet. Review a plan and choose Copy strategy to save its rules.' : 'Your saved data is untouched. You can still explore.'}</p>
      <button className="sw-primary" onClick={() => show('explore')}>Explore strategies</button>
    </>}
  </>;
}

export function StrategyMarket({ request, favorites, openMarket, onTopic, narrow, openAgents }) {
  const library = useLocal(strategyKey, restoreTracks, []);
  const [plan, setPlan] = useState(request.plan || { symbol: request.symbol || favorites[0],
    period: request.period || 'month', size: request.size || '500' });
  const { symbol, period, size, rule } = plan;
  const view = request.view || 'explore';
  const show = view => openMarket({ view, symbol, period, size });
  const update = patch => setPlan({ ...plan, ...patch });
  const controls = <ReplayControls {...{ plan, update }} />;
  useEffect(() => {
    onTopic(view === 'explore' ? { symbols: [symbol], focus: symbol, period } : null);
  }, [symbol, period, view, onTopic]);
  return <div className="sw-stack sw-strategy-market">
    {rule ? <Editor {...{ plan, update, library, show, openAgents }} original={request.original} /> : <>
      <section className="sw-block sw-market-head">
        <div className="sw-row"><h2>Strategy Market</h2><span className="sticker sticker-pink">PAPER ONLY</span></div>
        <p>Test rules with $10,000 in virtual cash. No wallet or real trades.</p>
        <Choices label="Strategy library" items={views} value={view} change={show} />
        {view === 'explore' && (narrow ? <details className="sw-compare-options">
          <summary><MarketIcon symbol={symbol} size={28} />{symbol} / {windows[period]} / {sizes[size]}<span>Edit</span></summary>
          {controls}
        </details> : controls)}
        {view === 'copies' && <Copies {...{ library, openMarket, show, openAgents }} />}
        {view === 'code' && <CodeEntry openMarket={openMarket} />}
      </section>
      {view === 'explore' && <Comparison {...{ plan, openMarket }} />}
    </>}
  </div>;
}
