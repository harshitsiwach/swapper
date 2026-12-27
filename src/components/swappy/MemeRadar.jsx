import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { baseUnitsToDecimalString } from '../../lib/amount.js';
import { compact, price, round, scale, stamp } from '../../lib/market.js';
import { currentToken, exitPreview, exitSizes, loadRadar, maxSaved, radarKey, radarPercent, radarPins, radarQuery,
  rateError, shortMint, staleToken } from '../../lib/radar.js';
import { radarPositions } from '../../lib/radarPaper.js';
import { checkShield, staleShield } from '../../lib/shield.js';
import { Choices, ConfirmButton, useLocal } from './Controls.jsx';
import { RadarPaper, TrackEntry } from './RadarPaper.jsx';
import { ShieldEvidence } from './ShieldEvidence.jsx';
import './radar.css';

const money = n => n == null ? 'Unknown' : compact(n);
const digits = n => n == null ? 'Unknown' : n.toLocaleString('en-US');
const tone = n => n < 0n ? 'down' : n > 0n ? 'up' : '';
const time = n => new Date(n).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });
// A fetch can finish after the last UI tick. Re-read the clock, never trust
// a source timestamp as "now" or give future readings a grace period.
const readingTime = (tick, checked) => tick < checked ? Date.now() : tick;

function MintActions({ mint }) {
  const [notice, setNotice] = useState('');
  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(''), 2500);
    return () => clearTimeout(timer);
  }, [notice]);
  async function copy() {
    try { await navigator.clipboard.writeText(mint); setNotice('Copied'); }
    catch { setNotice('Select the mint above to copy it.'); }
  }
  return <div className="sw-row">
    <button type="button" onClick={copy}>Copy mint</button>
    <small role="status">{notice}</small>
    <a href={`https://explorer.solana.com/address/${mint}`} target="_blank" rel="noreferrer">Explorer</a>
  </div>;
}

function age(at, now) {
  if (!at) return 'Unknown';
  const m = Math.floor((now - at) / 60000);
  return m < 1 ? '<1m' : m < 60 ? `${m}m` : m < 1440 ? `${Math.floor(m / 60)}h` : `${Math.floor(m / 1440)}d`;
}

function ScopeMark({ busy }) {
  return <svg className="radar-mark" data-busy={busy} aria-hidden="true" viewBox="0 0 56 56" fill="none" stroke="currentColor" strokeWidth="2">
    <circle cx="28" cy="28" r="25" fill="var(--gold)" />
    <circle cx="28" cy="28" r="17" strokeOpacity=".5" /><circle cx="28" cy="28" r="8" strokeOpacity=".5" />
    <path d="M28 28V4A24 24 0 0 1 49 16Z" fill="var(--card)" fillOpacity=".65" />
    <circle cx="28" cy="28" r="2" fill="currentColor" /><circle cx="15" cy="36" r="2.5" fill="currentColor" />
    <circle cx="35" cy="14" r="2.5" fill="currentColor" />
  </svg>;
}

function TokenChecks({ row, now, enabled, paper }) {
  const [state, setState] = useState({});
  const request = useRef(null);
  useEffect(() => {
    if (!enabled) setState({});
    return () => request.current?.abort();
  }, [enabled]);
  const result = enabled && state.result;
  const expired = result?.at && staleShield(result, readingTime(now, result.at));
  const reading = result?.at && !expired ? result : null;
  async function check() {
    if (!enabled || state.busy || document.hidden) return;
    const controller = new AbortController();
    request.current = controller;
    setState({ busy: true });
    try {
      const next = await checkShield(row, controller.signal);
      if (!controller.signal.aborted) setState({ result: next });
    } catch (error) {
      if (!controller.signal.aborted) setState({ error: error.message === 'Rate limited' ?
        'Solana is rate limiting checks. Wait a minute before retrying.' :
        'Solana controls unknown. Check your connection and try again.' });
    }
  }
  const blocked = row.flagged ? 'Exit Preview is unavailable for a flagged mint.' : result?.blocked ||
    (result?.conflict && 'Refresh the token and recheck the controls before previewing an exit.');
  return <>
    <section className="radar-checks" aria-label="Swappy Shield">
      <div className="sw-row">
        <h3><svg viewBox="0 0 24 24" width="24" height="24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
          <path d="m12 2 9 4v5c0 5-4 9-9 11-5-2-9-6-9-11V6Z" /><path d="M12 7v6m0 2v2" />
        </svg>Swappy Shield</h3>
        <small>Top holders (Jupiter) <b>{radarPercent(row.concentration, false)}</b></small>
      </div>
      <ShieldEvidence row={row} reading={reading} />
      <div className="shield-status" role="status">
        {!enabled ? 'Reconnect and refresh the token to compare controls.' : state.busy ? 'Reading the finalized mint...' :
          state.error || (expired ? 'Solana check expired. Refresh the token to check again.' : reading ?
            `Solana mainnet / Finalized slot ${reading.slot} / ${time(reading.at)}` :
            result?.blocked || 'Solana has not been checked.')}
      </div>
      <button type="button" disabled={!enabled || !!result?.blocked || state.busy} aria-busy={!!state.busy} onClick={check}>
        {state.busy ? 'Checking Solana...' : result ? 'Recheck on Solana' : 'Check on Solana'}
      </button>
      <small>Swapper sends this mint and its slot number to Solana&rsquo;s public node. No wallet address is sent.</small>
    </section>
    <ExitPreview {...{ row, now, paper }} enabled={enabled && !blocked && !state.busy}
      reason={blocked || (state.busy ? 'Waiting for the mint check.' : null)} />
  </>;
}

