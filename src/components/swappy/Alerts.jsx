import React, { useEffect, useState } from 'react';
import { feeChains, feeUnit, feedFor, observation, ruleId, targetRule } from '../../lib/alerts.js';
import { baseUnitsToDecimalString, formatAmountDisplay } from '../../lib/amount.js';
import { CHAIN_META, getAssetById } from '../../lib/assets.js';
import { clock, price, round, scale, stamp } from '../../lib/market.js';
import { savedPairs } from '../../lib/shortcuts.js';
import { STORAGE_KEYS } from '../../lib/store.js';
import { symbols } from '../../lib/swappy.js';
import { Choices, ConfirmButton, LoadState, MarketSelect, useLocal } from './Controls.jsx';
import { Reminder } from './Brief.jsx';

function subject(rule) {
  return rule.kind === 'gas' ? `${CHAIN_META[rule.chain].name} gas` : `${rule.symbol}/${rule.currency}`;
}

function unit(rule) {
  return rule.kind === 'gas' ? feeUnit(rule.chain) : rule.currency;
}

function current(rule, sample) {
  if (rule.kind === 'price' && rule.currency === 'USD') return price(sample.value);
  const value = baseUnitsToDecimalString(round(sample.value * scale, sample.divisor), 18);
  return `${formatAmountDisplay(value, rule.kind === 'gas' ? 9 : 8)} ${unit(rule)}`;
}

function Notifications({ setting }) {
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const on = setting.value && window.Notification?.permission === 'granted';
  async function toggle() {
    setBusy(true);
    setMessage('');
    try {
      if (!on && (!window.Notification || await Notification.requestPermission() !== 'granted')) {
        setMessage('Notifications are unavailable or blocked. Your targets still appear here. On iPhone, try the installed app.');
      } else setting.save(!on);
    } catch { setMessage('Check notification permissions in your browser.'); }
    finally { setBusy(false); }
  }
  return <>
    <button type="button" aria-pressed={!!on} aria-busy={busy} disabled={busy} onClick={toggle}>
      {busy ? 'Checking permission...' : on ? 'Turn off alert notifications' : 'Enable alert notifications'}
    </button>
    <small>Optional. Notifications never include amounts, markets or wallet addresses.</small>
    {(message || setting.error) && <p role="status">{message || setting.error}</p>}
  </>;
}

