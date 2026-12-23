import React, { useEffect, useRef, useState } from 'react';
import { transactionStatus } from '../lib/activity.js';
import { CHAIN_META } from '../lib/assets.js';
import { explorerTxUrl } from '../lib/chains.js';
import { transactionId } from '../lib/orders.js';
import { withTimeout } from '../lib/payment.js';

const messages = {
  pending: 'Not confirmed yet. It may be pending or missing from this provider. Do not pay again.',
  confirmed: 'The network recorded this transaction. Only Rift can confirm the deposit and delivery.',
  failed: 'The network reports a failed transaction. Fees may still apply. Do not pay again. Check the explorer and contact Rift support.',
  unavailable: 'Could not verify this transaction. Check the explorer or try again. Do not pay again.',
};

function CheckTransaction({ chain, hash, target }) {
  const [result, setResult] = useState(null);
  const current = useRef(null);
  useEffect(() => {
    const cancel = () => {
      current.current?.abort();
      current.current = null;
      setResult(null);
    };
    window.addEventListener('pagehide', cancel);
    document.addEventListener('visibilitychange', cancel);
    return () => {
      current.current?.abort();
      window.removeEventListener('pagehide', cancel);
      document.removeEventListener('visibilitychange', cancel);
    };
  }, []);
  async function check() {
    if (current.current || document.hidden || !navigator.onLine) return;
    const request = new AbortController();
    current.current = request;
    setResult({ busy: true });
    let state;
    try { state = await withTimeout(transactionStatus(chain, hash, target, request.signal), 15000); }
    catch { state = 'unavailable'; }
    if (request.signal.aborted) return;
    request.abort();
    current.current = null;
    setResult({ state, checked: new Date().toLocaleTimeString() });
  }
  return <>
    <button type="button" className="btn-brutal btn-small" disabled={!!result?.busy} aria-busy={!!result?.busy} onClick={check}>
      {result?.busy ? 'Checking...' : 'Check transaction'}
    </button>
    {result?.state && <p role="status" className={`tx-check tx-${result.state}`}>
      {messages[result.state]} <small>Checked {result.checked}</small>
    </p>}
  </>;
}

export function TransactionLine({ label, asset, id, target, online }) {
  if (!asset || !id) return null;
  const hash = transactionId(asset.chain, id);
  const url = explorerTxUrl(asset.chain, hash);
  const title = `${label} on ${CHAIN_META[asset.chain].name}`;
  const action = label === 'Deposit seen by Rift' ? 'deposit' : label === 'Wallet submission' ? 'submission' : label.toLowerCase();
  return <div className="deposit-tx-line" role="group" aria-label={title}>
    <strong>{title}</strong>
    {hash ? <details className="tx-reference">
      <summary>Transaction ID <code>{hash.slice(0, 8)}...{hash.slice(-6)}</code></summary>
      <code>{hash}</code>
    </details> : <span>Unverified reference</span>}
    {online && url && <a href={url} target="_blank" rel="noreferrer">View {action}</a>}
    {online && hash && asset.chain !== 'hyperliquid' &&
      <CheckTransaction key={asset.chain + hash} chain={asset.chain} hash={hash} target={target} />}
  </div>;
}
