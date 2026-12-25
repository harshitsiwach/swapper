import React, { useLayoutEffect, useRef, useState } from 'react';
import { TokenBadge } from '../Icon.jsx';
import './tour.css';

export function Glyph({ d, size = 22, solid = false }) {
  return <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true"
    fill={solid ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth={solid ? 1.5 : 2.5}
    strokeLinecap="round" strokeLinejoin="round"><path d={d} /></svg>;
}

export function Arrow() {
  return <Glyph d="M5 19 19 5M5 5h14v14" />;
}

function Ticket() {
  return <div className="site-ticket">
    <div className="site-ticket-title">Swap <span>Example</span></div>
    {[['ETH', 'Ethereum', '0.1'], ['USDC', 'Base', '150']].map(([ticker, network, amount], i) =>
      <div key={ticker} className="site-ticket-line">
        <span className="site-label">{i ? 'Est. receive' : 'You send'}</span>
        <div><TokenBadge asset={{ ticker }} size={42} /><b>{ticker}<small>{network}</small></b><strong>{amount}</strong></div>
      </div>)}
    <div className="site-ticket-bottom"><span>Ethereum</span><i /><Glyph d="M3 12h18m-6-6 6 6-6 6" /><span>Base</span></div>
  </div>;
}

const modes = [
  { title: 'Cross-chain swaps', icon: 'M3 8h18l-5-5M21 16H3l5 5', colour: 'yellow',
    description: 'Pick two tokens, compare routes and review your estimate. Pay once from your wallet, then follow delivery in Activity.',
    link: 'Compare routes', href: '/swap' },
  { title: 'Strategy Market', icon: 'M9 3h12v12H9ZM5 9H3v12h12v-2', colour: 'pink',
    description: 'See how a rule performed on past prices. Copy the settings and compare new results with buying once, including fees and drawdown.',
    link: 'Explore strategies', href: '/strategies' },
  { title: 'Paper Perps', icon: 'M7 3v4m-3 0h6v9H4ZM7 16v4M17 4v6m-3 0h6v7h-6ZM17 17v4', colour: 'lime',
    description: 'Go long or short on Hyperliquid prices with $10,000 in virtual cash. See how leverage, funding and liquidation affect a position.',
    link: 'Try paper trading', href: '/perps' },
  { title: 'Swappy Autopilot', icon: 'M14 2 4 14h7l-1 8 10-12h-7Z', colour: 'cyan',
    description: 'Set rules for a paper run and inspect each decision. Swappy watches while Autopilot is open and pauses when you leave. No wallet access.',
    link: 'Build a paper run', href: '/autopilot' },
];

function PaperChart({ perps }) {
  return <div className="site-ticket">
    <div className="site-ticket-title">{perps ? 'BTC-PERP' : 'SOL / USD'}<span>Example</span></div>
    <b>{perps ? 'Paper Perps' : 'Dip and rebound'}</b>
    <svg className="site-chart" viewBox="0 0 300 116" fill="none" stroke="currentColor">
      <path strokeDasharray="5 4" d="M0 57H300" />
      {perps ? [36, 47, 33, 28, 59, 63, 80, 54, 29, 44, 58, 44, 50, 26, 30, 44, 36, 24].map((y, i, points) =>
        <g key={i} transform={`translate(${14 + i * 16} ${y})`} strokeWidth="1.5">
          <g className="site-candle" style={{ '--i': i }}>
            <path d="M0-14V22" /><rect x="-5" y="-6" width="10" height="19" fill={points[i - 1] < y ? 'var(--pink)' : 'var(--lime)'} />
          </g>
        </g>) :
        <path className="site-trace" pathLength="1" strokeWidth="4" strokeLinejoin="round"
          d="M0 67 18 45 34 53 65 23 77 61 88 49 116 95 137 82 148 90 166 37 187 54 201 31 214 39 229 20 253 46 266 19 282 25 300 14" />}
    </svg>
    <div className="site-ticket-bottom"><span>{perps ? 'Virtual cash' : 'Virtual budget'}</span><strong>{perps ? '$10,000' : '$100'}</strong></div>
  </div>;
}

function Pilot() {
  return <div className="site-ticket">
    <div className="site-ticket-title">Autopilot<span>Paper</span></div>
    <div className="site-rule">
      <img src="/swappythink.png" alt="" width="96" height="80" loading="lazy" />
      <b>Watch SOL. Buy a 5% dip. Stop if I lose $10.</b>
    </div>
    <div className="site-ticket-bottom"><span>Example budget</span><strong>$100</strong></div>
    <div className="site-ticket-bottom"><span>Paper run</span><b>Paused</b></div>
  </div>;
}

export function Modes() {
  const [selected, select] = useState(0);
  return <section id="features" className="site-width site-features" aria-labelledby="features-title">
    <h2 className="site-title" id="features-title" data-reveal>Pick your <em className="site-pink">mode.</em></h2>
    <div className="site-duo">
      <div className="site-modes" data-reveal>
        {modes.map(({ title, icon, colour, description, href, link }, i) => {
          const active = selected === i;
          return <div key={title} className="site-mode" style={{ '--spot': `var(--${colour})` }}>
            <h3>
              <button type="button" onClick={() => select(i)} aria-expanded={active} aria-disabled={active}
                aria-controls={`site-mode-${i}`}>
                <i><Glyph d={icon} size={26} /></i>{title}<Glyph d={active ? 'M5 9l7 7 7-7' : 'M4 12h16M12 4v16'} />
              </button>
            </h3>
            <div id={`site-mode-${i}`} hidden={!active}>
              <p>{description}</p>
              <a className="site-link" href={href}>{link} <Arrow /></a>
            </div>
          </div>;
        })}
      </div>
      <div className="site-preview" aria-hidden="true" data-reveal style={{ '--spot': `var(--${modes[selected].colour})` }}>
        <div className="site-preview-art" key={selected}>
          {selected === 0 ? <Ticket /> : selected === 3 ? <Pilot /> : <PaperChart perps={selected === 2} />}
        </div>
      </div>
    </div>
  </section>;
}

function Pair() {
  return <div className="tour-pair">
    <div><TokenBadge asset={{ ticker: 'ETH' }} size={88} />ETH<small>Ethereum</small></div>
    <Glyph d="M3 12h18m-7-7 7 7-7 7" size={42} />
    <div><TokenBadge asset={{ ticker: 'USDC' }} size={88} />USDC<small>Base</small></div>
  </div>;
}

function Wallet() {
  return <svg className="tour-wallet" viewBox="0 0 280 220" stroke="currentColor" strokeWidth="5" strokeLinejoin="round">
    <path fill="var(--cyan)" d="M30 76Q30 55 53 55H215Q227 55 227 68V180H30Z" />
    <g className="tour-bill">
      <path fill="var(--lime)" d="M49 79 174 7 211 78 73 143Z" />
      <path fill="none" strokeWidth="3" d="M64 83 169 22 197 74 79 131Z" />
    </g>
    <path fill="var(--pink)" d="M30 74Q30 90 51 90H213Q232 90 232 109V180Q232 198 213 198H49Q30 198 30 180Z" />
    <path fill="none" strokeWidth="3" strokeDasharray="7 5" d="M42 101H213V185H42Z" />
    <rect x="154" y="121" width="87" height="43" rx="18" fill="var(--yellow)" />
    <circle cx="179" cy="142" r="7" fill="currentColor" />
    <g transform="translate(225 72)">
      <g className="tour-check">
        <circle r="44" fill="var(--card)" /><circle r="36" stroke="none" fill="var(--lime)" />
        <path d="m-18 0 13 14 25-28" strokeWidth="8" strokeLinecap="round" fill="none" />
      </g>
    </g>
  </svg>;
}

function Delivery() {
  return <div className="tour-delivery">
    <img src="/swappyready.png" alt="" width="214" height="178" />
    <div>{['Deposit', 'Funded', 'Swapping', 'Delivered'].map((stage, i) =>
      <b key={stage} style={{ '--i': i }}><Glyph d="M4 13l5 5 11-12" />{stage}</b>)}</div>
  </div>;
}

const scenes = [
  [Pair, 'Choose both networks.', 'Send ETH from Ethereum and receive USDC on Base. Check that your receiving wallet supports Base.'],
  [Ticket, 'Compare the routes.', 'Check the estimated amount, fees and recipient. A quote is not a payment. The final amount can change.'],
  [Wallet, 'Pay once, in your wallet.', 'Creating an order gives you a deposit address. Check the address, token, network and amount before you approve.'],
  [Delivery, 'Follow your swap.', 'Track the deposit through to delivery in Activity. If it takes longer than expected, check the order. Never send twice.'],
];

export function SwapDemo({ close, moving }) {
  const dialog = useRef(null);
  const [index, select] = useState(0);
  const [playback, setPlayback] = useState(moving ? 'playing' : 'manual');
  const playing = moving && playback === 'playing';
  const [Scene, heading, description] = scenes[index];

  useLayoutEffect(() => {
    const node = dialog.current;
    node.showModal();
    return () => node.close();
  }, []);

  function seek(i) {
    if (i < 0 || i >= scenes.length) return;
    select(i);
    setPlayback('manual');
  }

  function toggle() {
    if (playback === 'ended') select(0);
    setPlayback(playing ? 'paused' : 'playing');
  }

  function advance() {
    if (index < scenes.length - 1) select(index + 1);
    else setPlayback('ended');
  }

  return <dialog className="tour" ref={dialog} aria-label="How a swap works" onCancel={close}
    onKeyDown={e => {
      if (e.key === 'ArrowRight') seek(index + 1);
      if (e.key === 'ArrowLeft') seek(index - 1);
    }}>
    <div className="tour-head"><b>Swap demo</b><span>Sample prices only</span>
      <button className="site-round" type="button" onClick={close} aria-label="Close demo"><Glyph d="M5 5l14 14M19 5 5 19" /></button>
    </div>
    <div className="tour-stage" key={index} data-frame={index} data-playback={moving ? playback : 'manual'} aria-hidden="true">
      <Scene />
      {moving && playback !== 'manual' && <i className="tour-elapsed" onAnimationEnd={advance} />}
    </div>
    <div className="tour-caption" aria-live={playing ? 'off' : 'polite'}>
      <h2>{heading}</h2>
      <p>{description}</p>
    </div>
    <div className="tour-bar">
      {moving && <button className="site-round" type="button" onClick={toggle}
        aria-label={playback === 'ended' ? 'Replay demo' : playing ? 'Pause demo' : 'Play demo'}>
        <Glyph d={playback === 'ended' ? 'M3 4v6h6M3 10a9 9 0 1 1 1 7' : playing ? 'M6 5h3v14H6ZM15 5h3v14h-3Z' : 'M7 4v16l13-8Z'} solid={playback !== 'ended'} />
      </button>}
      <button className="site-round" type="button" onClick={() => seek(index - 1)} disabled={!index} aria-label="Previous step">
        <Glyph d="M15 5l-7 7 7 7" />
      </button>
      <span>{index + 1} / {scenes.length}</span>
      <button className="site-round" type="button" onClick={() => seek(index + 1)} disabled={index === scenes.length - 1} aria-label="Next step">
        <Glyph d="M9 5l7 7-7 7" />
      </button>
      <a className="site-link" href="/welcome">Try a practice swap <Arrow /></a>
    </div>
  </dialog>;
}
