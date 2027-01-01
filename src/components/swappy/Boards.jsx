import React, { useEffect, useState } from 'react';
import { boardKey, boardLibrary, boardTitle, defaultBoard, lenses, sections, symbols } from '../../lib/swappy.js';
import { clock, compact, intel, mentions, metric, price, pulse, sources, stamp, summary } from '../../lib/market.js';
import { Choices, ConfirmButton, LoadState, MarketIcon, Series, useFeed, useLocal } from './Controls.jsx';

export function Headlines({ feed, picks, limit = 4 }) {
  const [only, setOnly] = useState(false);
  const stories = feed.items.filter(item => !picks || !only || mentions(item, picks)).slice(0, limit);
  return <>
    {picks && <button aria-pressed={only} onClick={() => setOnly(!only)}>Only {picks.join(', ')}</button>}
    {!stories.length && <p>No matching headlines in the past 72 hours.</p>}
    {stories.map(story => <div className="sw-story" key={story.url}>
      <a href={story.url} target="_blank" rel="noreferrer">{story.title} &#8599;</a>
      <small>{story.source} {story.author && ` / ${story.author}`} &middot; {stamp(story.time)}</small>
    </div>)}
    {!!feed.missing.length && <p>{feed.missing.join(', ')} unavailable</p>}
  </>;
}

export function Intel({ section, picks, limit }) {
  const { data, busy, retry } = useFeed(section, () => intel(section));
  const [name, url] = sources[section];
  return <section className={`sw-block sw-${section}`}>
    <h3>{sections[section]}</h3>
    {!data ? <LoadState title={name} busy={busy} retry={retry} /> : <>
      {section === 'news' ? <Headlines feed={data} picks={picks} limit={limit} /> :
        section === 'sentiment' ? <>
          <div className="sw-index"><strong>{data.score}</strong>/100 &middot; {data.label}</div>
          <div className="sw-meter"><i style={{ left: `${data.score}%` }} /></div>
          <p>Bitcoin Fear &amp; Greed &middot; {stamp(data.time)}
            {data.previous !== null && ` / Previous: ${data.previous}`}. Not a market-wide gauge.</p>
        </> : section === 'trending' ? <>
          {data.items.map(item => <div key={item.rank} className="sw-line">
            <span>{item.rank}. {item.name}</span><b>{item.symbol}</b>
          </div>)}
          <p>Search popularity, not price gains.</p>
        </> : <>
          {(section === 'volume' ? picks : data.keys).map(key => <div key={key} className="sw-line">
            <span>{key}</span><b>{data.values[key] ? compact(data.values[key]) : 'Unavailable'}</b>
          </div>)}
          <p>{section === 'volume' ? 'Reported 24h USD volume. Not available swap liquidity.' :
            'TVL moves with prices, even without deposits or withdrawals.'}</p>
        </>}
      {data.partial && <button disabled={busy} onClick={retry}>Retry missing data</button>}
    </>}
    <small>{url ? <a href={url} rel="noreferrer" target="_blank">{name}</a> : name}
      {data && ` / Checked ${clock(data.checked)}`}</small>
  </section>;
}

export function Pulse({ board, go, focus, setFocus, guided = true }) {
  const { symbols: picks, lens, period } = board;
  const { data, busy, retry } = useFeed(`${picks.join()}-${period}`, () => pulse(picks, period), 60000);
  const row = data?.rows.find(r => r.symbol === focus);
  return <div className="sw-block">
    <div className="sw-row"><h3>Market Pulse</h3><small>Coinbase / USD {data?.checked && ` / ${clock(data.checked)}`}</small></div>
    {!data ? <LoadState title="Coinbase" busy={busy} retry={retry} /> : <>
      <p className="sw-callout">{summary(data.rows, picks.length, lens)}</p>
      <div className="sw-markets">{picks.map(symbol => {
        const r = data.rows.find(p => p.symbol === symbol);
        return <button key={symbol} disabled={!r} aria-pressed={symbol === focus} onClick={() => setFocus(symbol)}>
          <MarketIcon symbol={symbol} /><b>{symbol}</b>
          <span>{r ? price(r.last.value) : 'Unavailable'}</span>
          {r && <strong>{metric(r, lens)}</strong>}
        </button>;
      })}</div>
      {data.rows.length < picks.length && <button onClick={retry} disabled={busy}>Retry missing prices</button>}
      {row && <>
        <Series key={`${row.symbol}-${period}`} title={row.symbol} points={row.points} format={price} />
        <div className="sw-stats">
          {Object.entries(lenses).map(([key, title]) => <span key={key}>{title}<b>{metric(row, key)}</b></span>)}
        </div>
        {guided && <p>{{
          change: 'First to last sampled price, before trading costs.',
          dip: 'The largest drop from a peak to a later price. A recovery can hide a dip.',
          range: 'The distance from the high to the low as a share of the starting price.',
        }[lens]}</p>}
        <div className="sw-actions">
          <button onClick={() => go({ page: 'research', symbol: focus, period })}>Research {focus}</button>
          <button onClick={() => go({ page: 'lab', symbol: focus, period: 'week' })}>Backtest {focus}</button>
          <button onClick={() => go({ page: 'alerts', symbol: focus })}>Set {focus} alert</button>
        </div>
      </>}
    </>}
    <small>Sampled prices, not executable Rift quotes.</small>
  </div>;
}

