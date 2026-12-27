import React, { useLayoutEffect, useRef, useState } from 'react';
import { launches } from '../../lib/intelligence.js';
import './launchReplay.css';

function Reserve({ label, reading }) {
  return <div>
    <div className="sw-row"><span>{label}</span><b>{reading?.value ?? 'Hidden'}</b></div>
    <div className="sw-depth" aria-hidden="true">
      {reading && <i style={{ width: `${reading.width}%` }} />}
    </div>
  </div>;
}

export function LaunchReplay() {
  const [index, setIndex] = useState(0);
  const [guess, setGuess] = useState(null);
  const heading = useRef(null);
  const counter = useRef(null);
  const disclaimer = useRef(null);
  useLayoutEffect(() => {
    if (guess !== null) disclaimer.current?.scrollIntoView({ block: 'nearest' });
  }, [guess]);
  const row = launches[index];
  if (!row) return <div className="sw-block">
    <h2>Launch replay</h2><p role="alert">The historical sample is unavailable. Try <a href="#practice">Practice</a> instead.</p>
  </div>;
  const revealed = guess !== null;
  const last = index === launches.length - 1;
  function next() {
    setGuess(null);
    setIndex(last ? 0 : index + 1);
    heading.current.focus({ preventScroll: true });
    counter.current.scrollIntoView({ block: 'nearest' });
  }
  return <section className="sw-block sw-replay">
    <div className="sw-row" ref={counter}>
      <span className="sticker sticker-yellow">SWAPPY INTELLIGENCE</span>
      <small id="sw-replay-case">Case {index + 1} / {launches.length}</small>
    </div>
    <div className="sw-story">
      <h2 tabIndex={-1} ref={heading} aria-describedby="sw-replay-case">Launch replay</h2>
      <small>Pump.fun &middot; {row.date} &middot; Historical</small>
    </div>
    <div className="sw-replay-data">
      <div className="sw-row">
        <h3>First minute</h3>
        <span>Buys: {row.buys} &middot; Sells: {row.sells}</span>
      </div>
      <Reserve label="Peak reserve" reading={row.peak} />
      <Reserve label="At 60 seconds" reading={row.reserve} />
      <Reserve label="Next 15 min low" reading={revealed ? row.low : null} />
      <small>The largest buy made up {row.largest}% of buy volume. Last trade: {row.idle}s before the cutoff.</small>
    </div>
    <h3>Did SOL reserves fall by half in the next 15 minutes?</h3>
    <div className="sw-replay-choices" role="group" aria-label="Your guess">
      {[true, false].map(yes => <button type="button" key={String(yes)} aria-pressed={guess === yes}
        aria-disabled={revealed} onClick={() => { if (!revealed) setGuess(yes); }}>
        {yes ? 'Yes, by 50% or more' : 'No, stayed above half'}
      </button>)}
    </div>
    <div aria-live="polite" aria-atomic="true">
      {!revealed ? <p>Start from the amount at 60 seconds, not the peak. Make your call to see the recorded low and Swappy&rsquo;s estimate.</p> :
        <div className="sw-replay-answer">
          <div>
            <strong>{guess === row.halved ? 'You called it.' : 'Not this time.'}</strong>
            <p>{row.halved ? 'Reserves reached half or less.' : 'No recorded trade reached half.'} The low was {row.low.value}.</p>
          </div>
          <div><b>{row.estimate}%</b><small>Estimated chance of a drop of at least 50%</small></div>
        </div>}
    </div>
    {revealed && <button type="button" className="sw-primary" onClick={next}>{last ? 'Start over' : 'Next launch'} &rarr;</button>}
    <small ref={disclaimer}>Historical exercise only. Reserves are not a sell quote, a price forecast or a safety check.</small>
    <details>
      <summary>How Swappy scored this</summary>
      <p>Reserves are the SOL held by a token&rsquo;s bonding curve. Swappy uses only the first minute: reserves, the drop from peak, buy and sell counts, the largest buy&rsquo;s share and time since the last trade.</p>
      <p>About 80% of 10,687 training cases reached half or less. Swappy estimated at least a 50% chance for all 7,264 later test cases, including 1,606 where the drop never appeared.</p>
      <p>These ten cases come from a later day. We excluded known feed gaps and launches without another observed trade. Quiet launches can be risky too.</p>
      <small>Aggregated and anonymized from the <a href="https://huggingface.co/datasets/Slinky21/Pumpfun_v2_dataset"
        target="_blank" rel="noreferrer">Slink21 Pumpfun Solana Dataset (2026)</a> &middot; <a href="https://creativecommons.org/licenses/by/4.0/"
          target="_blank" rel="noreferrer">CC BY 4.0</a> &middot; <a href="/swappy_notices.txt" target="_blank" rel="noreferrer">Model licenses</a></small>
    </details>
  </section>;
}
