import React, { useLayoutEffect, useRef, useState } from 'react';
import { stillLive } from '../../lib/tradingMode.js';
import { useFeed } from '../../lib/useFeed.js';
import { privyAppId } from '../../lib/wallets/privy.js';
import { decimal, fundingLabel, priceLabel, recent, signedUSD, usd } from '../../lib/perps/market.js';
import { checkEntry, checkOrder, loadAccount, lossBudget, supported } from '../../lib/perps/account.js';
import { lastAction, liveAvailable, prepareAction, reconcile, submitAction } from '../../lib/perps/exchange.js';
import { Sheet } from '../Sheet.jsx';
import { Coin } from './Coin.jsx';
import { Facts, QuoteFacts, Ticket } from './Ticket.jsx';

function Review({ value, cancel, submit, now }) {
  const [confirmed, setConfirmed] = useState(false);
  const { quote, coin, leverage, network } = value;
  const live = network === 'mainnet';
  const remaining = Math.max(0, Math.ceil((value.expires - now) / 1000));
  return <Sheet title={live ? 'Review live action' : 'Review testnet action'} onClose={cancel}>
    <div className={live ? 'pp-warning' : 'pp-callout'}>
      {live ? 'Mainnet / Real funds at risk' : 'Hyperliquid testnet / Test funds only'}
    </div>
    <p>Privy Ethereum account <code>{value.user}</code></p>
    <h3 className="pp-contract"><Coin coin={coin} />
      {quote ? `${quote.closing ? 'Close' : 'Open'} ${coin} ${quote.side}` : `Change ${coin} margin setting`}</h3>
    <Facts rows={[
      ['Current setting', value.current], ['Isolated leverage', `${leverage}x`],
      ['Mark price', priceLabel(value.mark)], ['Funding / 1h', fundingLabel(value.funding)],
    ]} />
    {quote ? <>
      <QuoteFacts quote={quote} details />
      <p>{quote.closing ? 'Reduce-only. Cannot reverse the position.' : 'You can lose the entire isolated margin.'}
        {' '}Immediate or cancel: up to 0.50% from the reviewed mark. A partial fill leaves a position. No automatic stop or exit.</p>
    </> : <p>This changes the account setting for {coin} only. No order is included. You must review any trade separately.</p>}
    <small>Privy signs a HyperCore action labeled &ldquo;Agent&rdquo; on domain 1337. This does not approve a trading agent.</small>
    <label className="pp-consent">
      <input type="checkbox" checked={confirmed} onChange={e => setConfirmed(e.target.checked)} />
      {live ? 'I understand this changes my real Hyperliquid account.' : 'I have checked the testnet account and action.'}
    </label>
    <div className="pp-actions">
      <button onClick={cancel}>Go back</button>
      <button className="pp-primary" disabled={!confirmed || !remaining} onClick={submit}>
        {!remaining ? 'Review expired' : live ? 'Sign live action' : 'Sign testnet action'}
      </button>
    </div>
    <small>{remaining ? `Confirm within ${remaining}s. The wallet approval also expires.` : 'Go back to review a fresh quote.'}</small>
  </Sheet>;
}

function Position({ position }) {
  return <>
    <h3 className="pp-contract"><Coin coin={position.coin} size={24} />
      {position.coin} {position.side} / {position.leverage.value}x {position.leverage.type}</h3>
    <Facts rows={[
      ['Size', `${decimal(position.size)} ${position.coin}`], ['Entry', priceLabel(position.entry)],
      ['Margin used', usd(position.margin)], ['Unrealized P&L', signedUSD(position.pnl)],
      ['Funding since open', signedUSD(-position.funding)],
      ['Liquidation', position.liquidation ? priceLabel(position.liquidation) : 'Not quoted'],
    ]} />
  </>;
}

