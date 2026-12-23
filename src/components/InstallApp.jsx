import React, { useState } from 'react';
import { useInstall } from '../lib/pwa.js';
import { Sheet } from './Sheet.jsx';

export function InstallApp({ disabled }) {
  const { installed, prompt, updating, offlineReady } = useInstall();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');
  const ios = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  async function install() {
    setBusy(true);
    try {
      if (await prompt()) setOpen(false);
      else setNotice('Installation cancelled. You can keep using Swapper here.');
    } catch { setNotice('The install prompt could not open. Use the browser menu instead.'); }
    finally { setBusy(false); }
  }
  if (installed && !updating) return null;
  return <>
    <button type="button" className="install-app" disabled={disabled} aria-label={updating ? 'Update available' : 'Install app'}
      onClick={() => { setNotice(''); setOpen(true); }}>
      <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4"
        strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
        <path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4" />
      </svg>
      <span>{updating ? 'Update' : 'Install'}</span>
    </button>
    {open && <Sheet title={updating ? 'Update ready' : 'Install Swapper'} onClose={() => setOpen(false)} busy={busy}>
      {updating ? <p>Finish any wallet requests first. Close all Swapper tabs and app windows, then reopen Swapper to use the update.</p> :
        <>
          <p>Launch Swapper from your home screen. No app store or wallet connection needed.</p>
          {prompt ? <button type="button" disabled={busy} className="btn-brutal btn-primary" onClick={install}>
            {busy ? 'Opening installer...' : 'Install on this device'}
          </button> : ios ?
            <ol><li>Open this site in Safari and tap <strong>Share</strong>.</li>
              <li>Choose <strong>Add to Home Screen</strong>. Keep <strong>Open as Web App</strong> on if shown, then tap <strong>Add</strong>.</li></ol> :
            <p>Open your browser menu and choose <strong>Install Swapper</strong>, <strong>Install app</strong> or
              <strong> Add to Home screen</strong>. On Mac, Safari has <strong>File &gt; Add to Dock</strong>.
              If no option appears, try Chrome or Edge outside private browsing.</p>}
          {notice && <p role="status">{notice}</p>}
          <p className="info-strip" role="status">{offlineReady ?
            'Offline access ready. You can practise and view local history. Live prices, orders and deposits need a connection.' :
            'Offline access is not ready. Use the production site over HTTPS and allow browser storage.'}</p>
          <p className="fine-print">The installed app may have separate storage. Keep order IDs private and handy.
            Recover missing swaps from Activity for tracking only. Never send a second deposit.</p>
        </>}
    </Sheet>}
  </>;
}
