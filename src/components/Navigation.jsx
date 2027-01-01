import React, { useState } from 'react';
import { haptic } from '../lib/haptics.js';
import { isPerpsRoute } from '../lib/routes.js';
import { Appearance, Wordmark } from './Appearance.jsx';
import { Sheet } from './Sheet.jsx';
import { Achievements, XpHud } from './XpHud.jsx';
import { ReplayIntro } from './guide/SwapGuide.jsx';

const bell = 'M5 10a7 7 0 0 1 14 0c0 4 2 5 2 7H3c0-2 2-3 2-7Zm5 10a3 3 0 0 0 4 0';
const tabs = [
  ['swap', 'Swap', 'M3 7h17l-4-4m5 14H4l4 4M20 7l-4 4M4 17l4-4'],
  ['perps', 'Perps', 'M7 3v5m0 8v5M4 8h6v8H4zM17 2v3m0 8v6m-3-14h6v8h-6z'],
  ['portfolio', 'Portfolio', 'M10 3a9 9 0 1 0 11 11H10V3Zm4 0v7h7a9 9 0 0 0-7-7Z'],
  ['predictions', 'Predictions', 'M3 19v-6m6 6V5m6 14v-8m6 8V2M2 22h20'],
  ['boards', 'Markets', 'M3 3v18h18M6 15l5-6 4 3 6-8m-5 0h5v5'],
  ['alerts', 'Alerts', bell],
];

function Glyph({ d }) {
  return <svg width="20" height="20" viewBox="0 0 24 24" stroke="currentColor" fill="none" strokeWidth="2"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={d} /></svg>;
}

function TradingSettings({ mode, busy }) {
  const [confirm, setConfirm] = useState(false);
  function select(value) {
    const saved = mode.save(value);
    haptic(saved ? 'press' : 'error');
    setConfirm(false);
  }
  return <div className="mode-settings">
    <strong>Trading mode</strong>
    <div role="group" aria-label="Trading mode">
      <button disabled={busy} aria-pressed={!mode.live} onClick={() => select('paper')}>Paper</button>
      <button disabled={busy} aria-pressed={mode.live} onClick={() => { haptic(); setConfirm(!mode.live); }}>Live</button>
    </div>
    {confirm && !mode.live ? <>
      <p>Live uses real funds. Swaps and mainnet Perps need separate approvals. Prediction and token trades finish on Polymarket and Jupiter. This setting persists in this browser.</p>
      <button className="btn-brutal" disabled={busy} onClick={() => select('live')}>Enable Live trading</button>
    </> : <p>{mode.live ? 'Real funds. Switching back to Paper does not close any positions or cancel orders.' :
      'Virtual trades and swap estimates. No orders or deposits.'}</p>}
    {mode.error && <p role="alert">{mode.error}</p>}
  </div>;
}