function WalletDesk({ network, coin, row, book, online, foreground, now, wallet, trading, setTrading, walletRevision }) {
  const live = network === 'mainnet';
  const label = live ? 'live' : 'testnet';
  const [consent, setConsent] = useState(false);
  const [review, setReview] = useState(null);
  const [input, setInput] = useState({ side: 'long', budget: '20', leverage: 1 });
  const [notice, setNotice] = useState('');
  const [loading, setLoading] = useState('');
  const [approval, setApproval] = useState(null);
  const busy = useRef(false);
  const session = useRef(0);
  useLayoutEffect(() => {
    setReview(null);
    setNotice('');
    return () => { session.current++; };
  }, [wallet, coin, network, online, foreground]);
  const enabled = online && foreground && supported.includes(coin);
  const feed = useFeed(consent && enabled && `${network}:${wallet.address}:${coin}`,
    () => loadAccount(network, wallet.address, coin), 30000, 35000);
  const account = recent(feed.data?.checked, now, 35000) ? feed.data : null;
  let record, problem;
  try { record = lastAction(network, wallet.address); }
  catch (error) { problem = error.message; }

  async function run(message, work) {
    if (busy.current || trading || !navigator.onLine || document.hidden) return;
    busy.current = true;
    setTrading(true);
    setLoading(message);
    setNotice('');
    try { await work(); }
    catch (error) { setNotice(error.name === 'Error' ? error.message : 'Could not check Hyperliquid. Confirm your connection and refresh.'); }
    finally { busy.current = false; setTrading(false); setLoading(''); }
  }

  function prepare(kind) {
    const revision = walletRevision.current, visit = session.current;
    const valid = () => stillLive() && revision === walletRevision.current && session.current === visit;
    run('Checking current margin, depth and risk...', async () => {
      const prepared = await prepareAction(network, wallet, coin, { ...input, kind }, valid);
      if (valid()) setReview(prepared);
    });
  }
  function submit() {
    setReview(null);
    run('Waiting for Privy and Hyperliquid. Keep this tab open.', async () => {
      const controller = new AbortController();
      setApproval(controller);
      try {
        setNotice(await submitAction(review, {
          signal: controller.signal,
          onDispatch() {
            setApproval(null);
            setLoading('Sending once. Waiting for the exchange response...');
          },
        }));
      } finally { setApproval(null); feed.retry(); }
    });
  }
  const position = account?.position;
  const change = account?.leverage && (account.leverage.type !== 'isolated' || account.leverage.value !== input.leverage);
  const ready = account && !account.unavailable && !problem && !record?.pending && !trading;
  function risk(quote) {
    if (!row || !account) return;
    try {
      checkEntry(account, row, input.leverage);
      if (quote && !change) checkOrder(account, row, quote);
    } catch (error) { return error.message; }
  }
  return <>
    <code>{wallet.address}</code>
    {!consent && <>
      <p>Share this public address with Hyperliquid to check positions, open orders, 24h losses, fees and margin while here.</p>
      <button className="pp-primary" disabled={!enabled} onClick={() => setConsent(true)}>Check {label} account</button>
    </>}
    {consent && <>
      {feed.busy && <p role="status">Checking the {label} account...</p>}
      {(!account || account.unavailable) && !feed.busy && <>
        <p className="pp-warning" role="status">{account?.unavailable || 'No current account data. Orders paused.'}</p>
        <button disabled={!enabled} onClick={feed.retry}>Refresh account</button>
      </>}
      {account && !account.unavailable && <>
        <div className="pp-balance pp-row"><span>{live ? 'Real' : 'Test'} equity</span><b>{usd(account.equity)}</b></div>
        <Facts rows={[
          ['Current margin', `${account.leverage.value}x ${account.leverage.type}`],
          ['Available to trade', usd(account.available[input.side === 'long' ? 0 : 1])],
          ['Positions / open orders', `${account.positions.length} / ${account.openOrders}`],
          ['24h loss allowance left', account.spent === null ? 'Unknown' :
            usd(account.spent < lossBudget ? lossBudget - account.spent : 0n)],
        ]} />
        {position && <Position position={position} />}
        {ready && position?.leverage.type === 'isolated' &&
          <button className="pp-primary" disabled={!book || feed.busy} onClick={() => prepare('close')}>Review {label} close</button>}
        {position?.leverage.type === 'cross' && <p className="pp-warning">Manage this cross position directly on Hyperliquid.</p>}
        {ready && !position && <>
          <Ticket title={label} {...{ row, book, now, input, setInput }} max={3} rate={account.rate} alert={risk}
            canReview={!change && !feed.busy} review={() => prepare('open')} />
          {change && !risk() && <>
            <small>First change the account to {input.leverage}x isolated. This is a separate signature, not an order.</small>
            <button disabled={!book || feed.busy} onClick={() => prepare('leverage')}>Review isolated leverage</button>
          </>}
        </>}
        <button disabled={feed.busy || trading} onClick={feed.retry}>Refresh account</button>
      </>}
    </>}
    {problem && <p role="alert">{problem}</p>}
    {loading && <p role="status" className="pp-callout">{loading}</p>}
    {approval && <button onClick={() => {
      approval.abort();
      setApproval(null);
      setLoading('Submission stopped. Dismiss any open Privy prompt.');
    }}>Cancel before submission</button>}
    {notice && <p role="status" className="pp-callout">{notice}</p>}
    {record && !trading && <div className={record.pending ? 'pp-warning' : 'pp-callout'}>
      {notice !== record.message && <p>{record.message}</p>}
      <small className="pp-contract"><Coin coin={record.coin} size={22} />
        Last {label} {record.type === 'order' ? 'order' : 'setting'} / {record.coin}</small>
      <code>{record.id}</code>
      {(record.pending || record.type === 'order') && <button disabled={!enabled} onClick={() => run('Checking the original action...', async () => {
        setNotice(await reconcile(record));
        feed.retry();
      })}>{record.pending ? 'Check original action' : 'Check order status'}</button>}
    </div>}
    {review && <Review value={review} cancel={() => setReview(null)} {...{ submit, now }} />}
  </>;
}

