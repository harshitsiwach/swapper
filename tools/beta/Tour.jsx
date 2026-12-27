import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { Appearance, Wordmark } from '../../src/components/Appearance.jsx';
import { LaunchReplay } from '../../src/components/swappy/LaunchReplay.jsx';
import { MemeRadar } from '../../src/components/swappy/MemeRadar.jsx';
import { Practice } from '../../src/components/swappy/Practice.jsx';
import { Research } from '../../src/components/swappy/Research.jsx';
import { ShieldEvidence } from '../../src/components/swappy/ShieldEvidence.jsx';
import { StrategyLab } from '../../src/components/swappy/StrategyLab.jsx';
import { useOnline } from '../../src/lib/pwa.js';
import '../../src/index.css';
import '../../src/components/swappy/swappy.css';
import './tour.css';

const stops = [
  { id: 'radar', name: 'Meme Radar', title: 'Who can mint more?',
    task: 'Open a pool. Check the full mint, then use Check on Solana under Swappy Shield. Do both sources agree?' },
  { id: 'research', name: 'Research', title: 'What did the chart hide?',
    task: 'Compare SOL with BTC over one week. Find the biggest dip and the time the source was checked.' },
  { id: 'launch-replay', name: 'Launch replay', title: 'Call it before you look.',
    task: 'Guess whether the reserve fell by half. Compare the recorded low with the estimate, then try another launch.' },
  { id: 'practice', name: 'Practice', title: 'Where did the fees go?',
    task: 'Start with 100 sample USDC. Compare Flat with a 10% drop, then try the three quick checks.' },
  { id: 'lab', name: 'Strategy Lab', title: 'One buy or four?',
    task: 'Compare buying once with spreading the same $100 over four buys. Which had the bigger dip?' },
  { id: 'paper', name: 'Paper trade', title: 'Try a trade with virtual cash.',
    task: 'Preview a $100 paper buy of SOL. Cancel it first. If you record it, which balance changes?' },
];
const feedback = { id: 'feedback', name: 'Feedback' };
const noTopic = () => {};
const number = index => String(index + 1).padStart(2, '0');

function Next({ to, children }) {
  return <a className="tour-next" href={`#${to.id}`}>
    {children ?? `Next: ${to.name}`} <span aria-hidden="true">&rarr;</span>
  </a>;
}

function Welcome() {
  return <main className="tour-start">
    <div className="tour-intro">
      <div>
        <div className="tour-kicker">Practice with Swappy</div>
        <h1>Check a token.<br />Try a <em>paper</em> trade.</h1>
        <p>Compare a token&rsquo;s controls, replay a real launch and test a trade with virtual cash. No sign-in, wallet or deposit.</p>
        <Next to={stops[0]}>Start the tour</Next>
      </div>
      <div className="tour-scope" aria-hidden="true">
        <svg viewBox="0 0 400 400" fill="none" stroke="currentColor" strokeWidth="2">
          <circle cx="200" cy="200" r="176" fill="var(--mint)" />
          <circle cx="200" cy="200" r="128" strokeDasharray="4 8" />
          <path d="M200 0v400M0 200h400" strokeDasharray="6 10" />
          <g fill="var(--gold)" stroke="var(--black)" strokeWidth="3">
            <circle cx="93" cy="60" r="10" /><circle cx="375" cy="218" r="7" />
            <path d="m75 288 6 18 18 6-18 6-6 18-6-18-18-6 18-6Z" />
          </g>
        </svg>
        <img src="/swappyhello.png" width="714" height="594" alt="" />
      </div>
    </div>
    <nav aria-label="Jump to a tour stop" className="tour-route">
      {stops.map((stop, index) => <a key={stop.id} href={`#${stop.id}`}>
        <span>{number(index)}</span>{stop.name}
      </a>)}
    </nav>
    <p className="tour-note">Market tools use public feeds. To practice without sending requests, choose Launch replay or Practice.</p>
  </main>;
}

function Discovery({ now, online, foreground }) {
  const [sample, setSample] = useState(false);
  return <div className="sw-stack">
    <div className="sw-row">
      <small>{sample ? 'Fictional example. No live mint or quote.' : 'No fresh results? Try a sample comparison.'}</small>
      <button type="button" onClick={() => setSample(!sample)}>{sample ? 'Back to Meme Radar' : 'Try sample Shield'}</button>
    </div>
    {sample ? <section className="sw-block radar" aria-label="Sample Swappy Shield">
      <div className="tour-kicker">Sample only / Fictional token</div>
      <h2>Swappy Shield</h2>
      <ShieldEvidence row={{ symbol: 'DEMO', mintControl: 'Disabled', freezeControl: 'Unknown' }}
        reading={{ mintControl: 'Active', freezeControl: 'Disabled', conflict: true,
          program: 'Token-2022', decimals: 6, supply: '1000000', extensions: ['transferHook'] }} />
      <p className="sw-callout">The mint row disagrees. The missing freeze check is a different issue: unknown does not mean disabled.</p>
    </section> : <MemeRadar {...{ now, online, foreground }} storageKey="swapper-beta-radar-v1" />}
  </div>;
}

