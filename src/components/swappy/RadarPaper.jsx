import React, { useEffect, useRef, useState } from 'react';
import { baseUnitsToDecimalString } from '../../lib/amount.js';
import { haptic } from '../../lib/haptics.js';
import { maxSaved, rateError, shortMint } from '../../lib/radar.js';
import { canSell, paperEntry, paperExit } from '../../lib/radarPaper.js';
import { stillLive } from '../../lib/tradingMode.js';
import { PaperSlide } from '../TradeControls.jsx';
import { ConfirmButton } from './Controls.jsx';

const time = value => new Date(value).toLocaleTimeString();

export function TrackEntry({ paper, row, preview, complete }) {
  const [error, setError] = useState('');
  if (!paper.value) return <small>Open Paper to check local storage.</small>;
  if (paper.value.some(item => item.mint === row.mint)) return <b>Tracked on paper. Open Paper to recheck this exit.</b>;
  if (paper.value.length >= maxSaved) return <small>Paper is full. Remove a position to add another.</small>;
  function record() {
    if (document.hidden || !navigator.onLine || stillLive()) return;
    try {
      setError('');
      if (paper.save([paperEntry(row, preview), ...paper.value])) {
        haptic('success');
        complete(`Tracked on paper. ${preview.size} virtual USDC in ${row.symbol}.`);
      } else haptic('error');
    } catch (issue) { haptic('error'); setError(issue.message); }
  }
  return <>
    <small>Save this quantity and virtual cost on this device. No purchase or wallet.</small>
    <PaperSlide buy confirm={record} />
    {(error || paper.error) && <p role="alert">{error || paper.error}</p>}
  </>;
}

export function Position({ entry, now, remove, active, paper, complete }) {
  const [state, setState] = useState({});
  const request = useRef(null);
  useEffect(() => {
    if (!active) setState({});
    return () => request.current?.abort();
  }, [active]);
  async function check() {
    if (!active || state.busy || document.hidden || !navigator.onLine) return;
    const controller = new AbortController();
    request.current = controller;
    setState({ busy: true });
    try {
      const result = await paperExit(entry, controller.signal);
      if (!controller.signal.aborted) setState({ result });
    } catch (issue) {
      if (controller.signal.aborted) return;
      const error = issue.message === rateError ? rateError : issue.message === 'Rate limited' ?
        'Solana is rate limiting checks. Wait a minute before retrying.' :
        'Exit unknown, not zero. Check the mint in Radar and retry.';
      setState({ error });
    }
  }
  const { mint, symbol, units, decimals, size, opened } = entry;
  const { result, busy } = state;
  const tick = result && now < result.checked ? Date.now() : now;
  function sell() {
    if (!active || document.hidden || !navigator.onLine || stillLive()) return;
    if (!canSell(entry, result) || !paper.value?.includes(entry)) {
      haptic('error');
      setState({ error: 'Position changed or estimate expired. Check again.' });
      return;
    }
    if (paper.save(paper.value.filter(item => item !== entry))) {
      haptic('success');
      complete(`Paper sale: ${symbol} returned an estimated ${result.returned} USDC (${result.difference} USDC from entry).`);
    } else haptic('error');
  }
  return <section className="radar-paper" aria-label={`Paper position ${shortMint(mint)}`}>
    <div className="sw-row">
      <h3><bdi>{symbol}</bdi></h3>
      <b>{size} virtual USDC</b>
    </div>
    <small>{baseUnitsToDecimalString(BigInt(units), decimals)} <bdi>{symbol}</bdi> at entry &middot; {new Date(opened).toLocaleString()}</small>
    <code>{mint}</code>
    <div role="status">
      {!active ? 'Reconnect to check an exit.' : state.error || (busy ? 'Checking the mint and return quote...' :
        result && (!canSell(entry, result, tick) ? 'Estimate expired. Check again.' : <>
          <small>Estimated exit</small>
          <strong className="radar-return">{result.returned} USDC</strong>
          <b>From entry: {result.difference} USDC ({result.change})</b>
          <small>{result.routes} &middot; Checked {time(result.checked)} &middot; Expires {time(result.expires)}</small>
        </>))}
    </div>
    {active && result && canSell(entry, result, tick) &&
      <PaperSlide key={result.checked} buy={false} confirm={sell} />}
    <div className="sw-actions">
      <button type="button" className="radar-primary" disabled={!active || busy} aria-busy={!!busy}
        onClick={check}>Check paper exit</button>
      {remove && <ConfirmButton label="Remove" title="Remove paper position?" action="Remove position" onConfirm={remove}>
        Remove {shortMint(mint)} from this device. This does not sell anything.
      </ConfirmButton>}
    </div>
  </section>;
}

export function RadarPaper({ paper, active, now }) {
  const [receipt, setReceipt] = useState('');
  return <>
    <h3>Paper positions</h3>
    {receipt && <b role="status">{receipt}</b>}
    <p>Virtual entries stay on this device. Each check sends the mint to Solana and the mint and original quantity to Jupiter. No wallet or trades.</p>
    {paper.error && <p role="alert">{paper.error}</p>}
    {!paper.value && <ConfirmButton label="Reset paper positions" title="Reset paper positions?" action="Reset"
      onConfirm={() => paper.save(null)}>Remove the unreadable paper entries on this device. Saved mints stay.</ConfirmButton>}
    {paper.value?.length === 0 && <p>Open a token and choose Buy to practise a round trip.</p>}
    {paper.value?.map(entry => <Position key={`${entry.mint}:${entry.opened}:${entry.units}:${entry.size}`}
      {...{ entry, now, active, paper }} complete={setReceipt}
      remove={() => { if (paper.save(paper.value.filter(item => item !== entry))) setReceipt(''); }} />)}
    <small>Jupiter Swap V2 (Ultra). Estimates exclude slippage, network fees and rent. A quote does not guarantee a sale.</small>
  </>;
}