export default function Exchange(props) {
  const { network, wallet, online, foreground, connecting, trading, connect, disconnect, walletError, switchMode, coin } = props;
  const live = network === 'mainnet';
  const release = useFeed(live && online && foreground && 'release', async () =>
    ({ checked: Date.now(), open: await liveAvailable() }), 30000, 35000);
  if (live && !release.data?.open) return <aside className="pp-box pp-ticket">
    <h2>{release.busy ? 'Checking availability...' : 'Live trading locked'}</h2>
    <p>Real-money orders are off on this site. You can practice on mainnet prices or review a testnet order with Privy.</p>
    <button className="pp-primary" onClick={() => switchMode('testnet')}>Try testnet</button>
    <a href="https://app.hyperliquid.xyz/trade" target="_blank" rel="noopener noreferrer">Open Hyperliquid mainnet &#8599;</a>
  </aside>;
  return <aside className={`pp-box pp-ticket pp-wallet${live ? ' pp-real' : ''}`} aria-label="Wallet trading">
    <div className="pp-row">
      <h2 className="pp-contract"><Coin coin={coin} />{coin} / {live ? 'Live trading' : 'Testnet'}</h2>
      <span className="pp-tag">{live ? 'Real funds' : 'Test funds'}</span>
    </div>
    <p className={live ? 'pp-warning' : 'pp-callout'}>{live ? 'These orders risk real funds.' : 'Testnet prices and balances are separate from mainnet.'}
      {' '}Use an already-funded Hyperliquid account. No deposits or automatic trades here.</p>
    {!supported.includes(coin) ? <p role="status">Select BTC, ETH or SOL for wallet trading.</p> :
      !wallet ? <>
        <p>Each action needs a separate review and Privy signature. Signing in does not authorize trading.</p>
        {privyAppId ? <button className="pp-primary" disabled={!online || connecting} onClick={connect}>
          {connecting ? 'Connecting...' : 'Continue with Privy'}
        </button> : <p role="status">Privy sign-in is not configured on this build.</p>}
        {walletError && <p role="alert">{walletError}</p>}
      </> : <WalletDesk key={wallet.address} {...props} />}
    {wallet && <button disabled={trading} onClick={disconnect}>Sign out of Privy</button>}
    <small>Standard accounts only. One isolated position, up to 3x and $250. We count losses, fees and funding paid in
      the last 24h plus estimated new margin against $100. This is an entry check, not a guaranteed loss cap.</small>
    <a target="_blank" rel="noopener noreferrer" href={live ? 'https://app.hyperliquid.xyz/trade' : 'https://app.hyperliquid-testnet.xyz/trade'}>
      Manage positions on Hyperliquid {live ? 'mainnet' : 'testnet'} &rarr;
    </a>
  </aside>;
}