function ExitPreview({ row, now, enabled, reason, paper }) {
  const [size, setSize] = useState('25');
  const [state, setState] = useState({});
  const active = useRef(null);
  const feedback = useRef(null);
  useEffect(() => () => active.current?.abort(), []);
  useEffect(() => {
    if (!enabled) { active.current?.abort(); setState({}); }
  }, [enabled]);
  useEffect(() => {
    if (state.result || state.error) feedback.current?.scrollIntoView({ block: 'nearest' });
  }, [state]);
  function change(amount) {
    active.current?.abort();
    setState({});
    setSize(amount);
  }
  async function check() {
    if (!enabled || state.busy || document.hidden || staleToken(row, Date.now())) return;
    const controller = new AbortController();
    active.current = controller;
    setState({ busy: true });
    try {
      const result = await exitPreview(row.mint, size, controller.signal);
      if (!controller.signal.aborted) setState({ result });
    } catch (error) {
      if (!controller.signal.aborted) setState({ error: error.message });
    }
  }
  const result = enabled && state.result;
  const tick = result ? readingTime(now, result.checked) : now;
  return <section className="radar-exit" aria-labelledby="exit-title">
    <h3 id="exit-title">Exit Preview</h3>
    <p>Jupiter receives the mint and amounts for two quotes. No wallet address is sent. Nothing is bought or sold.</p>
    <Choices label="Sample size" value={size} change={change} items={Object.fromEntries(exitSizes.map(n => [n, `${n} USDC`]))} />
    <button className="radar-primary" onClick={check} disabled={!enabled || state.busy} aria-busy={!!state.busy}>
      {state.busy ? 'Checking both directions...' : 'Check round trip'}
    </button>
    <div ref={feedback} role="status" aria-live="polite">
      {!enabled ? <p>{reason || 'Reconnect and refresh the token to check prices.'}</p> : state.error ? <p>{state.error}</p> :
        result && (tick >= result.expires || tick < result.checked ?
          <p>Preview expired. Check again for new prices.</p> : <>
            <small>Estimated return on {size} USDC</small>
            <strong className="radar-return">{result.returned} USDC</strong>
            <b>Difference: {result.difference} USDC ({result.change})</b>
            <small>Return quote uses {baseUnitsToDecimalString(BigInt(result.tokenUnits), row.decimals)} <bdi>{row.symbol}</bdi>.</small>
            <small>{result.routes} &middot; Checked {time(result.checked)} &middot; Expires {time(result.expires)}</small>
            <TrackEntry {...{ row, paper }} preview={result} />
          </>)}
    </div>
    <small>Jupiter Swap V2 (Ultra). Separate quotes ignore your first trade&rsquo;s effect, slippage, network fees and rent. They do not prove you can sell.</small>
  </section>;
}

