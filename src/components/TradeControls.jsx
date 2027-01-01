import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { haptic } from '../lib/haptics.js';
import './trade.css';

// A blur/focus or hide/show pair can be batched into one render. Invalidate the visit
// synchronously so an in-flight price check can never resume an old review.
export function useTradeVisit() {
  const [visit, setVisit] = useState(0);
  const revision = useRef(0);
  useLayoutEffect(() => {
    const interrupt = () => setVisit(++revision.current);
    const visibility = () => { if (document.hidden) interrupt(); };
    const events = ['blur', 'pagehide', 'offline', 'hashchange'];
    for (const event of events) window.addEventListener(event, interrupt);
    document.addEventListener('visibilitychange', visibility);
    return () => {
      for (const event of events) window.removeEventListener(event, interrupt);
      document.removeEventListener('visibilitychange', visibility);
    };
  }, []);
  return { visit, revision };
}

function Arrow({ check, tilt }) {
  return <svg aria-hidden="true" viewBox="0 0 24 24" width="24" height="24" fill="none"
    stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
    <path transform={tilt ? `rotate(${tilt} 12 12)` : undefined}
      d={check ? 'm4 12 5 5L20 6' : 'M4 12h16m-7-7 7 7-7 7'} />
  </svg>;
}

export function TradeActions({ spot = false, live = false, canBuy, canSell, choose }) {
  return <div className="trade-sides" role="group" aria-label={live ? 'Live spot' : spot ? 'Paper spot' : 'Paper direction'}>
    <button type="button" disabled={!canSell} onClick={() => { haptic('press'); choose(false); }}>
      <Arrow tilt={45} />{spot ? 'Sell' : 'Short'}
    </button>
    <button type="button" disabled={!canBuy} onClick={() => { haptic('press'); choose(true); }}>
      <Arrow tilt={-45} />{spot ? 'Buy' : 'Long'}
    </button>
  </div>;
}

// Drag the scale, not the cursor. The native range exposes the same discrete
// steps to keyboard and assistive technology, including non-uniform spot sizes.
export function TradeWheel({ label, values, value, change, suffix = '' }) {
  const index = values.indexOf(value);
  const last = values.length - 1;
  const input = useRef(null);
  const drag = useRef(null);
  const [offset, setOffset] = useState(null);
  const clamp = n => Math.min(last, Math.max(0, n));
  function select(n) {
    const next = values[clamp(n)];
    if (next !== value) { haptic(); change(next); }
  }
  function start(event) {
    if (event.button !== 0 || !event.isPrimary || last < 1) return;
    const el = event.currentTarget;
    input.current.focus({ preventScroll: true });
    el.setPointerCapture(event.pointerId);
    drag.current = { id: event.pointerId, x: event.clientX, index, step: el.querySelector('[data-tick]').getBoundingClientRect().width };
    setOffset(0);
  }
  function move(event) {
    const start = drag.current;
    if (event.pointerId !== start?.id) return;
    const position = clamp(start.index - (event.clientX - start.x) / start.step);
    const nearest = Math.round(position);
    select(nearest);
    setOffset((nearest - position) * start.step);
  }
  function finish(event) {
    const start = drag.current;
    if (event.pointerId !== start?.id) return;
    if (event.type === 'pointerup' && Math.abs(event.clientX - start.x) < 5) {
      const bounds = event.currentTarget.getBoundingClientRect();
      select(start.index + Math.round((event.clientX - bounds.left - bounds.width / 2) / start.step));
    } else if (event.type === 'pointerup') move(event);
    drag.current = null;
    setOffset(null);
  }
  return <div className="trade-wheel" dir="ltr">
    <div className="trade-dial" data-moving={offset != null} onPointerDown={start} onPointerMove={move}
      onPointerUp={finish} onPointerCancel={finish} onLostPointerCapture={finish}>
      <input ref={input} type="range" aria-label={label} min="0" max={last} step="1" value={index}
        aria-valuetext={`${value}${suffix}`} disabled={!last} onChange={e => select(e.target.valueAsNumber)} />
      <div aria-hidden="true" className="trade-ticks" style={{ '--index': index, '--offset': `${offset ?? 0}px` }}>
        {values.map((v, n) => <span key={v} data-tick={v === value ? 'active' : ''} data-wide={`${v}${suffix}`.length > 3}>
          {v}{suffix}
        </span>)}
      </div>
    </div>
    <div className="trade-steps">
      <button type="button" aria-label={`Decrease ${label}`} disabled={index <= 0} onClick={() => select(index - 1)}>&minus;</button>
      <small>{values[0]}{suffix}{last > 0 && ` to ${values[last]}${suffix}`}</small>
      <button type="button" aria-label={`Increase ${label}`} disabled={index >= last} onClick={() => select(index + 1)}>+</button>
    </div>
  </div>;
}

export function PaperSlide({ buy, disabled = false, confirm }) {
  const verb = buy ? 'buy' : 'sell';
  const drag = useRef(null);
  const [fraction, setFraction] = useState(0);
  const [alternative, setAlternative] = useState(false);
  const fallback = useRef(null);
  function finish() {
    if (disabled) return;
    haptic('confirm');
    confirm();
  }
  function reset() {
    drag.current = null;
    setFraction(0);
  }
  useEffect(() => {
    if (disabled) { reset(); setAlternative(false); }
    window.addEventListener('blur', reset);
    return () => window.removeEventListener('blur', reset);
  }, [disabled]);
  function start(event) {
    if (disabled || !event.isPrimary || event.button !== 0) return;
    const thumb = event.currentTarget;
    const width = thumb.parentElement.clientWidth;
    if (width <= 0) return;
    thumb.setPointerCapture(event.pointerId);
    drag.current = { id: event.pointerId, x: event.clientX, y: event.clientY, width };
  }
  function slide(event) {
    const origin = drag.current;
    if (event.pointerId !== origin?.id) return;
    if (Math.abs(event.clientY - origin.y) > 64) { reset(); return; }
    const progress = Math.min(1, Math.max(0, (event.clientX - origin.x) / origin.width));
    if (event.type === 'pointermove') {
      if (!origin.armed && progress >= .92) { origin.armed = true; haptic(); }
      setFraction(progress);
    }
    else {
      reset();
      if (progress >= .92) finish();
    }
  }
  return <div className="trade-slide" data-side={verb} dir="ltr">
    <div className="trade-rail" style={{ '--progress': fraction }} data-moving={fraction > 0}>
      <span aria-hidden="true">{disabled ? 'Review again' : `Slide to ${verb}`}</span>
      <div className="trade-runner">
        <button type="button" aria-label={`Slide to ${verb}`} disabled={disabled} onPointerDown={start}
          onPointerMove={slide} onPointerUp={slide} onPointerCancel={reset} onLostPointerCapture={reset}
          onClick={event => {
            if (event.detail === 0) { setAlternative(true); fallback.current.focus(); }
          }}>
          <Arrow check={fraction >= .92} />
        </button>
      </div>
    </div>
    <button ref={fallback} type="button" className="trade-fallback" data-armed={alternative} disabled={disabled}
      onKeyDown={event => { if (event.repeat && event.key === 'Enter') event.preventDefault(); }}
      onClick={() => alternative ? finish() : setAlternative(true)}>
      {alternative ? `Confirm paper ${verb}` : 'Confirm without sliding'}
    </button>
  </div>;
}
