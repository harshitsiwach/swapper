import React, { useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { TokenBadge } from '../Icon.jsx';
import { markets } from '../../lib/swappy.js';
import { stamp } from '../../lib/market.js';

export function Choices({ label, items, value, change, multiple = false }) {
  return <div className="sw-choices" role="group" aria-label={label}>
    {Object.entries(items).map(([key, name]) => {
      const selected = multiple ? value.includes(key) : key === value;
      return <button type="button" key={key} aria-pressed={selected}
        onClick={() => change(multiple ? (selected ? value.filter(i => i !== key) : [...value, key]) : key)}>{name}</button>;
    })}
  </div>;
}

export function MarketIcon({ symbol, size = 32 }) {
  return <TokenBadge asset={markets.find(m => m.ticker === symbol)} size={size} />;
}

export function MarketSelect({ symbol, change, exclude }) {
  return <label className="sw-market"><MarketIcon symbol={symbol} />
    <select aria-label={exclude ? 'Compare against' : 'Market'} value={symbol} onChange={e => change(e.target.value)}>
      {markets.filter(m => m.ticker !== exclude).map(m => <option key={m.id}>{m.ticker}</option>)}
    </select>
  </label>;
}

export function LoadState({ busy, title, retry }) {
  return busy ? <div className="sw-loading" role="status">Checking {title}...</div> :
    <div className="sw-row" role="status"><span>{title} unavailable</span><button onClick={retry}>Retry {title}</button></div>;
}

export function ConfirmDialog({ title, action, onConfirm, onCancel, children }) {
  const dialog = useRef(null);
  const id = useId();
  useLayoutEffect(() => {
    const node = dialog.current;
    const region = node.closest('.sw-result');
    node.showModal();
    // Closing before React detaches the dialog lets the browser restore focus.
    return () => {
      node.close();
      if (document.activeElement === document.body) region?.focus({ preventScroll: true });
    };
  }, []);
  return <dialog className="sw-ticket" ref={dialog} aria-labelledby={id} aria-describedby={`${id}-details`} onCancel={onCancel}>
    <div className="sw-stack">
      <h2 id={id}>{title}</h2>
      <div className="sw-stack" id={`${id}-details`}>{children}</div>
      <div className="sw-actions">
        <button type="button" onClick={onCancel}>Cancel</button>
        <button type="button" className="sw-primary" onClick={onConfirm}>{action}</button>
      </div>
    </div>
  </dialog>;
}

export function ConfirmButton({ label, title, action, onConfirm, children }) {
  const [open, setOpen] = useState(false);
  return <>
    <button type="button" onClick={() => setOpen(true)}>{label}</button>
    {open && <ConfirmDialog title={title} action={action} onCancel={() => setOpen(false)}
      onConfirm={() => { setOpen(false); onConfirm(); }}>{children}</ConfirmDialog>}
  </>;
}

// Timers stop for background tabs. A result may only replace the request it
// belongs to. Reusing a cached response never extends its original lifetime.
export function useFeed(key, load, lifetime = 300000) {
  const [state, setState] = useState({});
  const [nonce, setNonce] = useState(0);
  const latest = useRef(load);
  latest.current = load;
  useEffect(() => {
    if (!key) return;
    let disposed = false, timer, inFlight = false;
    async function refresh() {
      if (disposed || document.hidden || inFlight) return;
      inFlight = true;
      clearTimeout(timer);
      let data;
      setState(previous => ({ key, busy: true, data: previous.key === key &&
        Date.now() - previous.data?.checked < lifetime ? previous.data : null }));
      try { data = await latest.current(); } catch { /* independent unavailable state */ }
      if (disposed) return;
      inFlight = false;
      setState({ key, busy: false, data });
      const age = data?.checked ? Math.max(0, Date.now() - data.checked) : 0;
      timer = setTimeout(refresh, Math.max(1000, lifetime - age));
    }
    refresh();
    document.addEventListener('visibilitychange', refresh);
    return () => {
      disposed = true;
      clearTimeout(timer);
      document.removeEventListener('visibilitychange', refresh);
    };
  }, [key, nonce, lifetime]);
  const current = state.key === key;
  return { data: current ? state.data : null, busy: !!key && (!current || state.busy), retry: () => setNonce(n => n + 1) };
}

// Explicit saves only. Refuse to overwrite an invalid or concurrently edited record.
export function useLocal(key, restore, initial) {
  const read = () => {
    let raw;
    try {
      raw = localStorage.getItem(key);
      return { raw, value: raw === null ? initial : restore(JSON.parse(raw)) };
    } catch { return { raw, error: 'Local data is unavailable. Check browser storage or reset this record.', value: null }; }
  };
  const [state, setState] = useState(read);
  const [problem, setProblem] = useState('');
  function save(next) {
    try {
      if (localStorage.getItem(key) !== state.raw || (state.error && next !== null)) {
        throw new Error('This record changed or could not be read. Reload before saving.');
      }
      if (next === null) localStorage.removeItem(key);
      else localStorage.setItem(key, JSON.stringify(restore(next)));
      setProblem('');
      setState(read());
      return true;
    } catch (error) {
      setProblem(error instanceof DOMException ? 'Cannot save. Check storage space and browser settings.' : error.message);
      return false;
    }
  }
  return { value: state.value, save, error: problem || state.error, resetError: () => setProblem('') };
}

export function Series({ points, format, title, secondary, label }) {
  const [cursor, setCursor] = useState(null);
  const grid = points.concat(secondary || []);
  const low = grid.reduce((min, p) => p.value < min ? p.value : min, grid[0].value);
  const high = grid.reduce((max, p) => p.value > max ? p.value : max, grid[0].value);
  const span = points.at(-1).time - points[0].time;
  const x = p => span ? (p.time - points[0].time) * 600 / span : 300;
  const y = p => high === low ? 68 : 128 - Number((p.value - low) * 12000n / (high - low)) / 100;
  const path = rows => rows.map(p => `${x(p).toFixed(2)},${y(p)}`).join(' ');
  const index = Math.min(cursor ?? points.length - 1, points.length - 1);
  const current = points[index];
  function select(e) {
    const box = e.currentTarget.getBoundingClientRect();
    const target = (e.clientX - box.left) * 600 / box.width;
    setCursor(points.reduce((a, p, i) => Math.abs(x(p) - target) < Math.abs(x(points[a]) - target) ? i : a, 0));
  }
  return <figure className="sw-plot">
    <figcaption><b>{title}</b> {format(current.value)} {secondary && <><b>{label}</b> {format(secondary[index].value)}</>}
      <time>{stamp(current.time)}</time>
    </figcaption>
    <svg viewBox="0 0 600 136" preserveAspectRatio="none" role="img" aria-label={`${title}, ${format(low)} to ${format(high)}`}>
      <polygon points={`0,136 ${path(points)} 600,136`} fill="currentColor" fillOpacity=".1" />
      <polyline points={path(points)} fill="none" stroke="currentColor" strokeWidth="2.5" vectorEffect="non-scaling-stroke" />
      {secondary && <polyline points={path(secondary)} fill="none" stroke="var(--sw-compare)" strokeWidth="2.5"
        strokeDasharray="6 3" vectorEffect="non-scaling-stroke" />}
      <line x1={x(current)} x2={x(current)} y1={0} y2={136} stroke="var(--ink)" strokeDasharray="4" />
      <circle cx={x(current)} cy={y(current)} r="4" fill="var(--ink)" />
    </svg>
    <input type="range" min="0" max={points.length - 1} value={index} aria-label={`Inspect ${title} samples`}
      aria-valuetext={`${stamp(current.time)}, ${title} ${format(current.value)}${secondary ? `, ${label} ${format(secondary[index].value)}` : ''}`}
      onChange={e => setCursor(e.target.valueAsNumber)}
      onPointerMove={select} onPointerDown={select} onPointerLeave={() => setCursor(null)} />
    <div className="sw-row"><small>{stamp(points[0].time)}</small><small>{stamp(points.at(-1).time)}</small></div>
  </figure>;
}