export function Alerts({ request, monitor, online }) {
  const { alerts, feed, notifications, setPreview } = monitor;
  const now = Date.now();
  const library = useLocal(STORAGE_KEYS.pairs, savedPairs, []);
  const [kind, setKind] = useState(request.chain ? 'gas' : 'price');
  const [symbol, setSymbol] = useState(request.symbol || 'BTC');
  const [currency, setCurrency] = useState('USD');
  const [chain, setChain] = useState(request.chain || 'ethereum');
  const [direction, setDirection] = useState(request.direction || 'below');
  const [target, setTarget] = useState(request.target || '');
  const [notice, setNotice] = useState('');
  const gas = kind === 'gas';
  const draft = { kind, symbol, currency, chain, direction: gas ? 'below' : direction, target };
  const source = feedFor(draft);
  const sample = observation(draft, feed.data, now);
  const rules = alerts.value ?? [];
  const pairs = new Set();
  for (const pair of library.value ?? []) {
    const from = getAssetById(pair.from).ticker, to = getAssetById(pair.to).ticker;
    if (from !== to && symbols.includes(from) && symbols.includes(to)) pairs.add(`${from}/${to}`);
  }
  useEffect(() => {
    setPreview(source);
    return () => setPreview(null);
  }, [setPreview, source]);
  function reset() { setTarget(''); setNotice(''); alerts.resetError(); }
  let rule, issue;
  if (target) {
    try { rule = targetRule(draft); } catch (problem) { issue = problem.message; }
  }
  function save(event) {
    event.preventDefault();
    if (!rule || !alerts.value) return;
    if (alerts.save([{ ...rule, created: Date.now() }, ...rules])) {
      setNotice(`${subject(rule)} alert saved on this device.`);
      setTarget('');
    }
  }
  return <div className="sw-stack">
    <form className="sw-block" onSubmit={save}>
      <div className="sw-row"><h2>Alerts</h2><span className="sticker sticker-yellow">ON DEVICE</span></div>
      <Choices label="Alert type" items={{ price: 'Market price', gas: 'Network fees' }} value={kind}
        change={v => { setKind(v); reset(); }} />
      {gas ? <label>Network
        <select value={chain} onChange={e => { setChain(e.target.value); reset(); }}>
          {feeChains.map(id => <option key={id} value={id}>{CHAIN_META[id].name}</option>)}
        </select>
      </label> : <>
        {!!pairs.size && <div className="sw-actions">
          <small>Saved pairs</small>
          {[...pairs].map(pair => <button key={pair} type="button" onClick={() => {
            const [from, to] = pair.split('/');
            setSymbol(from); setCurrency(to); reset();
          }}>{pair}</button>)}
        </div>}
        <div className="sw-actions">
          <MarketSelect symbol={symbol} change={s => { if (s === currency) setCurrency('USD'); setSymbol(s); reset(); }} />
          <label className="sw-market">in
            <select aria-label="Target currency" value={currency} onChange={e => { setCurrency(e.target.value); reset(); }}>
              {['USD', ...symbols].filter(s => s !== symbol).map(s => <option key={s}>{s}</option>)}
            </select>
          </label>
        </div>
      </>}
      {sample ? <div className="sw-callout sw-row">
        <span>{gas ? CHAIN_META[chain].name : `1 ${symbol}`} = {current(draft, sample)}</span>
        <small>Checked {clock(sample.checked)}</small>
      </div> : <LoadState busy={feed.busy} title={gas ? 'fee rate' : 'prices'} retry={feed.retry} />}
      <small>{!gas ? 'Rounded Coinbase reference prices, not Rift quotes. Alerts use the unrounded rate.' :
        chain === 'solana' ? 'Median recent priority fee per compute unit, not the total SOL fee.' :
        chain === 'bitcoin' ? 'Mempool.space 30-minute estimate per virtual byte. Confirmation time varies.' :
        'Network gas price from a public RPC. Gas usage and extra rollup fees vary by transfer.'}</small>
      {!gas && <Choices label="Trigger when" items={{ below: 'At or below', above: 'At or above' }}
        value={direction} change={v => { setDirection(v); setNotice(''); }} />}
      <label>{gas ? 'At or below' : 'Target'} ({unit(draft)})
        <input inputMode="decimal" type="text" maxLength={35} placeholder={gas ? '1' : '0.00'} autoComplete="off"
          aria-invalid={!!issue} aria-describedby={issue ? 'target-issue' : undefined}
          value={target} onChange={e => { setTarget(e.target.value); setNotice(''); alerts.resetError(); }} />
      </label>
      {issue && <p role="alert" id="target-issue">{issue}</p>}
      <button type="submit" className="sw-primary" disabled={!rule || !alerts.value}>Save alert</button>
      <small>Checks about once a minute while Swapper is open and online. A target already met can fire on the next check.
        Brief moves can be missed. An alert never places an order.</small>
      {notice && <p role="status">{notice}</p>}
      {alerts.error && <p role="alert">{alerts.error}</p>}
      {!alerts.value && <ConfirmButton label="Reset alerts" title="Reset alerts?" action="Reset"
        onConfirm={() => alerts.save(null)}>
        Remove the unreadable alert list from this device. Your watchlist and swap history will stay.
      </ConfirmButton>}
    </form>
    <section className="sw-block">
      <div className="sw-row"><h3>My alerts</h3>
        <button type="button" disabled={feed.busy || !online} aria-busy={feed.busy} onClick={feed.retry}>
          {feed.busy ? 'Checking rates...' : 'Refresh rates'}
        </button>
      </div>
      {monitor.hits > 0 && <div className="sw-callout sw-row" role="status">
        <span>{monitor.hits} new {monitor.hits === 1 ? 'hit' : 'hits'}</span>
        <button type="button" onClick={() => alerts.save(rules.map(item => item.hit ? { ...item, read: true } : item))}>
          Mark as read
        </button>
      </div>}
      {!rules.length && alerts.value && <p>No alerts yet. Set a price or fee target to track it here.</p>}
      {rules.map(item => {
        const latest = observation(item, feed.data, now);
        const label = `${subject(item)} ${item.direction === 'below' ? 'at or below' : 'at or above'} ${item.target} ${unit(item)}`;
        return <div key={ruleId(item)} className="sw-line">
          <div><strong>{label}</strong>
            {item.hit ? <p className="sw-hit">{!item.read && 'New / '}Reached {stamp(item.hit)} / Finished</p> :
              <small>{!online ? 'Paused offline' : latest && latest.checked >= item.created ? `${current(item, latest)} / ${clock(latest.checked)}` :
                feed.busy ? 'Checking...' : 'Waiting for a fresh rate'}</small>}
          </div>
          <button type="button" aria-label={`Remove ${label}`} onClick={() => {
            if (alerts.save(rules.filter(entry => entry !== item))) setNotice('');
          }}>Remove</button>
        </div>;
      })}
      <Notifications setting={notifications} />
    </section>
    <Reminder />
  </div>;
}
