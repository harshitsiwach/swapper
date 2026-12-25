import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { STORAGE_KEYS, writeJSON } from '../../lib/store.js';
import { NetworkBadge, TokenBadge } from '../Icon.jsx';
import sky from './sky.svg';
import pad from './launchpad.svg';
import './guide.css';

const previewPath = () => /^\/welcome\/?$/.test(window.location.pathname);

function firstVisit() {
  const { pathname, search, hash } = window.location;
  if (hash || search) return false;
  if (previewPath()) return true;
  if (pathname !== '/' && pathname !== '/index.html') return false;
  // Previous builds have no guide flag. Don't cover a saved session, order
  // or recovery warning, even when storage is unreadable.
  try { return !Object.keys(window.localStorage).some(key => key.startsWith('swapper-')); }
  catch { return false; }
}

// Don't mount the quoting, polling or wallet hooks until the first visit ends.
export function FirstVisit({ children }) {
  const [show, setShow] = useState(firstVisit);
  useEffect(() => {
    if (!show) return;
    const follow = () => setShow(false);
    window.addEventListener('hashchange', follow);
    return () => window.removeEventListener('hashchange', follow);
  }, [show]);

  if (!show) return children;
  return <SwapGuide finish={() => {
    writeJSON(STORAGE_KEYS.guide, true);
    if (previewPath()) window.history.replaceState(window.history.state, '', '/');
    setShow(false);
  }} />;
}

export function ReplayIntro({ disabled }) {
  const [open, setOpen] = useState(false);
  const dialog = useRef(null);
  const trigger = useRef(null);
  useLayoutEffect(() => {
    if (!open) return;
    const node = dialog.current;
    node.showModal();
    return () => {
      node.close();
      trigger.current?.focus({ preventScroll: true });
    };
  }, [open]);
  return <>
    <button type="button" className="replay-intro" ref={trigger} aria-haspopup="dialog" disabled={disabled}
      onClick={() => setOpen(true)}>Replay intro</button>
    {open && <dialog ref={dialog} className="intro-dialog" aria-label="Swap tutorial"
      onCancel={() => setOpen(false)}>
      <SwapGuide replay finish={() => setOpen(false)} />
    </dialog>}
  </>;
}

function Glyph({ d, size = 22 }) {
  return <svg aria-hidden="true" width={size} height={size} viewBox="0 0 24 24" fill="none"
    stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round"><path d={d} /></svg>;
}

const arrow = 'M3 12h18m-8-8 8 8-8 8';
const check = 'm4 12 5 5L20 6';

function Landing() {
  const [take, setTake] = useState(0);
  return <div className="sg-scene">
    <img className="sg-sky" src={sky} alt="" />
    <div className="sg-stage" aria-hidden="true" key={take}>
      <img className="sg-pad" src={pad} alt="" />
      {['ETH', 'BTC', 'SOL', 'USDC'].map(ticker =>
        <span className={`sg-token sg-${ticker}`} key={ticker}>
          <TokenBadge asset={{ ticker }} size="100%" />
        </span>)}
      <div className="sg-swappy">
        <img src="/swappyready.png" width="714" height="594" fetchPriority="high" alt="" />
        <img className="sg-surprise" src="/swappythink.png" width="714" height="594" alt="" />
      </div>
    </div>
    <button className="sg-restart" type="button" aria-label="Replay landing animation" onClick={() => setTake(t => t + 1)}>
      <Glyph d="M3 4v6h6M3.5 10a9 9 0 1 1 .7 6" />
    </button>
  </div>;
}

function Welcome({ start }) {
  return <>
    <Landing />
    <div className="sg-copy">
      <h1><span>Hi, I'm<Glyph d="M3 13 6 4M10 16l9-9m-6 15 9-2" /></span> <em>Swappy!</em></h1>
      <p>I'll show you how to swap tokens across networks in three quick steps.</p>
      <button className="sg-action" type="button" onClick={start}>
        Try a practice swap <Glyph d={arrow} size={26} />
      </button>
      <span className="sg-safe"><Glyph d="m12 2 8 3v6q0 7-8 11-8-4-8-11V5ZM8.5 11.5l2.5 2.6 5-5.2" size={19} />
        No wallet or real money needed.</span>
    </div>
  </>;
}

// The fixed ETH / USDC pairs match the native tutorial, not a market feed.
const samples = [['0.01', '15'], ['0.05', '75'], ['0.1', '150']];
const titles = ['Try a quote', 'Check the network', 'Send only once'];
const tips = [
  ['Review the order', 'Check the route, fees and recipient. Creating an order gives you a deposit address. It does not move funds.'],
  ['Approve in your wallet', 'Check the token, network, amount and deposit address before you send. Deposits are irreversible.'],
  ['Track it in Activity', 'If a transfer is pending, check your wallet and order status. Never pay twice.'],
];