export function Boards({ request, favorites, go, onTopic, guided }) {
  const library = useLocal(boardKey, boardLibrary, []);
  const [opened, setOpened] = useState(request.board ?? library.value?.[0] ?? { ...defaultBoard, symbols: favorites });
  const [board, setBoard] = useState(opened);
  const [editing, setEditing] = useState(false);
  const [focus, setFocus] = useState(board.symbols[0]);
  const [name, setName] = useState('');
  const [notice, setNotice] = useState('');
  const saved = !!opened.name;
  const changed = saved && JSON.stringify(board) !== JSON.stringify(opened);
  useEffect(() => {
    onTopic({ symbols: board.symbols, period: board.period, focus });
  }, [board, focus, onTopic]);
  function open(next) {
    setOpened(next);
    setBoard(next);
    setFocus(next.symbols[0]);
    setEditing(false);
    setNotice('');
    library.resetError();
  }
  function edit() {
    setEditing(true);
    setName(opened.name || boardTitle(board));
    setNotice('');
  }
  function cancel() {
    open(opened);
  }
  function save() {
    const value = { ...board, name: name.trim() };
    if (library.save([value, ...library.value.filter(item => item.name !== opened.name)])) {
      open(value);
      setNotice('Saved on this device.');
    }
  }
  function remove() {
    const remaining = library.value.filter(item => item.name !== opened.name);
    if (library.save(remaining)) open(remaining[0] || { ...defaultBoard, symbols: favorites });
  }
  const preview = !board.symbols.length ? null : <Pulse {...{ board, go, focus, setFocus, guided }} />;
  return <div className="sw-stack">
    <div className="sw-block">
      <div className="sw-row">
        <h2>{opened.name || 'Swappy Boards'}</h2>
        <span className="sticker sticker-yellow">{!saved || editing || changed ? 'PREVIEW' : 'SAVED'}</span>
      </div>
      {library.value && !editing && <div className="sw-actions">
        {library.value.map(item => <button key={item.name} aria-pressed={opened.name === item.name} onClick={() => open(item)}>{item.name}</button>)}
        <button onClick={() => open({ ...defaultBoard, symbols: favorites })}>+ New board</button>
        <button className="radar-link" onClick={() => go({ page: 'radar' })}>Meme Radar <span aria-hidden="true">&#8599;</span></button>
      </div>}
      {library.error && <p role="alert">{library.error}</p>}
      {!library.value && <ConfirmButton label="Reset saved boards" title="Reset saved boards?" action="Reset"
        onConfirm={() => { if (library.save(null)) open({ ...defaultBoard, symbols: favorites }); }}>
        This removes all saved board layouts from this browser. Your preferences and paper trades will stay.
      </ConfirmButton>}
      {editing && <>
        <label>Board name<input autoComplete="off" maxLength={24} value={name} onChange={e => setName(e.target.value)} /></label>
        <Choices label="Markets" items={Object.fromEntries(symbols.map(s => [s, s]))} multiple value={board.symbols}
          change={picks => {
            setBoard({ ...board, symbols: picks });
            if (!picks.includes(focus)) setFocus(picks[0]);
          }} />
        {board.symbols.length ? <small>In order: {board.symbols.join(' / ')}</small> : <p role="alert">Choose at least one market.</p>}
        <Choices label="Sections" items={sections} value={board.sections} multiple
          change={parts => setBoard({ ...board, sections: parts, intelFirst: !!parts.length && board.intelFirst })} />
        <label className="sw-check"><input type="checkbox" disabled={!board.sections.length} checked={board.intelFirst}
          onChange={e => setBoard({ ...board, intelFirst: e.target.checked })} />Show intel first</label>
        <small>Only the name and layout are saved. Up to eight boards per browser.</small>
      </>}
      <div className="sw-row">
        <Choices label="Price window" items={{ day: '1D', week: '1W' }} value={board.period} change={period => setBoard({ ...board, period })} />
        <Choices label="Chart lens" items={lenses} value={board.lens} change={lens => setBoard({ ...board, lens })} />
      </div>
      <div className="sw-actions">
        {editing ? <>
          <button className="sw-primary" disabled={!board.symbols.length} onClick={save}>Save board</button>
          <button onClick={cancel}>Cancel</button>
        </> : library.value && <>
          <button className="sw-primary" onClick={edit}>{saved ? 'Edit board' : 'Edit & save'}</button>
          {changed && <button onClick={cancel}>Undo preview</button>}
          {saved && <ConfirmButton label="Delete board" title="Delete board?" action="Delete" onConfirm={remove}>
            Remove "{opened.name}" from this browser. Your other boards won't change.
          </ConfirmButton>}
        </>}
        <span role="status">{notice}</span>
      </div>
    </div>
    {!board.intelFirst && preview}
    {!!board.sections.length && !!board.symbols.length && <div className="sw-feeds">{board.sections.map(section =>
      <Intel key={section} section={section} picks={board.symbols} />)}</div>}
    {board.intelFirst && preview}
  </div>;
}
