import React, { useEffect, useMemo, useState } from 'react';
import { briefFocus, explanation, exposure, focusLesson, nextMorning, reminderKey } from '../../lib/brief.js';
import { clock, metric, price, pulse, summary } from '../../lib/market.js';
import { withTimeout } from '../../lib/payment.js';
import { defaultBoard } from '../../lib/swappy.js';
import { LiveMode } from '../../lib/tradingMode.js';
import { Intel } from './Boards.jsx';
import { LoadState, MarketIcon, useFeed } from './Controls.jsx';

export function Reminder() {
  const [busy, setBusy] = useState(false);
  const [on, setOn] = useState(() => {
    try { return !!localStorage.getItem(reminderKey); } catch { return false; }
  });
  const [error, setError] = useState('');
  async function toggle() {
    setBusy(true);
    setError('');
    try {
      if (on) localStorage.removeItem(reminderKey);
      else {
        if (!window.Notification || await Notification.requestPermission() !== 'granted') {
          setError('Browser notifications are unavailable or blocked. Open the brief here instead.');
          return;
        }
        localStorage.setItem(reminderKey, String(nextMorning(new Date())));
      }
      setOn(!on);
    } catch { setError('Cannot change reminders. Check browser storage and notifications.'); }
    finally { setBusy(false); }
  }
  return <div className="sw-block"><div className="sw-row">
    <h3>9 AM reminder</h3><button type="button" disabled={busy} aria-pressed={on} aria-busy={busy} onClick={toggle}>
      {busy ? 'Checking permission...' : on ? 'Turn off reminder' : 'Remind me daily'}
    </button>
  </div><small>Local time, while this site is open. No financial data in notifications. Separate from Swappy Memory.</small>
    {error && <p role="alert">{error}</p>}</div>;
}

function Positions({ rows, portfolio }) {
  const [state, setState] = useState(null);
  const accounts = useMemo(() => portfolio?.filter(m => rows.some(r => r.symbol === m.symbol)), [portfolio, rows]);
  const active = !!state && state.accounts === accounts;
  useEffect(() => {
    if (!active) return;
    const hide = () => setState(null);
    document.addEventListener('visibilitychange', hide);
    window.addEventListener('pagehide', hide);
    const timeout = setTimeout(hide, 90000);
    return () => {
      clearTimeout(timeout);
      document.removeEventListener('visibilitychange', hide);
      window.removeEventListener('pagehide', hide);
    };
  }, [active, accounts]);
  async function check() {
    if (active || document.hidden || !navigator.onLine) return;
    const pending = { accounts };
    setState(pending);
    const result = await Promise.all(accounts.map(async a => {
      try { return exposure(await withTimeout(a.read(), 15000), rows.find(r => r.symbol === a.symbol)); } catch { return null; }
    }));
    setState(current => current === pending ? { accounts, result } : current);
  }
  return <section className="sw-block">
    <h3>What moved in my wallet?</h3>
    {!accounts ? <p>Balances are hidden. <a href="#swap">Show balances on Swap</a> to enable a check.</p> :
      !portfolio.length ? <p>To compare supported holdings, <a href="#wallets" aria-haspopup="dialog">connect a wallet</a>.</p> :
      !accounts.length ? <p>No current prices for your connected assets. Refresh prices or choose other markets.</p> :
      active ? <>
        {state.result ? accounts.map((a, i) => <div key={a.network + a.symbol} className="sw-line">
          <span>{a.symbol} on {a.network}</span><b>{state.result[i] ?? 'Unavailable'}</b>
        </div>) : <div role="status">Reading balances...</div>}
        <button onClick={() => setState(null)}>Hide balances</button>
      </> : <>
        <p>Check {Array.from(new Set(accounts.map(a => a.network))).join(', ')}? Their public RPCs will see the connected addresses.
          Nothing goes to the model, price providers or Rift.</p>
        <button onClick={check}>Check balances</button>
      </>}
    <small>Current value / estimated 24h price effect on today's units. Not your P&amp;L. Excludes trades, transfers and fees.
      Only selected supported assets and the active EVM network or Solana associated accounts.</small>
  </section>;
}

function Lesson({ rows, count }) {
  const [result, setResult] = useState(null);
  useEffect(() => {
    if (rows.length !== count) return;
    const controller = new AbortController();
    const id = setTimeout(() => controller.abort(), 4500);
    focusLesson(rows, controller.signal).then(output => {
      if (!controller.signal.aborted) setResult({ ...output, rows });
    });
    return () => { controller.abort(); clearTimeout(id); };
  }, [rows, count]);
  const chosen = result?.rows === rows ? result : { lens: briefFocus(rows).fallback, engine: 'Local rules' };
  return <div className="sw-lesson"><small>SWAPPY EXPLAINS / {chosen.engine}</small>
    <p>{explanation(rows, count, chosen.lens)}</p>
  </div>;
}

export function Brief({ favorites, guided, go, portfolio, personal, now, online }) {
  const live = React.useContext(LiveMode);
  const { data, busy, retry } = useFeed(favorites.join(), () => pulse(favorites, 'day'), 60000);
  const available = data?.checked && now - data.checked < 90000 ? data.rows : [];
  if (!online) return <section className="sw-block">
    <h2>Your daily brief</h2>
    <p role="status">Reconnect for current prices and headlines. You can still practise with sample prices.</p>
    <button className="sw-primary" onClick={() => go({ page: 'practice' })}>Try a practice swap</button>
  </section>;
  return <div className="sw-stack">
    <section className="sw-block">
      <div className="sw-row">
        <span className="sticker sticker-yellow">{new Date(now).toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' }).toUpperCase()}</span>
        <button onClick={retry} disabled={busy}>Refresh prices</button>
      </div>
      <h2>Your daily brief</h2>
      <small>{personal ? 'Favorite markets' : 'Featured markets'} / Rolling 24h / USD</small>
      {!data ? <LoadState title="Coinbase" busy={busy} retry={retry} /> : <>
        {available.length === favorites.length ? <p className="sw-callout">
          {summary(available, favorites.length, 'change')} {summary(available, favorites.length, 'dip')}
        </p> : <p role="status">{summary(available, favorites.length, 'change')}</p>}
        {favorites.map(symbol => {
          const row = available.find(r => r.symbol === symbol);
          return <button key={symbol} className="sw-ticker" onClick={() => go({ page: 'research', symbol, period: 'day' })}>
            <MarketIcon symbol={symbol} /><b>{symbol}</b>
            {row ? <><strong>{price(row.last.value)}</strong><span>{metric(row, 'change')}</span></> : <span>Unavailable</span>}
            <span aria-hidden="true">&#8599;</span>
          </button>;
        })}
        <small>Coinbase {data.checked && `/ Checked ${clock(data.checked)}`} / Sampled prices, not Rift quotes.</small>
        {guided && <Lesson rows={available} count={favorites.length} />}
      </>}
      <div className="sw-actions">
        <button className="sw-primary" onClick={() => go({ page: 'boards', board: { ...defaultBoard, symbols: favorites } })}>Explore charts</button>
        <button onClick={() => go({ page: 'feed' })}>News &amp; public trades</button>
        <button onClick={() => go({ page: 'memory' })}>Personalize</button>
      </div>
    </section>
    {live && !!available.length && <Positions rows={available} portfolio={portfolio} />}
    <Intel section="news" picks={favorites} />
    <Intel section="sentiment" picks={favorites} />
    <Reminder />
  </div>;
}
