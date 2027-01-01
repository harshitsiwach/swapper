import React, { useId, useRef, useState } from 'react';
import { chartWindows, clock, stamp } from '../lib/market.js';
import { useFeed } from '../lib/useFeed.js';
import { haptic } from '../lib/haptics.js';
import './marketChart.css';

const date = (time, year) => new Date(time).toLocaleDateString([], { month: 'short', day: 'numeric', year });

const Plot = React.memo(function Plot({ bars, range, line, format, sampleStep }) {
  const fill = useId();
  const input = useRef(null);
  const [cursor, setCursor] = useState(null);
  const { interval, step } = sampleStep ? { interval: range, step: sampleStep } : chartWindows[range];
  const first = bars[0], last = bars.at(-1);
  const round = range === 'Round';
  // A rolling window can drop its first candle while a point is selected.
  const selected = cursor == null ? -1 : bars.findIndex(bar => bar.time === cursor);
  const index = selected < 0 ? bars.length - 1 : selected;
  const point = bars[index];
  const low = round ? 0n : bars.reduce((n, bar) => bar.low < n ? bar.low : n, first.low);
  const high = round ? 1_000_000n : bars.reduce((n, bar) => bar.high > n ? bar.high : n, first.high);
  const peak = bars.reduce((n, bar) => bar.volume > n ? bar.volume : n, 1n);
  const slot = Math.min(20, 640 * step / (last.time - first.time + step));
  const x = bar => bars.length === 1 ? 320 : slot / 2 + (bar.time - first.time) * (640 - slot) / (last.time - first.time);
  const y = value => high === low ? 110 : 210 - Number((value - low) * 20000n / (high - low)) / 100;
  const intraday = range === '1D' || last.time - first.time < 86_400_000;
  const instant = round ? time => new Date(time).toLocaleTimeString() : stamp;
  const endpoint = time => round ? instant(time) : intraday ? (range === '1H' ? clock(time) : stamp(time)) :
    date(time, range === '1Y' ? 'numeric' : undefined);
  const prices = sampleStep ? format(point.close) :
    `Open ${format(point.open)}, high ${format(point.high)}, low ${format(point.low)}, close ${format(point.close)}`;
  // A missing candle is a gap, not evidence of a price path between two trades.
  const segments = [];
  if (line) {
    for (const bar of bars) {
      const previous = segments.at(-1);
      const prior = previous?.at(-1);
      if (!prior || bar.time - prior.time > (prior.midpoint ? 5000 : step)) segments.push([bar]);
      else previous.push(bar);
    }
  }
  function inspect(event) {
    if (event.type === 'pointerdown') {
      input.current.focus({ preventScroll: true });
      event.currentTarget.setPointerCapture(event.pointerId);
    }
    const box = event.currentTarget.getBoundingClientRect();
    const target = (event.clientX - box.left) * 640 / box.width;
    const time = bars.reduce((near, bar) => Math.abs(x(bar) - target) < Math.abs(x(near) - target) ? bar : near).time;
    if (event.pointerType === 'touch' && time !== cursor) haptic();
    setCursor(time);
  }
  return <figure className="chart-series" data-down={point.close < first.open}>
    <figcaption>
      <span>{round ? `${point.midpoint ? 'Mid' : 'History'} ${instant(point.time)}` :
        selected < 0 ? `${interval} ${sampleStep ? `odds as of ${stamp(point.time)}` : line ? 'closes' : 'candles'}` : stamp(point.time)}</span>
      <b>{sampleStep ? '' : 'Close '}{format(point.close)}</b>
    </figcaption>
    <div className="chart-body">
      <div className="chart-plot" onPointerDown={inspect} onPointerMove={inspect}
        onPointerUp={event => { if (round && event.pointerType === 'touch') setCursor(null); }}
        onPointerLeave={event => { if (event.pointerType === 'mouse') setCursor(null); }}
        onPointerCancel={() => setCursor(null)}>
        <svg viewBox="0 0 640 252" preserveAspectRatio="none" role="img"
          aria-label={`${range} ${line ? 'line' : 'candlestick'} chart. ${bars.length} samples, scale ${format(low)} to ${format(high)}.${sampleStep ? '' : ' Volume below.'}`}>
          {[10, 110, 210].map(h => <path key={h} d={`M0 ${h}H640`} stroke="var(--line)" strokeDasharray="4 6" />)}
          {!sampleStep && bars.map(bar => {
            const mid = x(bar);
            const height = Number(bar.volume * 3000n / peak) / 100;
            return <g key={bar.time} className={bar.close < bar.open ? 'chart-bear' : 'chart-bull'}>
              {!line && <>
                <path d={`M${mid} ${y(bar.high)}V${y(bar.low)}`} stroke="currentColor" strokeWidth="1.2" />
                <rect x={mid - slot * .36} y={Math.min(y(bar.open), y(bar.close))} width={slot * .72}
                  height={Math.max(1.6, Math.abs(y(bar.open) - y(bar.close)))} />
              </>}
              <rect x={mid - slot * .36} y={252 - height} width={slot * .72} height={height} opacity=".4" />
            </g>;
          })}
          {line && <>
            <defs><linearGradient id={fill} x1="0" y1="0" x2="0" y2="1">
              <stop stopColor="currentColor" stopOpacity=".22" />
              <stop offset="1" stopColor="currentColor" stopOpacity="0" />
            </linearGradient></defs>
            {segments.map(group => {
              const start = group[0];
              if (group.length === 1) return <circle key={start.time} cx={x(start)} cy={y(start.close)} r="3" fill="currentColor" />;
              // Round joins without overshooting either observation. Inspections
              // always snap to actual samples, never the curve between them.
              const path = group.map((bar, i) => {
                const point = `${x(bar).toFixed(2)} ${y(bar.close)}`;
                if (!i) return point;
                if (!round) return `L${point}`;
                const prev = group[i - 1], dx = (x(bar) - x(prev)) / 3;
                return `C${x(prev) + dx} ${y(prev.close)} ${x(bar) - dx} ${y(bar.close)} ${point}`;
              }).join('');
              return <g key={start.time}>
                <path d={`M${path}L${x(group.at(-1))} 214H${x(start)}Z`} fill={`url(#${fill})`} />
                <path d={`M${path}`} stroke="currentColor" strokeWidth="2" strokeLinejoin="round" fill="none" vectorEffect="non-scaling-stroke" />
              </g>;
            })}
          </>}
          <path d={`M0 ${y(point.close)}H640`} stroke="currentColor" strokeDasharray="4 5" />
          {selected >= 0 && <path d={`M${x(point)} 0V252`} stroke="var(--muted)" strokeDasharray="4 4" />}
          <circle cx={x(point)} cy={y(point.close)} r="4" fill="currentColor" />
        </svg>
        <input type="range" aria-label={sampleStep ? 'Inspect odds' : 'Inspect candle'} min={0} max={bars.length - 1} value={index}
          aria-valuetext={`${instant(point.time)}. ${prices}`} ref={input}
          onChange={event => setCursor(bars[event.target.valueAsNumber].time)} onBlur={() => setCursor(null)}
          onKeyDown={event => { if (event.key === 'Escape') setCursor(null); }} />
        {selected >= 0 && !sampleStep && <div className="chart-inspection" aria-hidden="true" data-right={index < bars.length / 2}>
          O {format(point.open)}<br />H {format(point.high)}<br />L {format(point.low)}
        </div>}
      </div>
      <div className="chart-axis" aria-hidden="true">
        {[high, (high + low) / 2n, low].map((value, i) => <span key={i}>{format(value)}</span>)}
      </div>
    </div>
    <div className="chart-times" aria-hidden="true">
      <span>{endpoint(first.time)}</span>
      {bars.length > 1 && <span>{(round ? instant : intraday ? clock : date)((first.time + last.time) / 2)}</span>}
      <span>{endpoint(last.time)}</span>
    </div>
  </figure>;
});