function Details({ row, saved, canSave, toggle, back, now: tick, active, problem, paper }) {
  const [snapshot, setItem] = useState(row);
  const now = readingTime(tick, snapshot.checked);
  const item = currentToken(snapshot, now);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [revision, setRevision] = useState(0);
  const controller = useRef(null);
  const top = useRef(null);
  useLayoutEffect(() => {
    top.current.focus({ preventScroll: true });
    top.current.scrollIntoView({ block: 'start' });
    return () => controller.current?.abort();
  }, []);
  useEffect(() => {
    if (!active) {
      controller.current?.abort();
      setBusy(false);
    }
  }, [active]);
  async function refresh() {
    const request = new AbortController();
    controller.current = request;
    setBusy(true);
    setError('');
    setRevision(n => n + 1);
    try {
      const { rows } = await loadRadar('search', row.mint, request.signal);
      if (!rows.length || rows[0].decimals !== row.decimals || rows[0].program !== row.program ||
          (item.updated && !(rows[0].updated >= item.updated))) {
        throw new Error('Missing token');
      }
      if (!request.signal.aborted) setItem(rows[0]);
    } catch (e) {
      if (!request.signal.aborted) setError(e.message === rateError ? rateError : 'Could not refresh. Showing the previous check.');
    } finally { if (!request.signal.aborted) setBusy(false); }
  }
  const stale = staleToken(item, now);
  const count = item.buys != null && item.sells != null && item.buys + item.sells;
  return <section className="sw-block radar" aria-label="Token details">
    <div className="sw-row">
      <button ref={top} onClick={back}>&larr; Back to results</button>
      <button aria-pressed={saved} disabled={!canSave} onClick={() => toggle(item.mint)}>{saved ? 'Unsave mint' : 'Save mint'}</button>
    </div>
    {problem && <p role="alert">{problem}</p>}
    <div className="radar-identity">
      <small>Solana &middot; <bdi>{item.launchpad || 'Token'}</bdi> &middot; {item.verified == null ?
        'Verification unknown' : item.verified ? 'Jupiter verified' : 'Unverified'}</small>
      <h2><bdi>{item.symbol}</bdi></h2>
      <p><bdi>{item.name}</bdi></p>
      <small>Mint, not a wallet. Tickers can repeat.</small>
      <code>{item.mint}</code>
      <MintActions mint={item.mint} />
    </div>
    <div className="sw-row">
      <small>Jupiter Tokens V2 &middot; Checked {time(item.checked)}<br />{item.updated ? `Updated ${stamp(item.updated)}` : 'Update time unknown'}</small>
      <button onClick={refresh} disabled={!active || busy}>{busy ? 'Checking...' : 'Refresh token'}</button>
    </div>
    {error && <p role="alert">{error}</p>}
    {stale && <p className="radar-warning">Stale or undated data. Refresh the token for Shield and Exit Preview.</p>}
    {item.flagged && <p className="radar-warning">Jupiter flagged this mint as suspicious.</p>}
    <dl className="radar-stats">
      <div><dt>Price</dt><dd>{item.price == null ? 'Unknown' : price(item.price)}</dd></div>
      <div><dt>Market cap</dt><dd>{money(item.cap)}</dd></div>
      <div><dt>Liquidity</dt><dd>{money(item.liquidity)}</dd></div>
      <div><dt>1h change</dt><dd className={tone(item.move)}>{radarPercent(item.move)}</dd></div>
      <div><dt>1h volume</dt><dd>{money(item.volume)}</dd></div>
      <div><dt>Holders</dt><dd>{digits(item.holders)}</dd></div>
      {[['Created', item.created], ['First pool', item.pool], ['Graduated', item.graduated]].map(([label, at]) =>
        <div key={label}><dt>{label}</dt><dd>{at ? <time dateTime={new Date(at).toISOString()}>
          {new Date(at).toLocaleString([], { dateStyle: 'short', timeStyle: 'short' })}
        </time> : 'Unknown'}</dd></div>)}
    </dl>
    {(item.firstPoolId || item.graduatedPoolId) && <div className="sw-row radar-pools">
      {[['First pool', item.firstPoolId], ['Graduation pool', item.graduatedPoolId]].map(([name, id]) => id &&
        <a key={name} href={`https://explorer.solana.com/address/${id}`} target="_blank" rel="noreferrer"
          aria-label={`${name} on Explorer: ${id}`}>{name} on Explorer: {shortMint(id)}</a>)}
    </div>}
    <small>Dates from Jupiter. Missing graduation data does not mean the token is still on a bonding curve.</small>
    <div>
      <div className="sw-row"><b>1h buys: {digits(item.buys)}</b><b>Sells: {digits(item.sells)}</b></div>
      {!!count && <div className="radar-flow" aria-hidden="true"><div style={{ width: `${100 * item.buys / count}%` }} /></div>}
    </div>
    <div>
      <div className="sw-row">Developer holdings <b>{radarPercent(item.creator, false)}</b></div>
      <div className="sw-row">Organic Score <b>{item.score == null ? 'Unknown' :
        `${baseUnitsToDecimalString(round(item.score * 100n, scale), 2)} / 100`}</b></div>
      <small>Jupiter scores trading activity, not token safety.</small>
    </div>
    <TokenChecks key={revision} row={item} {...{ now, paper }} enabled={active && !busy && !error && !stale} />
  </section>;
}

