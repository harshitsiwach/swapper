import React, { useEffect, useRef, useState } from 'react';
import { TokenHYPE } from '@web3icons/react';
import { CHAIN_META } from '../../lib/assets.js';
import { STATIC_NETWORKS } from '../Icon.jsx';
import { InstallApp } from '../InstallApp.jsx';
import Arcade from './Arcade.jsx';
import { Arrow, Glyph, Modes, SwapDemo } from './Tour.jsx';
import './site.css';

const networks = ['ethereum', 'solana', 'bitcoin', 'base', 'hyperliquid', 'arbitrum', 'polygon', 'bsc',
  'mantle', 'gnosis', 'ink', 'fraxtal', 'plasma', 'robinhood'];
const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

function Launch({ children = 'Launch app' }) {
  return <a className="site-button site-launch" href="/app">{children}<Arrow /></a>;
}

function Header({ showDemo, paused, toggleMotion }) {
  const [open, setOpen] = useState(false);
  const menu = useRef(null);
  const motionLabel = paused ? 'Play motion' : 'Pause motion';
  useEffect(() => {
    if (!open) return;
    const dismiss = event => { if (!event.target.closest('.site-header')) setOpen(false); };
    document.addEventListener('pointerdown', dismiss);
    return () => document.removeEventListener('pointerdown', dismiss);
  }, [open]);
  function closeMenu() {
    setOpen(false);
    menu.current?.focus();
  }
  return <header className="site-header site-width" onKeyDown={e => {
    if (open && e.key === 'Escape') closeMenu();
  }} onBlur={e => { if (!e.currentTarget.contains(e.relatedTarget)) setOpen(false); }}>
    <a href="#top" className="logo-sticker" aria-label="Swapper home" onClick={() => setOpen(false)}>SWAPPER</a>
    <div className="site-actions">
      <button type="button" className="site-round site-motion" onClick={toggleMotion} title={motionLabel} aria-label={motionLabel}>
        <Glyph d={paused ? 'M6 4v16l13-8Z' : 'M6 5h3v14H6ZM15 5h3v14h-3Z'} solid />
      </button>
      <Launch />
      <button className="site-round site-menu" aria-expanded={open} aria-controls="site-links" type="button"
        ref={menu} onClick={() => setOpen(!open)} aria-label={open ? 'Close menu' : 'Open menu'}>
        <Glyph d={open ? 'M5 5l14 14M19 5 5 19' : 'M3 6h18M3 12h18M3 18h18'} />
      </button>
    </div>
    <nav id="site-links" className={open ? 'is-open' : ''} aria-label="Website">
      <a href="#features" onClick={() => setOpen(false)}>Features</a>
      <button type="button" aria-haspopup="dialog" onClick={() => { if (open) closeMenu(); showDemo(); }}>How it works</button>
      <a href="#meet-swappy" onClick={() => setOpen(false)}>Meet Swappy</a>
      <a href="#faq" onClick={() => setOpen(false)}>FAQ</a>
    </nav>
  </header>;
}

function Hero({ showDemo, moving }) {
  return <section className="site-hero site-width" aria-labelledby="site-headline">
    <div className="site-intro">
      <h1 id="site-headline">
        <span>Swap
          <svg viewBox="0 0 124 84" className="site-arrows" fill="var(--cyan)" stroke="currentColor" strokeWidth="5"
            aria-hidden="true" strokeLinejoin="round">
            <path d="M11 24Q50 4 87 18L87 3 120 31 78 42 82 30Q49 18 11 24Z" />
            <path d="M113 60Q74 80 37 66L37 81 4 53 46 42 42 54Q75 66 113 60Z" />
          </svg>
        </span>{' '}
        <span className="site-pink">anything.</span>{' '}
        <span>Anywhere.
          <svg className="site-stroke" viewBox="0 0 386 25" aria-hidden="true">
            <path d="M3 17Q189-4 381 11Q293 9 151 23" pathLength="1" fill="none" stroke="var(--cyan)"
              strokeWidth="8" strokeLinejoin="round" strokeLinecap="round" />
          </svg>
        </span>
      </h1>
      <p>Swap crypto across {networks.length}&nbsp;networks. Ask&nbsp;Swappy about markets or practice trading with $10,000 in virtual cash.</p>
      <div className="site-choices">
        <Launch />
        <button type="button" className="site-button site-play" onClick={showDemo} aria-haspopup="dialog">
          <span><Glyph d="M7 4v16l13-8Z" solid size={17} /></span> Watch demo
        </button>
      </div>
    </div>
    <Arcade play={showDemo} moving={moving} />
  </section>;
}

