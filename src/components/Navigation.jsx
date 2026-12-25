import React from 'react';
import { InstallApp } from './InstallApp.jsx';
import { Achievements, XpHud } from './XpHud.jsx';

const tabs = [
  ['swap', 'Swap', 'M3 7h17l-4-4m5 14H4l4 4M20 7l-4 4M4 17l4-4'],
  ['perps', 'Perps', 'M7 3v5m0 8v5M4 8h6v8H4zM17 2v3m0 8v6m-3-14h6v8h-6z'],
  ['activity', 'Activity', 'M3 10a9 9 0 1 1 2 8M3 4v6h6m3-3v6l3 2'],
  ['portfolio', 'Portfolio', 'M10 3a9 9 0 1 0 11 11H10V3Zm4 0v7h7a9 9 0 0 0-7-7Z'],
  ['boards', 'Markets', 'M3 3v18h18M6 15l5-6 4 3 6-8m-5 0h5v5'],
  ['alerts', 'Alerts', 'M5 10a7 7 0 0 1 14 0c0 4 2 5 2 7H3c0-2 2-3 2-7Zm5 10a3 3 0 0 0 4 0'],
];

export function Navigation({ route, swappyLink, showSwappy, active, busy, alertCount, onSwap }) {
  const current = route === '#autopilot' ? '#perps' : showSwappy || route === '#activity' || route === '#perps' ? route : '#swap';
  function follow(event) {
    if (busy) event.preventDefault();
    else if (event.currentTarget.hash === current && route !== '#autopilot') {
      event.preventDefault();
      if (current === '#swap') onSwap();
      window.scrollTo(0, 0);
    }
  }
  return <header className="topbar">
    <a href="#swap" className="logo-sticker" onClick={follow} aria-label="Swapper home" aria-disabled={busy}>SWAPPER</a>
    <nav className="main-tabs" aria-label="Main">
      {tabs.map(([id, text, path]) => <a key={id} href={`#${id}`} onClick={follow} aria-disabled={busy}
        aria-current={current === `#${id}` ? 'page' : undefined}>
        <svg width="20" height="20" viewBox="0 0 24 24" stroke="currentColor" fill="none" strokeWidth="2.2"
          strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={path} /></svg>
        {text}
        {id === 'activity' && active && <span className="tab-dot" role="img" aria-label="Active swap" />}
        {id === 'alerts' && !!alertCount && <span className="tab-dot" role="img" aria-label="Target reached" />}
      </a>)}
    </nav>
    <div className="header-actions">
      <a className="swappy-link" ref={swappyLink} href={showSwappy ? '#swap' : '#swappy'} onClick={follow} aria-disabled={busy}>
        {!showSwappy && <img alt="" width="48" height="40" src="/swappyhello.png" />}
        {showSwappy ? <>&larr; Back to swap</> : <>Ask Swappy <span aria-hidden="true">&#8599;</span></>}
      </a>
      <InstallApp disabled={busy} />
    </div>
  </header>;
}

export function FirstSwap() {
  return <aside className="start-guide panel" aria-label="Getting started">
    <div className="guide-hero">
      <h2>Swap<br /><em>anything.</em><br />Anywhere.</h2>
      <img src="/swappyhello.png" width="168" height="140" alt="" />
    </div>
    <div className="hazard-stripes" aria-hidden="true" />
    <ol>
      <li>Choose two tokens and check the networks.</li>
      <li>Check the route, fees and recipient. Creating an order moves no funds.</li>
      <li>Confirm one deposit in your wallet, then track delivery in Activity.</li>
    </ol>
    <a className="btn-brutal" href="#practice">Try a practice swap <span aria-hidden="true">&rarr;</span></a>
    <span className="guide-note">No wallet. No real funds.</span>
  </aside>;
}

export function Progress({ xp, stats }) {
  return <section className="progress-panel panel" aria-label="Swap progress">
    <XpHud xp={xp} stats={stats} />
    <details>
      <summary>Achievements</summary>
      <Achievements stats={stats} />
    </details>
  </section>;
}