function TimedTool({ id }) {
  const online = useOnline();
  const [now, setNow] = useState(Date.now);
  const [foreground, setForeground] = useState(!document.hidden);
  useEffect(() => {
    function resume() { setNow(Date.now()); setForeground(!document.hidden); }
    document.addEventListener('visibilitychange', resume);
    window.addEventListener('pageshow', resume);
    const timer = setInterval(() => { if (!document.hidden) setNow(Date.now()); }, 1000);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', resume);
      window.removeEventListener('pageshow', resume);
    };
  }, []);
  if (id === 'radar') return <Discovery {...{ now, online, foreground }} />;
  return <StrategyLab request={{ mode: id === 'paper' ? 'paper' : 'compare', size: '100' }} favorites={['SOL']} now={now}
    onTopic={noTopic} storageKey="swapper-beta-paper-v1" />;
}

function Stop({ index }) {
  const { id, name, title, task } = stops[index];
  const next = stops[index + 1] ?? feedback;
  return <main className="sw-desk tour-stop">
    <aside className="tour-guide">
      <div className="tour-kicker">{number(index)} / {stops.length} &middot; {name}</div>
      <h1>{title}</h1>
      <p>{task}</p>
      <Next to={next} />
      <a href={`#${stops[index - 1]?.id ?? 'start'}`}>&larr; {index ? 'Previous stop' : 'Tour overview'}</a>
    </aside>
    <section className="sw-result" aria-label={name} tabIndex={-1}>
      {['radar', 'lab', 'paper'].includes(id) && <TimedTool id={id} />}
      {id === 'research' && <Research request={{}} favorites={['SOL']} onTopic={noTopic} />}
      {id === 'launch-replay' && <LaunchReplay />}
      {id === 'practice' && <Practice onFinish={() => { window.location.hash = next.id; }} />}
      <div className="tour-forward"><Next to={next}>Continue to {next.name}</Next></div>
    </section>
  </main>;
}

function Feedback() {
  const [again, setAgain] = useState('');
  const [snag, setSnag] = useState('');
  const [message, setMessage] = useState('');
  const note = `Swapper practice tour. I'd revisit: ${again}. First snag: ${snag}.`;
  async function copy() {
    try { await navigator.clipboard.writeText(note); setMessage('Copied. Share it with your host if you like.'); }
    catch { setMessage('Select the note above to copy it manually.'); }
  }
  return <main className="tour-feedback">
    <img src="/swappyready.png" alt="" width="100" height="88" />
    <div className="tour-kicker">Private beta / Optional feedback</div>
    <h1>What would you try again?</h1>
    <p>Nothing is sent or saved by this form. Copy a short note to share with your host, or simply close this tab.</p>
    <label>Tool you would revisit
      <select autoComplete="off" value={again} onChange={event => { setAgain(event.target.value); setMessage(''); }}>
        <option value="">Choose a tool</option>
        {stops.map(stop => <option key={stop.id}>{stop.name}</option>)}
        <option>None yet</option>
      </select>
    </label>
    <label>First thing that slowed you down
      <select autoComplete="off" value={snag} onChange={event => { setSnag(event.target.value); setMessage(''); }}>
        <option value="">Choose an answer</option>
        {['Nothing', 'Navigation', 'Missing data', 'Understanding Shield', 'Fees', 'Paper vs real money', 'Something else']
          .map(item => <option key={item}>{item}</option>)}
      </select>
    </label>
    {again && snag && <><output>{note}</output><button type="button" className="tour-next" onClick={copy}>Copy feedback</button></>}
    <span role="status">{message}</span>
    <a href="#start">Back to the tour</a>
  </main>;
}

function Tour() {
  const [hash, setHash] = useState(window.location.hash);
  const root = useRef(null);
  useEffect(() => {
    const change = () => setHash(window.location.hash);
    window.addEventListener('hashchange', change);
    return () => window.removeEventListener('hashchange', change);
  }, []);
  useLayoutEffect(() => {
    const title = root.current.querySelector('h1');
    title.tabIndex = -1;
    if (hash) title.focus({ preventScroll: true });
    window.scrollTo(0, 0);
  }, [hash]);
  const index = stops.findIndex(stop => hash === `#${stop.id}`);
  return <div className="tour" ref={root}>
    <header className="topbar">
      <a className="logo-sticker" href="#start" aria-label="Swapper tour overview"><Wordmark /></a>
      <div className="header-actions"><span>Private beta</span><Appearance /></div>
    </header>
    {index !== -1 ? <Stop key={index} index={index} /> : hash === '#feedback' ? <Feedback /> : <Welcome />}
    <footer>No wallet connections, deposits or real orders. Saved mints and paper trades stay in this browser.</footer>
  </div>;
}

createRoot(document.getElementById('root')).render(<Tour />);
