import React, { useEffect, useRef, useState } from 'react';
import { CHAIN_META, getAssetById } from '../../lib/assets.js';
import { defaultBoard, interpret, memoryKey, preferences, symbols } from '../../lib/swappy.js';
import { LiveMode } from '../../lib/tradingMode.js';
import { Alerts } from './Alerts.jsx';
import { AgentDashboard } from './AgentDashboard.jsx';
import { Boards } from './Boards.jsx';
import { Brief } from './Brief.jsx';
import { Help } from './Help.jsx';
import { MarketFeed } from './MarketFeed.jsx';
import { Portfolio } from './Portfolio.jsx';
import { Practice } from './Practice.jsx';
import { Research } from './Research.jsx';
import { StrategyLab } from './StrategyLab.jsx';
import { StrategyMarket } from './StrategyMarket.jsx';
import { LaunchReplay } from './LaunchReplay.jsx';
import { MemeRadar } from './MemeRadar.jsx';
import { VoiceInput } from './VoiceInput.jsx';
import { Choices, ConfirmButton, useLocal } from './Controls.jsx';
import { suggestTool } from '../../lib/intelligence.js';
import './swappy.css';

const navigation = {
  strategies: 'Strategy Market', agents: 'Agent dashboard',
  launch: 'Launch replay', autopilot: 'Autopilot', perps: 'Paper perps',
  brief: 'Daily brief', feed: 'Market feed', boards: 'Boards', radar: 'Meme Radar', lab: 'Strategy Lab', practice: 'Practice',
  research: 'Research', portfolio: 'Portfolio', alerts: 'Alerts', quote: 'Explain quote', memory: 'Memory', help: 'Help',
};
const examples = [
  'Build a weekly board for BTC and SOL with news and sentiment',
  'Backtest SMA on SOL this month',
  'Research Ethereum this week',
  'What if SOL drops 10%?',
  'Show me how liquidity can disappear',
  'Alert me when ETH falls below $2,000',
  'Swap 100 USDC on Base to SOL on Solana',
  'What can you do?',
];

function Memory({ memory, go }) {
  const [draft, setDraft] = useState(memory.value || { favorites: defaultBoard.symbols, guided: true, learned: [] });
  const [notice, setNotice] = useState('');
  function update(patch) { setDraft({ ...draft, ...patch }); setNotice(''); }
  return <div className="sw-block">
    <div className="sw-row"><h2>Swappy Memory</h2><span className="sticker sticker-yellow">{memory.value ? 'ON DEVICE' : 'OFF'}</span></div>
    <p>Save your markets, briefing style and completed practice checks in this browser. No prompts, addresses, balances or trading permissions.</p>
    <h3>Favorite markets</h3>
    <Choices label="Favorites" items={Object.fromEntries(symbols.map(s => [s, s]))} value={draft.favorites}
      multiple change={favorites => update({ favorites })} />
    <small>{draft.favorites.join(' / ') || 'Choose at least one market.'}</small>
    <h3>Briefing style</h3>
    <Choices label="Briefing style" items={{ guided: 'Guided', quick: 'Quick' }} value={draft.guided ? 'guided' : 'quick'}
      change={v => update({ guided: v === 'guided' })} />
    <small>{draft.guided ? 'Include a short lesson on risk.' : 'Focus on the numbers and headlines.'}</small>
    <p className="sw-callout">{draft.learned.length} of 3 practice checks complete</p>
    <div className="sw-actions">
      <button className="sw-primary" disabled={!draft.favorites.length} onClick={() => {
        if (memory.save(draft)) setNotice('Saved in this browser.');
      }}>{memory.value ? 'Save changes' : 'Enable memory'}</button>
      <button onClick={() => go({ page: 'boards' })}>Cancel</button>
      {(memory.error || memory.value) && <ConfirmButton label="Turn off and erase memory" title="Erase Swappy Memory?"
        action="Erase memory" onConfirm={() => {
          if (!memory.save(null)) return;
          setDraft({ favorites: defaultBoard.symbols, guided: true, learned: [] });
          setNotice('Memory is off. Saved preferences and checks were erased.');
        }}>
        This removes your preferences and practice progress. Your boards, paper trades and reminders will stay.
      </ConfirmButton>}
    </div>
    <span role="status">{notice}</span>
  </div>;
}

function Draft({ draft, editing, onReview, cancel, online }) {
  function label(id) {
    const asset = getAssetById(id);
    return `${asset.ticker} on ${CHAIN_META[asset.chain].name}`;
  }
  return <div className="sw-block">
    <span className="sticker sticker-yellow">PREVIEW ONLY</span><h2>Review swap draft</h2>
    <div className="sw-line">Send <b>{draft.amount} {label(draft.from)}</b></div>
    <div className="sw-line">Receive <b>{label(draft.to)}</b></div>
    {editing ? <p role="status">Submit your edit to review a new draft, or clear the request to keep this one.</p> :
      <p>Ask me to change the amount, or replace the swap form and request a new Rift quote. No order or payment.</p>}
    <div className="sw-actions">
      <button className="sw-primary" disabled={editing || !online} onClick={() => onReview(draft)}>Use draft &amp; get live quote</button>
      <button onClick={cancel}>Cancel</button>
    </div>
  </div>;
}

