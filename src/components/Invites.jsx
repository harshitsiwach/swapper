import React, { useState } from 'react';
import { haptic } from '../lib/haptics.js';
import { inviteFrom, invitePattern, requestInvite } from '../lib/invites.js';

export function Invites() {
  const [ref, setRef] = useState(() => inviteFrom(new URL(location.href)));
  const [account, setAccount] = useState(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const link = `${location.origin}/invite?ref=${account?.code}`;
  const valid = invitePattern.test(ref);
  async function request(code) {
    if (busy || (code != null && !invitePattern.test(code))) return;
    haptic(code ? 'press' : 'tick');
    setBusy(true);
    setMessage('');
    try {
      setAccount(await requestInvite(code));
      if (code) { haptic('success'); setMessage('Invitation accepted. No trading settings changed.'); }
    } catch (error) {
      haptic('error');
      setMessage(error.constructor === Error ? error.message : 'Check your connection and try again.');
    } finally { setBusy(false); }
  }
  async function copy(text) {
    try { await navigator.clipboard.writeText(text); setMessage('Copied.'); }
    catch { setMessage('Select the code and copy it manually.'); }
  }
  return <main className="invite panel" aria-busy={busy}>
    <div className="invite-heading">
      <h1>Invite friends</h1>
      {!account && <img alt="" width="72" height="60" src="/swappyhello.png" />}
    </div>
    <p>Share your code on web, iPhone or Android. Each installation can accept one invitation.</p>
    {account && <section className="invite-ticket">
      <div>Your code<strong>{account.code}</strong>{account.accepted} accepted</div>
      <img width="96" alt="" src="/swappyhello.png" />
    </section>}
    <div className="invite-actions">
      {account && <>
        <button className="btn-brutal" onClick={() => copy(account.code)}>Copy code</button>
        <button className="btn-brutal btn-primary" onClick={() => copy(link)}>Copy link</button>
        {navigator.share && <button className="btn-brutal" onClick={() =>
          navigator.share({ title: 'Swapper', text: `Join me on Swapper with ${account.code}`, url: link })
            .catch(error => { if (error.name !== 'AbortError') setMessage('Use Copy link instead.'); })}>Share</button>}
      </>}
      <button className={account || valid ? 'btn-brutal' : 'btn-brutal btn-primary'}
        disabled={busy} onClick={() => request()}>{account ? 'Refresh count' : 'Get my invite code'}</button>
    </div>
    {account && location.protocol !== 'https:' && <small>Local preview. Share links only work where this server is reachable.</small>}
    {account?.inviter ? <p>Joined with <b>{account.inviter}</b></p> :
      <form onSubmit={e => { e.preventDefault(); request(ref); }}>
        <label htmlFor="invite-code">Have an invite code?</label>
        <div className="invite-actions">
          <input id="invite-code" type="text" autoCapitalize="characters" spellCheck={false} autoComplete="off"
            value={ref} placeholder="8 characters" disabled={busy} aria-describedby="invite-hint"
            aria-invalid={!!ref && !valid} onChange={e => { setRef(e.target.value.trim().toUpperCase()); setMessage(''); }} />
          <button className="btn-brutal btn-primary" disabled={busy || !valid}>Accept invite</button>
        </div>
        <small id="invite-hint">{valid ? 'Review the code before accepting. You can also open it in the app.' :
          'Use eight letters or digits, excluding I, O, 0 and 1.'}</small>
        {valid && <div className="invite-actions">
          <a href={`swapper-ios://invite?code=${ref}`}>Open on iPhone</a>
          <a href={`swapper-android://invite?code=${ref}`}>Open on Android</a>
        </div>}
      </form>}
    <div role="status">{busy ? 'Checking invites...' : message}</div>
    <small>Swapper counts accepted invites, not clicks. A random installation ID links your code to this browser, not your wallet. Clearing site data loses access. No rewards or funds are involved.</small>
    <a href="#swap">Back to Swapper</a>
  </main>;
}