export function MemeRadar({ now: tick, online, foreground, storageKey = radarKey }) {
  const pins = useLocal(storageKey, radarPins, [], true);
  const paper = useLocal(`${storageKey}:paper`, radarPositions, [], true);
  const [term, setTerm] = useState('');
  const [invalid, setInvalid] = useState(false);
  const [feed, setFeed] = useState({ tab: 'recent' });
  const [selected, setSelected] = useState(null);
  const [state, setState] = useState({});
  const [pump, setPump] = useState(false);
  const [limit, setLimit] = useState(15);
  const restore = useRef(null);
  const list = useRef(null);
  const saved = pins.value || [];
  const active = online && foreground;
  const watching = feed.tab === 'saved';
  const local = feed.tab === 'paper';
  const discovery = !local && !watching && feed.tab !== 'search';
  const ids = watching ? saved.join(',') : '';
  const query = watching ? ids : feed.query;
  const empty = watching && !ids;
  useEffect(() => {
    if (!active || empty || local) return;
    const controller = new AbortController();
    setState({ busy: true, feed, query });
    loadRadar(feed.tab, watching ? ids.split(',') : query, controller.signal).then(data => {
      if (!controller.signal.aborted) setState({ feed, query, ...data });
    }).catch(error => {
      if (!controller.signal.aborted) setState({ feed, query,
        error: error.message === rateError ? rateError : 'Could not load Jupiter data. Check your connection and retry.' });
    });
    return () => controller.abort();
  }, [active, empty, feed, query, ids, watching, local]);
  useLayoutEffect(() => {
    if (selected || !restore.current) return;
    const button = list.current.querySelector(`[data-mint="${restore.current}"]`) ?? list.current;
    button.focus({ preventScroll: true });
    button.scrollIntoView({ block: 'nearest' });
    restore.current = null;
  }, [selected]);
  const toggle = mint => pins.save(saved.includes(mint) ? saved.filter(value => value !== mint) : [mint, ...saved]);
  const data = active && !empty && state.feed === feed && state.query === query ? state : {};
  const now = readingTime(tick, data.checked);
  const busy = !local && active && !empty && (!data.feed || data.busy);
  const searching = busy && feed.tab === 'search' && radarQuery(term) === query;
  const missing = watching ? saved.filter(id => !data.rows?.some(row => row.mint === id)) : [];
  const rows = (data.rows || []).filter(token => !pump || token.launchpad === 'pump.fun');
  function choose(tab, query) {
    setFeed({ tab, query });
    setLimit(15);
    if (['saved', 'paper', 'search'].includes(tab)) setPump(false);
    if (tab !== 'search') setTerm('');
    setInvalid(false);
  }
  if (selected) {
    const pinned = saved.includes(selected.mint);
    const full = saved.length === maxSaved && !pinned;
    return <Details row={selected} {...{ toggle, now, active, paper }} saved={pinned} canSave={!!pins.value && !full}
      problem={pins.error || (full && 'Saved list full. Remove a mint before adding another.')}
      back={() => { restore.current = selected.mint; setSelected(null); pins.resetError(); }} />;
  }
  const header = <>
    <div className="radar-banner">
      <ScopeMark busy={!!busy} />
      <div><small>Solana / Read only</small><h2>Meme Radar</h2>
        <p>High risk. Check the mint, not just the ticker. No live trading.</p></div>
    </div>
    <Choices label="Radar feed" items={{ recent: 'New pools', graduated: 'Graduated', older: '30d+ pools',
      trending: 'Trending', saved: `Saved (${saved.length})`, paper: `Paper (${paper.value?.length ?? 0})` }} value={feed.tab} change={choose} />
  </>;
  if (local) return <section className="sw-block radar" aria-label="Solana Meme Radar">
    {header}
    <RadarPaper {...{ paper, active, now }} />
  </section>;
  return <section className="sw-block radar" aria-label="Solana Meme Radar" ref={list} tabIndex={-1}>
    {header}
    <form className="radar-search" onSubmit={event => {
      event.preventDefault();
      if (!active || searching) return;
      const value = radarQuery(term);
      if (!value) {
        setInvalid(true);
        event.currentTarget.elements.namedItem('radar-query').focus();
      } else choose('search', value);
    }}>
      <label htmlFor="radar-query">Ticker or full Solana mint</label>
      <input id="radar-query" type="search" placeholder="BONK or name:Bonk" value={term}
        autoComplete="off" autoCapitalize="off" spellCheck={false} maxLength={90} aria-invalid={invalid}
        aria-describedby={invalid ? 'radar-invalid' : 'radar-privacy'} onChange={event => { setTerm(event.target.value); setInvalid(false); }} />
      <button type="submit" disabled={!active || !term.trim() || searching} aria-busy={searching}>Search</button>
    </form>
    {invalid && <p id="radar-invalid" role="alert">Enter one ticker, a full mint or name: followed by up to 31 letters, digits or spaces.</p>}
    <small id="radar-privacy">Use name: for an exact name. Jupiter receives searches and your mint IDs when you open Saved.</small>
    {pins.error && <p role="alert">{pins.error}</p>}
    {!pins.value && <ConfirmButton label="Reset saved mints" title="Reset saved mints?" action="Reset"
      onConfirm={() => pins.save(null)}>This removes the unreadable Radar list on this device only.</ConfirmButton>}
    <div className="sw-row">
      <div><h3>{({ recent: 'Newest pools', graduated: 'Graduated in 7d', older: 'Pools 30 days or older',
        trending: 'Trending over 1h', saved: 'Saved mints', search: 'Exact matches' })[feed.tab]}</h3>
        {data.checked && <small>Checked {time(data.checked)} &middot; {rows.length} {rows.length === 1 ? 'result' : 'results'}</small>}</div>
      {!empty && <button disabled={!!busy || !active} onClick={() => setFeed({ ...feed })}>{data.error ? 'Retry' : 'Refresh'}</button>}
    </div>
    {discovery && <div className="radar-filter">
      <button type="button" aria-pressed={pump} onClick={() => { setPump(!pump); setLimit(15); }}>Pump.fun only</button>
      <small>{feed.tab === 'graduated' ? "Reported graduations among Jupiter's top 100 traded over 24h." :
        feed.tab === 'older' ? "First pool age among Jupiter's top 100 traded over 24h. Age is not a safety check." :
          'Launchpad or meme tag on Jupiter. Open a mint for Swappy Shield.'}</small>
    </div>}
    {empty ? <p>Open a token and choose Save mint to follow it here.</p> :
      !online ? <p role="status">Offline. Saved mints are still available. Reconnect for prices.</p> :
      busy ? <div className="radar-loading" role="status">Checking Jupiter...</div> :
      data.error ? <p role="alert">{data.error}</p> : !rows.length && !watching ?
        <p role="status">{pump ? 'No Pump.fun matches. Turn off the filter or try another feed.' : 'No matching tokens. Try another feed or a full mint.'}</p> : null}
    {!!rows.length && <div className="radar-list">
      <div className="radar-columns" aria-hidden="true"><span>Token / Pool age</span><span>Liquidity</span><span>1h move</span></div>
      {rows.slice(0, limit).map(token => {
        const row = currentToken(token, now);
        const stale = staleToken(row, now);
        return <button key={row.mint} data-mint={row.mint} className="radar-columns" onClick={() => setSelected(token)}
          aria-label={`Inspect ${row.symbol}, ${shortMint(row.mint)}, pool age ${age(row.pool, now)}, liquidity ${money(row.liquidity)}, 1h move ${radarPercent(row.move)}${row.launchpad ? `, ${row.launchpad}` : ''}${row.graduated ? `, graduated ${age(row.graduated, now)} ago` : ''}${stale ? ', stale' : ''}${row.flagged ? ', flagged' : ''}`}>
          <span><bdi>{row.symbol}</bdi> <small>{shortMint(row.mint)} / {age(row.pool, now)}</small>
            {row.launchpad && <small><bdi>{row.launchpad}</bdi>{row.graduated ? ` / Graduated ${age(row.graduated, now)} ago` : ''}</small>}
            {(stale || row.flagged) && <small className="down">{[stale && 'Stale', row.flagged && 'Flagged'].filter(Boolean).join(' / ')}</small>}</span>
          <span>{money(row.liquidity)}</span>
          <span className={tone(row.move)}>{radarPercent(row.move)}</span>
          <span aria-hidden="true">&rsaquo;</span>
        </button>;
      })}
    </div>}
    {rows.length > limit && <button type="button" onClick={() => setLimit(limit + 15)}>Show more tokens</button>}
    {!busy && missing.map(mint => <div key={mint} className="sw-row">
      <div><small>No current data</small><code>{mint}</code></div>
      <button aria-label={`Remove ${shortMint(mint)}`} onClick={() => toggle(mint)}>Remove</button>
    </div>)}
    <small>Pool age starts at the first reported pool, not token creation. Data can lag. A listing is not a safety check.</small>
  </section>;
}