function SampleQuote({ sample, choose }) {
  const [eth, usdc] = samples[sample];
  return <>
    <p>Choose an amount of ETH. See how much USDC you would receive on Base.</p>
    <div className="sg-ticket panel">
      <div className="sg-value">
        <TokenBadge asset={{ ticker: 'ETH' }} size={48} />
        <div>You send on Ethereum<strong>{eth} ETH</strong></div>
      </div>
      <div className="sg-amounts" role="group" aria-label="Sample amount in ETH">
        {samples.map(([amount], index) =>
          <button type="button" key={amount} aria-label={`${amount} ETH`} aria-pressed={sample === index}
            onClick={() => choose(index)}>{sample === index && <Glyph d={check} size={16} />}{amount}</button>)}
      </div>
      <div className="sg-value sg-estimate">
        <TokenBadge asset={{ ticker: 'USDC' }} size={48} />
        <div role="status">Estimated on Base<strong>{usdc} USDC</strong></div>
        <span><Glyph d="M12 3v18m-8-8 8 8 8-8" /></span>
      </div>
    </div>
    <p className="sg-tip">Sample prices only. Live quotes expire and the final amount can change.</p>
  </>;
}

function NetworkCheck({ sample, network, choose }) {
  return <>
    <p>You want <b>{samples[sample][1]} USDC on Base</b>. Which network should your receiving wallet support?</p>
    <div className="sg-options" role="group" aria-label="Receiving network">
      {['Ethereum', 'Base'].map(name => <button type="button" key={name} className="panel"
        aria-pressed={network === name} onClick={() => choose(name)}>
        <NetworkBadge chain={name.toLowerCase()} size={40} />{name}
        {network === name ? <Glyph d={name === 'Base' ? check : 'M5 5l14 14M5 19 19 5'} /> : <span />}
      </button>)}
    </div>
    <p className="sg-tip" role="status">{network === 'Base' ? 'Correct! Receive USDC on Base. An optional refund goes back to the sending network, Ethereum.' :
      network === 'Ethereum' ? 'Ethereum is where the ETH starts. Try the network where the USDC should arrive.' :
        'A token can exist on more than one network. Check both network names.'}</p>
  </>;
}

function SwapGuide({ replay = false, finish }) {
  const Frame = replay ? 'section' : 'main';
  const [step, setStep] = useState(0);
  const [sample, setSample] = useState(1);
  const [network, setNetwork] = useState('');
  const guide = useRef(null);
  useEffect(() => {
    const node = guide.current;
    node.focus({ preventScroll: true });
    (node.closest('dialog') ?? window).scrollTo(0, 0);
  }, [step]);

  return <Frame className={`swap-guide ${step ? 'sg-lesson' : 'sg-welcome'}`} aria-label={step ?
    `Practice step ${step} of 3: ${titles[step - 1]}` : 'Welcome to Swapper'} tabIndex={-1} ref={guide}
    onKeyDown={event => { if (!replay && event.key === 'Escape') finish(); }}>
    <header className="sg-header">
      {!step ? <span className="logo-sticker">SWAPPER</span> : <>
        <button type="button" aria-label="Back" onClick={() => setStep(step - 1)}><Glyph d="M21 12H3m8-8-8 8 8 8" /></button>
        <div className="sg-progress">Practice {step}/3
          <span>{titles.map((name, i) => <i key={name} className={i < step ? 'filled' : ''} />)}</span>
        </div>
      </>}
      <button type="button" className="sg-exit" onClick={finish}>
        {replay ? 'Close' : step ? 'Skip' : 'Skip intro'}
        <Glyph d={replay ? 'M5 5l14 14M5 19 19 5' : 'm5 6 6 6-6 6m9-12 6 6-6 6'} size={18} />
      </button>
    </header>
    {!step ? <Welcome start={() => setStep(1)} /> :
      <section key={step}>
        <div className="sg-heading">
          <h1>{titles[step - 1]}</h1>
          <img src={step === 3 || (step === 2 && network === 'Base') ? '/swappyready.png' :
            step === 2 ? '/swappythink.png' : '/swappyhello.png'} width="88" height="73" alt="" />
        </div>
        {step === 1 ? <SampleQuote sample={sample} choose={setSample} /> :
          step === 2 ? <NetworkCheck sample={sample} network={network} choose={setNetwork} /> : <>
            <p>No money moved. For a real swap, remember these three checks.</p>
            <ol className="sg-tips panel">{tips.map(([title, text]) => <li key={title}><strong>{title}</strong>{text}</li>)}</ol>
          </>}
        <button className="sg-action" type="button" disabled={step === 2 && network !== 'Base'}
          onClick={step === 3 ? finish : () => setStep(step + 1)}>
          {step === 1 ? 'Check the network' : step === 2 ? 'Continue' : replay ? 'Done' : 'Explore live quotes'}
          <Glyph d={step === 3 && replay ? check : arrow} />
        </button>
      </section>}
  </Frame>;
}
