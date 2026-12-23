import React, { useEffect, useState } from 'react';
import { periods, price, urls } from '../../lib/market.js';
import { comparisonFor, limits, reportText, research } from '../../lib/research.js';
import { useOnline } from '../../lib/pwa.js';
import { Choices, LoadState, MarketSelect, Series } from './Controls.jsx';

const timestamp = time => new Date(time).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' });

function Download({ report }) {
  const [error, setError] = useState(false);
  function download() {
    setError(false);
    try {
      const link = document.createElement('a');
      const blob = new Blob([reportText(report)], { type: 'text/plain;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      link.href = url;
      link.download = `Swappy-${report.symbol}-${periods[report.period]}-${new Date(report.checked).toISOString().slice(0, 10)}.txt`;
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    } catch { setError(true); }
  }
  return <>
    <button className="sw-primary" onClick={download}>Download report (.txt)</button>
    {error && <p role="alert">Could not start the download. Check browser permissions and try again.</p>}
  </>;
}

function Evidence({ fact, index, market }) {
  const { title, body, source, url, published, checked } = fact;
  return <section className={`sw-block sw-evidence${market ? ' sw-lead' : ''}`}>
    <h3><span aria-hidden="true">{String(index + 1).padStart(2, '0')}</span> {title}</h3>
    <p>{body}</p>
    {market && <Series title={market.symbol} points={market.points} format={price} />}
    <div className="sw-cite">
      <a href={url} rel="noreferrer" target="_blank">[{index + 1}] {source === 'CoinGecko' ? 'Data powered by CoinGecko' : source} &#8599;</a>
      {market && <a href={urls.rates} rel="noreferrer" target="_blank">USD rates &#8599;</a>}
      <small>{published && `Published ${timestamp(published)} / `}Checked {timestamp(checked)}</small>
      {market && <small>USD rates checked {timestamp(market.last.time)}</small>}
    </div>
  </section>;
}

function Snapshot({ symbol, period, benchmark }) {
  const online = useOnline();
  const [report, setReport] = useState();
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!online) return;
    let active = true;
    research({ symbol, period, benchmark }).then(value => { if (active) setReport(value); },
      () => { if (active) setReport(null); });
    return () => { active = false; };
  }, [symbol, period, benchmark, attempt, online]);
  function retry() {
    setReport(undefined);
    setAttempt(value => value + 1);
  }
  if (!report) return <div className="sw-block"><LoadState busy={report === undefined} title="public sources" retry={retry} /></div>;
  return <>
    <section className="sw-block sw-coverage">
      <div className="sw-row">
        <div>
          <h3>{report.providers} {report.providers === 1 ? 'provider' : 'providers'} cited</h3>
          <small>Snapshot / {timestamp(report.checked)}</small>
        </div>
        <div className="sw-actions">
          {report.canExport && <Download report={report} />}
          <button onClick={retry} disabled={!online}>Refresh report</button>
        </div>
      </div>
      {!report.canExport && <p role="status">No recent {symbol} price, volume or matching headline. Retry or choose another market.</p>}
      {!!report.missing.length && <p role="status"><b>Unavailable:</b> {report.missing.join(', ')}</p>}
      {report.note && <p>{report.note}</p>}
    </section>
    <div className="sw-feeds">
      {report.facts.map((fact, index) => <Evidence key={fact.url} {...{ fact, index }} market={index === 0 && report.market} />)}
    </div>
  </>;
}

export function Research({ request, favorites, onTopic }) {
  const [query, setQuery] = useState({ symbol: request.symbol || favorites[0], period: request.period || 'week' });
  const { symbol, period } = query;
  const benchmark = comparisonFor(query);
  useEffect(() => { onTopic({ symbols: [symbol], focus: symbol, period }); }, [onTopic, symbol, period]);
  return <div className="sw-stack">
    <section className="sw-block">
      <div className="sw-row"><h2>Deep research</h2><span className="sticker sticker-yellow">READ ONLY</span></div>
      <div className="sw-row">
        <div className="sw-actions">
          <MarketSelect symbol={symbol} change={symbol => setQuery({ symbol, period })} />
          <b>vs</b>
          <MarketSelect symbol={benchmark} exclude={symbol} change={benchmark => setQuery({ ...query, benchmark })} />
        </div>
        <Choices label="Research window" items={periods} value={period} change={period => setQuery({ ...query, period })} />
      </div>
      <small>{limits}</small>
    </section>
    <Snapshot key={`${symbol}-${period}-${benchmark}`} {...{ symbol, period, benchmark }} />
  </div>;
}