export function OddsPlot({ points, range, format, sampleStep }) {
  const bars = React.useMemo(() => points.map(({ time, price, midpoint }) => ({
    time, midpoint, close: price, low: price, high: price, open: price, volume: 0n,
  })), [points]);
  return <Plot line {...{ bars, range, format, sampleStep }} />;
}

export function MarketChart({ source, active, load, format }) {
  const [range, setRange] = useState('1D');
  const [line, setLine] = useState(false);
  const key = `${source}:${range}`;
  const feed = useFeed(active && key, () => load(range), 60000, 75000);
  return <div className="market-chart">
    {feed.data ? <Plot key={key} bars={feed.data.candles} {...{ range, line, format }} /> :
      <div className="chart-state" role="status">
        {!active ? 'Reconnect for chart prices.' : feed.busy ? 'Loading price history...' : <>
          <span>No recent history for this range.</span>
          <button type="button" onClick={feed.retry}>Retry chart</button>
        </>}
      </div>}
    <div className="chart-controls" role="group" aria-label="Chart controls">
      {Object.keys(chartWindows).map(name => <button type="button" key={name} aria-pressed={name === range}
        onClick={() => setRange(name)}>{name}</button>)}
      <button type="button" onClick={() => setLine(!line)} aria-label={line ? 'Show candlesticks' : 'Show line chart'}>
        <svg aria-hidden="true" viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor"
          strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
          <path d={line ? 'M6 3v4m0 9v5M4 7h4v9H4zM17 4v2m0 7v6m-3-13h6v7h-6z' : 'M3 3v17h18M4 15l6-7 5 4 6-7'} />
        </svg>
      </button>
    </div>
  </div>;
}