function Explanation({ quote, now, from, to }) {
  const valid = quote?.id && Date.parse(quote.expires_at) > now;
  return <div className="sw-block">
    <h2>Inside your quote</h2>
    {valid ? <>
      <p className="sw-callout">For {quote.amount_in} {from.ticker} on {CHAIN_META[from.chain].name}, Rift estimates
        {' '}{quote.estimated_amount_out} {to.ticker} on {CHAIN_META[to.chain].name}.</p>
      {quote.estimated_execution_cost && <p>Estimated execution cost: {quote.estimated_execution_cost} {to.ticker}.
        This is already reflected in your estimate. Don't subtract it twice.</p>}
      <p>Your sending wallet pays network gas separately. Rift re-prices the route at execution, so the amount delivered can change.</p>
    </> : <p>No current quote. Choose a pair and amount on the swap screen first.</p>}
    <a href="#swap">Back to swap</a>
  </div>;
}

const compact = window.matchMedia('(max-width: 850px)');

export default function Swappy({ visit, ...props }) {
  // A dock shortcut resets the selected tool, not an unfinished question.
  const [prompt, setPrompt] = useState('');
  return <Workspace key={visit} {...props} prompt={prompt} setPrompt={setPrompt} />;
}

function Workspace({ onReview, quote, now, from, to, portfolio, readPerps, online, foreground, startPage, onTool, monitor, prompt, setPrompt }) {
  const live = React.useContext(LiveMode);
  const [request, setRequest] = useState(() => ({
    page: startPage === 'gas' ? 'alerts' : startPage,
    chain: startPage === 'gas' ? 'ethereum' : undefined,
    id: startPage === 'brief' ? 0 : 1,
  }));
  const [topic, setTopic] = useState(null);
  const [error, setError] = useState('');
  const [narrow, setNarrow] = useState(compact.matches);
  const input = useRef(null);
  const result = useRef(null);
  const memory = useLocal(memoryKey, preferences, null);
  const favorites = memory.value?.favorites || defaultBoard.symbols;
  const guided = memory.value?.guided ?? true;
  const page = request.page;
  const paperOnly = 'Switch to Paper in Profile > Settings to use paper Perps. Positions stay separate.';
  const hint = error && error !== paperOnly ? suggestTool(prompt) : null;
  const dashboard = page === 'portfolio' || page === 'feed';
  const resultFirst = dashboard || page === 'radar' || (narrow && page !== 'brief');

  useEffect(() => {
    const resize = () => setNarrow(compact.matches);
    compact.addEventListener('change', resize);
    return () => compact.removeEventListener('change', resize);
  }, []);
  useEffect(() => {
    if (request.id) result.current?.focus({ preventScroll: true });
    if (request.id) {
      if (compact.matches && page === 'brief') result.current?.scrollIntoView({ block: 'start' });
      else window.scrollTo(0, 0);
    }
  }, [request.id]);
  function go(next) {
    if (next.page === 'perps' && live) {
      setError(paperOnly);
      focusEditor();
      return;
    }
    if (next.page === 'autopilot' || next.page === 'perps') {
      window.location.hash = next.page;
      return;
    }
    onTool(next.page);
    setError('');
    if (next.page !== 'radar' && !next.limits && !next.clarify && !next.tools) setPrompt('');
    if (next.draft) setTopic({ draft: next.draft });
    else if (next.symbol) setTopic({ symbols: [next.symbol], period: next.period === 'week' ? 'week' : 'day' });
    else if (next.page !== 'boards') setTopic(null);
    setRequest(last => ({ ...next, id: last.id + 1 }));
  }
  function focusEditor() {
    // On touch WebKit, focusing a field below the response need not scroll it into view.
    input.current.focus({ preventScroll: true });
    input.current.form.scrollIntoView({ block: compact.matches ? 'center' : 'nearest' });
  }
  function ask(text) {
    try { go(interpret(text, topic, favorites)); }
    catch (problem) { setError(problem.message); focusEditor(); }
  }
  function fill(text) {
    setPrompt(text);
    setError('');
    focusEditor();
  }
  const openMarket = next => go({ ...next, page: 'strategies' });
  const follow = topic?.draft ? 'Make it 25' : topic?.focus ?
    (['month', 'year'].includes(topic.period) ? `Backtest it this ${topic.period}` : 'What was its biggest dip?') : null;
  const sidebar = <aside className="sw-side" key="tools">
      <div className="sw-composer">
        <div className="sw-welcome">
          <h1>Ask<br /><em>Swappy.</em></h1>
          <img width="120" height="100" src={prompt ? '/swappythink.png' : page === 'draft' ? '/swappyready.png' : '/swappyhello.png'} alt="" />
        </div>
        <form onSubmit={e => { e.preventDefault(); ask(prompt); }}>
          <label htmlFor="swappy-prompt">{topic?.focus ? `Following ${topic.focus}` : 'What can I help with?'}</label>
          <textarea ref={input} id="swappy-prompt" placeholder="Compare BTC and SOL this week" value={prompt}
            aria-invalid={!!error} aria-describedby={error ? 'swappy-error' : undefined}
            maxLength={180} rows={3} autoComplete="off" autoCapitalize="sentences" spellCheck={false}
            onKeyDown={e => {
              if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) { e.preventDefault(); ask(prompt); }
            }} onChange={e => { setPrompt(e.target.value); setError(''); }} />
          {hint ? <div className="sw-hint" id="swappy-error" role="status">
            <small>ON-DEVICE SUGGESTION</small>
            <strong>{hint.title}</strong>
            <p>{hint.detail}</p>
            {hint.command && <button type="button" onClick={() => fill(hint.command)}>Use &ldquo;{hint.command}&rdquo;</button>}
          </div> : error && <>
            <p role="alert" id="swappy-error">{error}</p>
            <button type="button" onClick={() => go({ page: 'help', tools: true })}>Browse Swappy tools</button>
          </>}
          <button type="submit" disabled={!prompt.trim()} className="sw-primary">Ask Swappy <span aria-hidden="true">&rarr;</span></button>
        </form>
        <VoiceInput key={request.id} onText={fill} />
        <small>Local commands. Never enter wallet secrets. Nothing signs or sends here.</small>
      </div>
      <nav aria-label="Swappy tools">
        {Object.entries(navigation).map(([key, name]) => <button key={key} aria-pressed={key === page}
          className={key === 'strategies' ? 'sw-market-link' : undefined}
          onClick={() => go({ page: key })}>{name}{key === 'memory' ? memory.value ? ` ${memory.value.learned.length}/3` : ' off' : ''}
          {key === 'strategies' && <span aria-hidden="true">Practice &rarr;</span>}</button>)}
      </nav>
      <div className="sw-examples">
        <h3>Try asking</h3>
        {[follow, ...examples].filter(Boolean).map(text => <button key={text} onClick={() => fill(text)}>
          {text} <span aria-hidden="true">&#8599;</span></button>)}
      </div>
    </aside>;
  return <main className={dashboard ? `sw-desk ${page}-desk` : page === 'radar' ? 'sw-desk radar-desk' : 'sw-desk'}>
    {!resultFirst && sidebar}
    <section key={request.id} tabIndex={-1} ref={result} className="sw-result" aria-label="Swappy response">
      {resultFirst && !dashboard && page !== 'radar' && <button className="sw-jump" onClick={focusEditor}>Ask Swappy &amp; tools <span aria-hidden="true">&darr;</span></button>}
      {memory.error && <p role="alert">{memory.error}</p>}
      {page === 'brief' && <Brief {...{ favorites, guided, go, portfolio, now, online }} personal={!!memory.value} />}
      {page === 'feed' && <MarketFeed {...{ now, online, foreground }} />}
      {page === 'portfolio' && <Portfolio {...{ request, go, portfolio, now, online, foreground, readPerps, onReview }} />}
      {page === 'alerts' && <Alerts {...{ request, monitor, online }} />}
      {page === 'help' && <Help tools={request.tools} limits={request.limits} clarify={request.clarify}
        fill={fill} go={go} edit={focusEditor} />}
      {page === 'memory' && <Memory {...{ memory, go }} />}
      {page === 'boards' && <Boards {...{ request, favorites, go, guided }} onTopic={setTopic} />}
      {page === 'strategies' && <StrategyMarket {...{ request, favorites, openMarket, narrow }} onTopic={setTopic} openAgents={() => go({ page: 'agents' })} />}
      {page === 'agents' && <AgentDashboard {...{ openMarket, online }} />}
      {page === 'launch' && <LaunchReplay />}
      {page === 'radar' && <MemeRadar {...{ now, online, foreground }} showPerps />}
      {page === 'lab' && <StrategyLab {...{ request, favorites, now, openMarket }} onTopic={setTopic} />}
      {page === 'research' && <Research {...{ request, favorites }} onTopic={setTopic} />}
      {page === 'practice' && <Practice request={request} memory={memory} onFinish={() => go({ page: 'boards' })} />}
      {page === 'draft' && <Draft draft={request.draft} online={online} editing={!!prompt.trim()} onReview={onReview} cancel={() => go({ page: 'boards' })} />}
      {page === 'quote' && <Explanation {...{ quote, now, from, to }} />}
    </section>
    {resultFirst && !dashboard && sidebar}
  </main>;
}
