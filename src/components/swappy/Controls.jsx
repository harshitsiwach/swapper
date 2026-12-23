import React, { useId, useLayoutEffect, useRef, useState } from 'react';
import { TokenBadge } from '../Icon.jsx';
import { markets } from '../../lib/swappy.js';
import { stamp } from '../../lib/market.js';
import { useOnline } from '../../lib/pwa.js';
export { useLocal } from '../../lib/useLocal.js';
export { useFeed } from '../../lib/useFeed.js';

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
  const online = useOnline();
  if (!online) return <p role="status">Reconnect to check {title}.</p>;
  return busy ? <div className="sw-loading" role="status">Checking {title}...</div> :
    <div className="sw-row" role="status"><span>{title} unavailable</span><button type="button" onClick={retry}>Retry {title}</button></div>;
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