// Reuse the first run's SVGs so gradient IDs stay unique when the strip loops.
function NetworkMark({ chain, repeat }) {
  const Icon = chain === 'hyperliquid' ? TokenHYPE : STATIC_NETWORKS[chain];
  const id = `site-mark-${chain}`;
  return <span className={`icon-badge site-${chain}`} aria-hidden="true">
    {repeat ? <svg viewBox="0 0 38 38"><use href={`#${id}`} /></svg> :
      <Icon id={id} variant="branded" size={38} />}
  </span>;
}

function NetworkStrip({ moving }) {
  return <div className="site-strip" data-ambient="" tabIndex={moving ? undefined : 0} role="region" aria-label="Supported networks">
    <div className="site-loop">
      {[0, 1].map(loop => <ul key={loop} aria-hidden={loop === 1}>
        {networks.map(chain => <li key={chain}>
          <Glyph d="M12 2v20M2 12h20M5 5l14 14M5 19 19 5" size={21} />
          <NetworkMark chain={chain} repeat={loop === 1} />
          {CHAIN_META[chain].name}
        </li>)}
      </ul>)}
    </div>
  </div>;
}

const prompts = [
  { text: 'Can I check your sources?', pose: 'ready', link: 'Open market research', href: '/research',
    reply: 'Yes. Each market report shows where the numbers came from, when I checked them and which sources were missing.' },
  { text: 'What if SOL drops 10%?', pose: 'think', link: 'Try other price moves', href: '/practice',
    reply: 'In our $100 practice swap, a $1 route cost leaves $99 in SOL. A 10% drop plus $0.50 in gas puts you down $11.40.' },
  { text: 'How do I track a strategy?', pose: 'ready', link: 'View the agent dashboard', href: '/agents',
    reply: 'Save a copy of its rules. From the first new price, you can compare how your copy does against buying once with the same virtual budget.' },
];

function Swappy() {
  const [example, choose] = useState(null);
  return <section className="site-swappy" id="meet-swappy" aria-labelledby="meet-title">
    <div className="site-width site-duo">
      <div className="site-friend" data-reveal data-ambient="">
        <svg viewBox="0 0 500 430" aria-hidden="true">
          <path d="M92 379 25 362 77 307 7 267 65 223 10 145 101 148 81 61 171 94 197 7 257 71 332 11 343 94 444 55 415 145 490 150 435 220 493 286 416 301 452 384 348 351 302 424 243 367 161 412 162 351Z"
            fill="var(--yellow)" stroke="currentColor" strokeWidth="5" strokeLinejoin="round" />
        </svg>
        <img loading="lazy" width="714" height="594" alt="" src={`/swappy${example?.pose ?? 'hello'}.png`} />
        <span className="site-speech">Ask me!</span>
      </div>
      <div data-reveal>
        <h2 className="site-title" id="meet-title">Meet <em className="site-pink">Swappy.</em></h2>
        <p>Ask for a market report, try a practice trade or draft a swap. Swappy can explain the next step, but only you can approve a payment.</p>
        <div className="site-prompts" role="group" aria-label="Sample questions for Swappy">
          {prompts.map(prompt => <button type="button" key={prompt.text}
            hidden={example && example !== prompt} aria-expanded={example === prompt} aria-controls="site-reply"
            onClick={() => choose(example ? null : prompt)}>
            {prompt.text}<Glyph d={example ? 'M5 5l14 14M19 5 5 19' : 'M3 12h18m-7-7 7 7-7 7'} />
          </button>)}
          <div id="site-reply" aria-live="polite">
            {example && <div className="site-answer">{example.reply}
              <a className="site-link" href={example.href}>{example.link}<Arrow /></a>
            </div>}
          </div>
        </div>
        <a href="/swappy" className="site-button site-launch">Ask Swappy <Arrow /></a>
      </div>
    </div>
  </section>;
}