function Profile({ busy, wallet, xp, stats, alertCount, active, mode }) {
  const [open, setOpen] = useState(false);
  const close = () => setOpen(false);
  const status = wallet.connecting ? 'Connecting' : wallet.address ? 'Connected' : 'Not connected';
  return <>
    <button className="profile-button" type="button" aria-label="Profile" title={`Profile: ${status}`}
      aria-haspopup="dialog" aria-expanded={open} aria-description={status} disabled={busy}
      data-connected={!!wallet.address} onClick={() => { haptic(); setOpen(true); }}>
      <Glyph d="M16 8a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM4 21v-1a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v1" />
      {!!alertCount && <span className="profile-alert tab-dot" role="img" aria-label="Target reached" />}
    </button>
    {open && <Sheet title="Profile" onClose={close} busy={busy}>
      <div className="profile-actions">
        <button type="button" aria-label="Wallets" aria-describedby="wallet-status" aria-haspopup="dialog"
          disabled={busy} onClick={() => { close(); wallet.open(); }}>
          <Glyph d="M20 8H5a2 2 0 0 1 0-4h13v4M3 6v12a2 2 0 0 0 2 2h15V8m0 4h-4a2 2 0 1 0 0 4h4" />
          Wallets
          <small id="wallet-status">{wallet.address ?
            <code>{wallet.address.slice(0, 6)}...{wallet.address.slice(-4)}</code> : 'Connect a wallet'}</small>
        </button>
        <a href="#activity" onClick={close} aria-label="Activity">
          <Glyph d="M3 10a9 9 0 1 1 2 8M3 4v6h6m3-3v6l3 2" />
          Activity <small>{active ? 'Active swap' : 'Swap history & recovery'}</small>
        </a>
        <a href="#feed" onClick={close} aria-label="Market feed">
          <Glyph d="M4 6h13v13a2 2 0 0 0 4 0V9M4 6v13a2 2 0 0 0 2 2h13M7 10h7M7 14h4M7 17h7" />
          Market feed <small>News &amp; public trades</small>
        </a>
        {wallet.address && <>
          <button type="button" disabled={busy} onClick={() => { wallet.toggleBalances(); close(); }}>
            <Glyph d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z" />
            {wallet.hideBalances ? 'Show balances' : 'Hide balances'}
          </button>
          {wallet.hideBalances && <small>Showing balances shares your public address with network RPCs.
            Swapper remembers this choice, not your balance.</small>}
        </>}
        <a href="#invite" onClick={close}>
          <Glyph d="M14 20v-2a5 5 0 0 0-5-5H7a5 5 0 0 0-5 5v2M12 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0ZM19 8v8m-4-4h8" />
          Invite friends <small>Share or enter a code</small>
        </a>
        <a href="#gas" onClick={close}>
          <Glyph d="M3 21h12M5 21V4h8v17M5 10h8m0 3h2a2 2 0 0 1 2 2v2a2 2 0 0 0 4 0V8l-4-4m4 6h-3V6" />
          Gas tracker
        </a>
        <a href="#alerts" className="profile-alert" onClick={close}>
          <Glyph d={bell} />Alerts
          {!!alertCount && <small>Target reached</small>}
        </a>
        <details>
          <summary>
            <Glyph d="M7 3h10v6a5 5 0 0 1-10 0V3Zm0 2H3v2a5 5 0 0 0 5 5m9-7h4v2a5 5 0 0 1-5 5m-4 2v6m-4 1h8" />
            Awards <small>{xp} XP</small>
          </summary>
          <XpHud xp={xp} stats={stats} />
          <p className="fine-print">XP stays on this device and has no monetary value.</p>
          <Achievements stats={stats} />
        </details>
        <details>
          <summary>
            <Glyph d="M4 7h7m4 0h5M4 17h3m4 0h9M15 7a2 2 0 1 1-4 0 2 2 0 0 1 4 0ZM11 17a2 2 0 1 1-4 0 2 2 0 0 1 4 0Z" />
            <span>Settings</span> <small>{mode.live ? 'Live' : 'Paper'}</small>
          </summary>
          <div className="profile-theme">Theme <Appearance /></div>
          <TradingSettings {...{ mode, busy }} />
        </details>
        <a href="#help" onClick={close}>
          <Glyph d="M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM9 9a3 3 0 1 1 4 2.83c-1 .42-1 .97-1 2.17m0 3v.1" />
          Help &amp; support
        </a>
        <ReplayIntro disabled={busy}>
          <Glyph d="M3 10a9 9 0 1 1 2 8M3 4v6h6m1-1 5 3-5 3Z" />
        </ReplayIntro>
      </div>
    </Sheet>}
  </>;
}

export function Navigation({ route, swappyLink, showSwappy, active, busy, alertCount, onSwap, wallet, xp, stats, mode }) {
  const current = isPerpsRoute(route) ? '#perps' : route === '#gas' ? '#alerts' :
    showSwappy || route === '#activity' || route === '#predictions' || route === '#invite' ? route : '#swap';
  function follow(event) {
    if (busy) return event.preventDefault();
    const target = event.currentTarget.hash;
    if (target !== route) haptic();
    const editor = showSwappy && target === '#swappy' && document.getElementById('swappy-prompt');
    if (editor) {
      event.preventDefault();
      editor.focus({ preventScroll: true });
      editor.form.scrollIntoView({ block: 'center' });
    } else if (target === route) {
      event.preventDefault();
      if (current === '#swap') onSwap();
      window.scrollTo(0, 0);
    }
  }
  return <header className="topbar">
    <a href="#swap" className="logo-sticker" onClick={follow} aria-label="Swapper home" aria-disabled={busy}><Wordmark /></a>
    <nav className="main-tabs" aria-label="Main">
      <div className="tab-cluster">
        {tabs.map(([id, text, path]) => <a key={id} href={`#${id}`} onClick={follow} aria-disabled={busy}
          title={text} aria-current={current === `#${id}` ? 'page' : undefined}
          aria-describedby={id === 'swap' && active ? 'swap-attention' : undefined}>
          <Glyph d={path} /><span className="tab-label">{text}</span>
          {id === 'swap' && active && <span className="tab-dot" id="swap-attention" aria-hidden="true">
            <span className="swap-alert-label">Active swap. Open Activity in Profile.</span>
          </span>}
          {id === 'alerts' && !!alertCount && <span className="tab-dot" role="img" aria-label="Target reached" />}
        </a>)}
      </div>
      <a className="radar-tab" href="#meme-radar" onClick={follow} aria-disabled={busy}
        title="Meme Radar" aria-current={current === '#meme-radar' ? 'page' : undefined}>
        <Glyph d="M20 12a8 8 0 1 1-16 0 8 8 0 1 1 16 0ZM12 2v5m0 10v5M2 12h5m10 0h5m-9 0a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z" />
        <span className="tab-label">Meme Radar</span>
      </a>
    </nav>
    <div className="header-actions">
      <a className="swappy-link" ref={swappyLink} href="#swappy" onClick={follow} aria-disabled={busy} aria-label="Ask Swappy AI">
        <img alt="" width="36" height="30" src="/swappyhello.png" /> Swappy AI
      </a>
      <Profile key={route} {...{ busy, wallet, xp, stats, alertCount, active, mode }} />
    </div>
  </header>;
}