const questions = [
  ['Do I need a wallet to get started?', <>No. Compare quotes, explore markets and try a <a href="/welcome">practice swap</a> without signing in.
    For an actual deposit, use your own wallet or set up an embedded wallet with Privy.</>],
  ['What does a swap cost?', <>Swapper adds no swap fee. Network fees and route costs still apply. Review the estimate before you create an order.
    Prices can change before the swap completes.</>],
  ['Which networks can I use?', <>{networks.map(chain => CHAIN_META[chain].name).join(', ')}.
    Available routes depend on the pair and amount. Always check the receiving network.</>],
  ['Can Autopilot trade my money?', <>No. Autopilot uses a separate virtual balance and pauses when you leave its screen.
    Live perpetual trading is locked in this preview. Paper results do not predict real returns.</>],
  ['Can I use Swapper on my phone?', <>Yes. Open the web app in your mobile browser. In Safari on iPhone, tap Share, then Add to Home Screen.
    In Chrome on Android, open the browser menu and choose Install app or Add to Home screen. The native apps are still in testing.</>],
  ['Where can I find a pending swap?', <>Open <a href="/activity">Activity</a> in the browser or app where you started.
    If the order is missing, use Recover a swap with your order ID or deposit transaction. Never send a second deposit.</>],
];

function Questions() {
  return <section className="site-width site-faq" id="faq" aria-labelledby="faq-title">
    <div data-reveal>
      <h2 className="site-title" id="faq-title">FAQs<span>.</span></h2>
      <a className="site-link" href="/help">Help &amp; support <Arrow /></a>
    </div>
    <div className="site-questions" data-reveal>
      {questions.map(([question, answer]) => <details name="site-question" key={question}>
        <summary>{question}<Glyph d="M4 12h16M12 4v16" /></summary>
        <p>{answer}</p>
      </details>)}
    </div>
  </section>;
}

function Footer() {
  return <footer className="site-footer">
    <div className="site-width">
      <div className="site-last" data-reveal>
        <h2 className="site-title">Your move<span>.</span></h2>
        <div className="site-choices"><Launch /><InstallApp /></div>
      </div>
      <div className="site-bottom">
        <a href="#top" className="logo-sticker">SWAPPER</a>
        <span>Swaps routed by <a href="https://www.rift.trade/" rel="noreferrer">Rift</a></span>
        <a href="/activity">Track a swap</a>
        <a href="/help">Help &amp; support</a>
        <a className="site-round" href="#top" aria-label="Back to top"><Glyph d="M12 21V3M4 11l8-8 8 8" /></a>
      </div>
    </div>
  </footer>;
}

export default function Site() {
  const [demo, setDemo] = useState(false);
  const [paused, setPaused] = useState(false);
  const [reduced, setReduced] = useState(reducedMotion.matches);
  const moving = !paused && !reduced;
  const showDemo = () => setDemo(true);

  useEffect(() => {
    const update = () => setReduced(reducedMotion.matches);
    reducedMotion.addEventListener('change', update);
    // The fragment can arrive before the lazy page has mounted.
    document.getElementById(window.location.hash.slice(1))?.scrollIntoView();
    return () => reducedMotion.removeEventListener('change', update);
  }, []);

  useEffect(() => {
    if (!moving || !window.IntersectionObserver) return;
    const observer = new IntersectionObserver(entries => {
      for (const entry of entries) {
        const ambient = entry.target.hasAttribute('data-ambient');
        if (ambient) entry.target.classList.toggle('offscreen', !entry.isIntersecting);
        if (!entry.isIntersecting) continue;
        if (entry.target.hasAttribute('data-reveal')) entry.target.classList.add('in-view');
        if (!ambient) observer.unobserve(entry.target);
      }
    });
    document.querySelectorAll('[data-ambient], [data-reveal]:not(.in-view)').forEach(node => observer.observe(node));
    return () => observer.disconnect();
  }, [moving]);

  return <div id="top" className="site" data-paused={!moving} data-demo={demo}>
    <a className="site-skip" href="#features">Skip to features</a>
    <div className="site-sky">
      <Header showDemo={showDemo} paused={paused} toggleMotion={() => setPaused(value => !value)} />
      <Hero showDemo={showDemo} moving={moving} />
    </div>
    <NetworkStrip moving={moving} />
    <main>
      <Modes />
      <Swappy />
      <Questions />
    </main>
    <Footer />
    {demo && <SwapDemo close={() => setDemo(false)} moving={moving} />}
  </div>;
}
