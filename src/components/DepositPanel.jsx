import { LiveMode, stillLive } from '../lib/tradingMode.js';
import React, { useEffect, useRef, useState } from 'react';
import { motion, useIsPresent, useReducedMotion } from 'framer-motion';
import { QRCodeSVG } from 'qrcode.react';
import { publicReceipt } from '../lib/activity.js';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META, depositModeFor, sameAssetId } from '../lib/assets.js';
import { getEvmChain } from '../lib/chains.js';
import { isTerminalStatus, paymentBlock, transactionId } from '../lib/orders.js';
import { chooseExternal, confirmUnsent, markExternalSent, matchesPayment, paymentState, submitPayment, withTimeout } from '../lib/payment.js';
import { allowEvmDeposit, hasEvmAccess, prepareEvmDeposit } from '../lib/wallets/evm.js';
import { TokenBadge } from './Icon.jsx';
import { SwapReceipt } from './SwapReceipt.jsx';
import { OrderRoute } from './TradeRoute.jsx';
import { TransactionLine } from './TransactionLine.jsx';

function CopyButton({ value, label = 'Copy' }) {
  const [copied, setCopied] = useState(false);
  const [failed, setFailed] = useState(false);
  const copy = async () => {
    setFailed(false);
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      setTimeout(() => setCopied(false), 1400);
    } catch {
      setCopied(false);
      setFailed(true);
    }
  };
  return (
    <><button type="button" className="btn-brutal btn-small" onClick={copy}>
      {copied ? 'Copied ✓' : label}
    </button>{failed && <span role="alert">Select the text to copy it manually.</span>}</>
  );
}

function AddressRow({ label, value, copyable }) {
  return (
    <div className="deposit-address-row">
      <span className="deposit-address-label">{label}</span>
      <code className="deposit-address-value" title={value}>{value}</code>
      {copyable && <CopyButton value={value} />}
    </div>
  );
}

function UnsentCheck({ onConfirm }) {
  const [checked, setChecked] = useState(false);
  return <details className="unsent-check">
    <summary>Did the request fail?</summary>
    <p>Check your wallet history and pending approvals. A missing Rift update does not mean payment failed.</p>
    <label>
      <input type="checkbox" checked={checked} onChange={e => setChecked(e.target.checked)} />
      I verified that no funds were sent and no payment or approval is pending.
    </label>
    <button type="button" className="btn-brutal" disabled={!checked} onClick={onConfirm}>Recheck unpaid order</button>
  </details>;
}

export function DepositPanel({
  order, fromAsset, toAsset, evmWallet, solanaWallet, walletRevision, hideBalances, onShowBalances, now, busy, setBusy,
  online, onConnect, connecting, walletError, onDepositSent, onAttachTx, onPollNow, verifyHistory, onToast, onClose,
}) {
  const [stepMsg, setStepMsg] = useState('');
  const [manualTx, setManualTx] = useState('');
  const [showInstructions, setShowInstructions] = useState(false);
  const [review, setReview] = useState(null);
  const [permission, setPermission] = useState(null);
  const [prompt, setPrompt] = useState(null);
  const [marker, setMarker] = useState(() => paymentState(order.orderId));
  const running = useRef(null);
  const latest = useRef(null);
  const present = useIsPresent();
  const reduced = useReducedMotion();
  useEffect(() => {
    // Invalidate preflight work, not an already dispatched wallet request.
    const leave = () => {
      running.current?.abort();
      setReview(null);
      setShowInstructions(false);
      if (!running.current) setPermission(null);
    };
    const visibility = () => { if (document.hidden) leave(); };
    document.addEventListener('visibilitychange', visibility);
    window.addEventListener('pagehide', leave);
    window.addEventListener('offline', leave);
    return () => {
      running.current?.abort();
      document.removeEventListener('visibilitychange', visibility);
      window.removeEventListener('pagehide', leave);
      window.removeEventListener('offline', leave);
    };
  }, []);
  useEffect(() => {
    const sync = event => {
      if (event.key && event.key !== `swapper-payment-${order.orderId.toLowerCase()}-v1`) return;
      setMarker(paymentState(order.orderId));
      setShowInstructions(false);
      setReview(null);
      setPermission(null);
    };
    window.addEventListener('storage', sync);
    return () => window.removeEventListener('storage', sync);
  }, [order.orderId]);

  const mode = depositModeFor(fromAsset);
  const chainMeta = CHAIN_META[fromAsset.chain];
  const terminal = isTerminalStatus(order.status);
  const amountIn = order.amountIn;
  const externalOnly = mode === 'guided' || marker === 'external';
  const manual = marker === 'external' && showInstructions;
  const wallet = mode === 'evm' ? evmWallet : solanaWallet;
  const account = wallet?.address;
  const chainId = getEvmChain(fromAsset.chain)?.id;
  const wrongNetwork = mode === 'evm' && !!account && wallet.chainId !== chainId;
  const needsAccess = mode === 'evm' && wallet?.walletConnect;
  const submittedTx = transactionId(fromAsset.chain, order.submittedTx || marker);
  const depositTx = transactionId(fromAsset.chain, order.depositTx);
  // Only a transfer sent by Swapper is known to target this vault or ERC-20 contract directly.
  const walletTarget = submittedTx && mode === 'evm' ? fromAsset.address || order.depositAddress : null;
  const differentTx = submittedTx && submittedTx !== depositTx;
  const payoutAsset = order.status === 'refunded' ? fromAsset : toAsset;
  const pending = marker === 'pending' || marker === 'external-pending';
  const live = React.useContext(LiveMode);
  const blocked = !online ? 'Offline. This is the last saved status. Do not pay until Rift can check this order.' :
    marker && !pending && marker !== 'external' && !submittedTx && !order.depositTx ?
    'Cannot read payment history. Check browser storage before sending.' :
    paymentBlock({ ...order, submittedTx, paymentPending: pending || order.paymentPending }, now) ??
    (live ? null : 'Paper mode. Tracking only. Switch to Live in Profile > Settings to review a deposit.');
  const eligible = present && !blocked && !connecting && !externalOnly && !hideBalances && !!account && !wrongNetwork;
  const access = eligible && needsAccess && permission?.wallet === wallet && matchesPayment(order, permission, now) &&
    hasEvmAccess(permission.access, account, chainId, order) ? permission.access : undefined;
  const ready = eligible && matchesPayment(order, review, now) && review.wallet === wallet &&
    (!needsAccess || (access && review.access === access));
  latest.current = { wallet, order: eligible ? order : null };

  useEffect(() => () => { permission?.access.release(); }, [permission]);
  useEffect(() => () => { prompt?.abort(); }, [prompt]);
  useEffect(() => {
    if (prompt && (!eligible || prompt.wallet !== wallet)) prompt.abort();
    if (blocked) setShowInstructions(false);
    // A wallet round trip may outlive its preview. Do not revoke a session
    // while waiting for the response to an already dispatched transaction.
    if (busy) return;
    if (permission && !access) setPermission(null);
    if (review && !ready) {
      setReview(null);
      if (!blocked) setStepMsg('The preview expired or your wallet changed. Review again.');
    }
  }, [access, blocked, busy, eligible, permission, prompt, ready, review, wallet]);

  async function run(message, action) {
    if (!present || running.current || busy || connecting || !online || document.hidden || navigator.onLine === false || !verifyHistory()) return;
    running.current = new AbortController();
    setBusy(true);
    setStepMsg(message);
    setReview(null);
    try {
      await action(running.current.signal, walletRevision.current);
      setStepMsg('');
    } catch (error) {
      setStepMsg(error.shortMessage || error.message || 'Could not verify this payment. Check the order and your wallet.');
    } finally {
      setMarker(paymentState(order.orderId));
      running.current = null;
      setBusy(false);
    }
  }

  async function checkOrder(signal) {
    const current = await withTimeout(onPollNow(order.orderId), 20000);
    if (signal?.aborted || !stillLive() || document.hidden || !online || navigator.onLine === false || !verifyHistory() ||
        !current || paymentBlock(current, Date.now())) {
      throw new Error('Cannot verify an unpaid order. Check the status before continuing.');
    }
    return current;
  }

  function currentInvoice(revision) {
    // Provider events invalidate synchronously, even if the wallet switches
    // back before React renders or a pending account read resolves.
    return stillLive() && revision === walletRevision.current && navigator.onLine !== false &&
      latest.current.wallet === wallet && verifyHistory() ? latest.current.order : null;
  }

  const authorise = () => run('Checking the order...', async (signal, revision) => {
    const current = await checkOrder(signal);
    if (!currentInvoice(revision) || !needsAccess || paymentState(current.orderId) !== null) throw new Error('Check the wallet and order again.');
    const controller = new AbortController();
    setPrompt({ wallet, abort: () => controller.abort() });
    setStepMsg('Open your paired wallet to allow deposit access. This does not send funds.');
    try {
      const grant = await allowEvmDeposit(fromAsset, account, current, controller.signal);
      setPermission({ wallet, order: current, expires: grant.expires, access: grant });
    } finally { setPrompt(null); }
  });

  const preview = () => run('Checking balances and simulating the transfer...', async (signal, revision) => {
    const current = await checkOrder(signal);
    if (!currentInvoice(revision) || !sameAssetId(current.fromId, fromAsset.id) || paymentState(current.orderId) !== null ||
        (needsAccess && (!access || !matchesPayment(current, permission, Date.now())))) {
      throw new Error('Check the asset and payment history before continuing.');
    }
    const expires = Math.min(Date.now() + 35000, Date.parse(current.depositDeadline) - 30000, access?.expires ?? Infinity);
    const result = await withTimeout(mode === 'evm' ?
      prepareEvmDeposit({ asset: fromAsset, account, access, order: current, expectedProvider: wallet.provider, privy: wallet.privy }) :
      import('../lib/wallets/solana.js').then(({ prepareSolanaDeposit }) =>
        prepareSolanaDeposit({ asset: fromAsset, account, depositAddress: current.depositAddress,
          amountIn: current.amountIn, refreshOrder: checkOrder, expectedProvider: wallet.provider, privy: wallet.privy })), 25000);
    if (signal.aborted || !currentInvoice(revision)) throw new Error('Preview interrupted. Check your wallet and review again.');
    setReview({ ...result, wallet, access, order: current, expires, revision });
  });

  const send = () => run('Checking the order again...', async signal => {
    if (!ready || blocked || manual) throw new Error('Review the deposit again.');
    try {
      const current = await checkOrder(signal);
      setStepMsg(wallet.privy ? 'Waiting for Privy. Do not send a second deposit.' : 'Confirm in your wallet. Do not send a second deposit.');
      const hash = await submitPayment(current, review, () => currentInvoice(review.revision), signal);
      onDepositSent(order.localId, hash);
      onToast({ type: 'info', message: 'Transaction submitted. Waiting for Rift to detect the deposit.' });
    } finally { setPermission(null); }
  });

  const attachManual = () => run('Looking up the deposit...', async () => {
    if (await onAttachTx(order, manualTx.trim())) setManualTx('');
  });

  const showExternal = () => run('Checking the order...', async signal => {
    await chooseExternal(await checkOrder(signal));
    setPermission(null);
    if (!signal.aborted) setShowInstructions(true);
  });

  const btcPaymentUri = fromAsset.chain === 'bitcoin'
    ? `bitcoin:${order.depositAddress}?amount=${amountIn}`
    : null;

  return (
    <motion.section
      id={present ? 'deposit-panel' : undefined}
      className="panel deposit-panel"
      inert={!present}
      tabIndex={-1}
      aria-label="Order details"
      aria-busy={busy || connecting}
      initial={reduced ? false : { opacity: 0, y: 8 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0 }}
      transition={{ duration: reduced ? 0 : 0.14 }}
    >
      <div className="panel-head-row">
        <h3 className="panel-title"><span className="sticker sticker-lime">{blocked ? 'ORDER DETAILS' : 'DEPOSIT'}</span></h3>
        {onClose ? (
          <button type="button" className="btn-brutal btn-icon btn-small" disabled={busy} onClick={onClose} aria-label="Close deposit panel">✕</button>
        ) : null}
      </div>

      <div className="deposit-summary">
        <TokenBadge asset={fromAsset} size={40} />
        <p>
          {blocked && 'Quoted input: '}
          <strong>{formatAmountDisplay(amountIn, 100)} {fromAsset.ticker}</strong> on <strong>{chainMeta?.name}</strong>
          {!blocked && <><br />Deposit once by {new Date(order.depositDeadline).toLocaleString()}. Only this asset and network count.</>}
        </p>
      </div>

      {terminal && !online && <p className="fine-print">Last saved order. Reconnect for network checks.</p>}
      {blocked && !terminal && <p className="deposit-terminal-note" role="status">{blocked}</p>}
      {['refunded', 'delivered'].includes(order.status) && payoutAsset && <>
        <div className="deposit-summary">
          <TokenBadge asset={payoutAsset} size={40} />
          <strong>{order.status === 'refunded' ? 'Refunded' : 'Delivered'}:{' '}
            {formatAmountDisplay(order.amountOut, 100)} {payoutAsset.ticker} on {CHAIN_META[payoutAsset.chain]?.name}</strong>
        </div>
        <SwapReceipt receipt={publicReceipt(order)} />
      </>}

      <OrderRoute order={order} />
      <details className="order-record">
        <summary>Order ID &amp; recipients</summary>
        <p>Created {new Date(order.createdAt).toLocaleString()}</p>
        <code>{order.orderId}</code>
        <CopyButton value={order.orderId} label="Copy order ID" />
        <p>Recipient on {CHAIN_META[toAsset.chain].name}</p>
        <code>{order.toAddress}</code>
        <p>Refund on {chainMeta.name}</p>
        {order.refundAddress ? <code>{order.refundAddress}</code> : 'Original sender'}
        <p className="fine-print">These are not payment instructions. Keep this record private.</p>
      </details>
      {online && (submittedTx || depositTx || order.payoutTx) && <p className="fine-print">
        Checking a transaction shares its ID with a public network provider. It cannot change this order or send funds.
      </p>}
      {differentTx && <TransactionLine label="Wallet submission" id={submittedTx} asset={fromAsset}
        online={online} target={walletTarget} />}
      <TransactionLine label="Deposit seen by Rift" id={depositTx} asset={fromAsset}
        online={online} target={differentTx ? null : walletTarget} />
      {differentTx && depositTx &&
        <p className="warning-text">The wallet and Rift show different transactions. Check with Rift before taking any action.</p>}
      <TransactionLine label={order.status === 'refunded' ? 'Refund' : 'Delivery'} id={order.payoutTx}
        asset={payoutAsset} online={online} />

      {!terminal ? (
        <>
          {connecting && <p role="status">Check your wallet to finish connecting. No deposit requested.</p>}
          {walletError && <p className="field-error" role="alert">{walletError}</p>}
          {!blocked && (manual || ready) && <AddressRow label="Deposit address" value={order.depositAddress} copyable={manual} />}
          {!blocked && !externalOnly && !busy && !connecting && (
            <div className="deposit-actions">
              {ready ? (
                <div className="confirm-send-box">
                  <p><strong>{wallet.privy ? 'Final check with Privy:' : 'Final check:'}</strong> send {formatAmountDisplay(amountIn, 100)} {fromAsset.ticker} on {chainMeta.name}
                    {' '}from <code>{account}</code> to the deposit address above.</p>
                  <p>Recipient on {CHAIN_META[toAsset?.chain]?.name}: <code>{order.toAddress}</code></p>
                  <p>Refund on {chainMeta.name}: <code>{order.refundAddress || 'Original sender'}</code></p>
                  {fromAsset.address && <p>{mode === 'evm' ? 'Token contract' : 'SPL mint'}: <code>{fromAsset.address}</code></p>}
                  <p>Estimated network fee: <strong>{review.fee}</strong>
                    {review.rent && <><br />New token account rent: <strong>{review.rent}</strong></>}</p>
                  <p className="fine-print">{mode === 'evm' && 'Rollup data fees may be extra. '}
                    {wallet.privy ? 'Sending authorizes a real deposit. The final fee may vary.' : 'Check the final fee in your wallet.'}
                    {' '}Transfers cannot be reversed.
                    {' '}Review expires in {Math.ceil((review.expires - now) / 1000)}s.</p>
                  <div className="modal-actions">
                    <button type="button" className="btn-brutal" onClick={() => { setReview(null); setPermission(null); }}>Go back</button>
                    <button type="button" className="btn-brutal btn-danger btn-grow" onClick={send}>
                      {wallet.privy ? 'Send with Privy' : 'Yes, send it'}
                    </button>
                  </div>
                </div>
              ) : (
                <>
                  {!account || wrongNetwork ? (
                    <button type="button" className="btn-brutal btn-primary"
                      onClick={() => onConnect(fromAsset.chain)}>
                      {wrongNetwork ? `Switch to ${chainMeta.name}` : `Connect ${mode === 'evm' ? 'EVM' : 'Solana'} wallet`}
                    </button>
                  ) : hideBalances ? <>
                    <p>Balances are hidden. Checking a deposit shares your public address with network RPCs.
                      Swapper remembers this choice on this device.</p>
                    <button type="button" className="btn-brutal btn-primary" onClick={onShowBalances}>Enable balance checks</button>
                  </> : needsAccess && !access ? <>
                    <p>WalletConnect is read-only. Allow a deposit request for <code>{account}</code> on {chainMeta.name}.</p>
                    <p className="fine-print">This is permission only. You will review the transfer and approve it separately in your wallet.</p>
                    <button type="button" className="btn-brutal btn-primary" onClick={authorise}>Allow deposit access</button>
                  </> : <>
                    <p className="fine-print">Review simulates the unsigned transfer with a public {chainMeta.name} RPC.
                      It sees your address and the deposit details.</p>
                    <button type="button" className="btn-brutal btn-primary" onClick={preview}>Review deposit</button>
                    {access && <button type="button" className="btn-brutal" onClick={() => setPermission(null)}>Cancel access</button>}
                  </>}
                </>
              )}
            </div>
          )}

          {!blocked && !ready && !manual && !busy && !connecting && <div className="deposit-actions">
            <p className="fine-print">External transfers are irreversible. Only continue if you have not paid.
              {' '}Showing instructions permanently disables in-app payment for this order.</p>
            <button type="button" className="btn-brutal btn-small" onClick={showExternal}>
              {externalOnly ? 'Show manual deposit' : 'Use an external wallet'}
            </button>
          </div>}

          {!blocked && manual && <>
            <p className="warning-text">Send once only. Transfers are irreversible. If already sent, wait for Rift.</p>
            {!fromAsset.custom && fromAsset.address &&
              <p>Verify the token, not the payment address: <code>{fromAsset.address}</code></p>}
            {fromAsset.custom && <p>Unverified token. Check the full Rift asset ID: <code>{order.fromId}</code></p>}
          </>}
          {!blocked && manual && fromAsset.chain === 'bitcoin' ? (
            <div className="guided-box">
              <div className="guided-qr">
              <QRCodeSVG value={btcPaymentUri} size={168} marginSize={4} bgColor="#fffdf5" fgColor="#141414"
                title="Bitcoin deposit address and amount" />
                <span>Scan with your BTC wallet</span>
              </div>
              <div className="guided-steps">
                <p><strong>1.</strong> Open any Bitcoin wallet and send exactly the deposit above.</p>
                <p><strong>2.</strong> Or open this payment link: <code className="uri-code">{btcPaymentUri}</code> <CopyButton value={btcPaymentUri} label="Copy link" /></p>
                <p><strong>3.</strong> Bitcoin deposits usually confirm in 10–60 minutes. Swapper polls the order automatically.</p>
                <p className="fine-print">Forgot a refund address? Refunds go back to the sending address — if you sent from an exchange, that may not be yours.</p>
              </div>
            </div>
          ) : null}

          {!blocked && manual && fromAsset.chain === 'hyperliquid' ? (
            <div className="guided-box">
              <div className="guided-steps">
                <p><strong>1.</strong> Hyperliquid deposits are signed spot transfers, not on-chain transactions. Send from the Hyperliquid app/API with your account that holds {fromAsset.ticker}.</p>
                <p><strong>2.</strong> Destination is the deposit address above (a fresh 0x address).</p>
                <p className="warning-text"><strong>Heads up:</strong> Hyperliquid charges 1 USDC for a transfer to a new address, and every Rift deposit address is new — keep at least 1 USDC more than the amount in your account.</p>
              </div>
            </div>
          ) : null}

          {!blocked && manual && fromAsset.chain !== 'bitcoin' && fromAsset.chain !== 'hyperliquid' ? (
            <div className="guided-box">
              <p className="fine-print">
                Use an external wallet on {chainMeta.name}. Check the asset and address before paying.
                If you already paid, attach the transaction instead of sending again.
              </p>
            </div>
          ) : null}

          {!blocked && marker === 'external' && <button type="button" className="btn-brutal btn-primary" disabled={busy || connecting}
            onClick={() => run('Saving...', () => markExternalSent(order))}>I&apos;ve sent my deposit</button>}
          {stepMsg && <p className="deposit-step-msg" role="status">{stepMsg}</p>}
          {prompt && <button type="button" className="btn-brutal" onClick={prompt.abort}>Cancel access</button>}

          {online && !connecting && <div className="manual-attach">
            {!order.trackingOnly && order.status === 'awaiting_deposit' && (!order.depositTx || fromAsset.chain === 'bitcoin') && <>
            <label htmlFor="manual-tx">Already sent? Paste the deposit transaction ID or signature</label>
            <div className="manual-attach-row">
              <input
                id="manual-tx"
                type="text"
                className="field-input"
                value={manualTx}
                disabled={busy}
                maxLength={100}
                autoCapitalize="off"
                onChange={(e) => setManualTx(e.target.value)}
                placeholder={fromAsset.chain === 'solana' ? 'Solana signature…' : fromAsset.chain === 'bitcoin' ? 'Bitcoin txid…' : '0x transaction hash…'}
                spellCheck={false}
                autoComplete="off"
              />
              <button type="button" className="btn-brutal" disabled={busy || !manualTx.trim()} onClick={attachManual}>Attach</button>
            </div>
            <p className="fine-print">A lookup locks further payments, even if Rift has not seen this transaction yet.
              {fromAsset.chain === 'bitcoin' && ' If you bumped the fee, use the replacement txid.'}</p>
            </>}
            <button type="button" className="btn-brutal btn-cyan" disabled={busy}
              onClick={() => run('Checking the order...', () => onPollNow(order.orderId))}>Poll now</button>
            {live && pending && !busy && !order.trackingOnly && !order.depositTx && !submittedTx &&
              order.status === 'awaiting_deposit' &&
              <UnsentCheck key={marker} onConfirm={() => run('Verifying unpaid order...', signal =>
                confirmUnsent(order, marker, () => checkOrder(signal)))} />}
            {pending && <p className="fine-print">If the status does not change, contact Rift support via rift.trade with your order ID.</p>}
          </div>}
        </>
      ) : (
        <p className="deposit-terminal-note">
          {order.status === 'delivered'
            ? 'Rift reports delivery to the destination address.'
            : order.status === 'refunded'
              ? 'This order was refunded to the refund address.'
              : order.status === 'expired'
                ? 'This order expired before any deposit arrived.'
                : order.status === 'underfunded'
                  ? 'Too little arrived to fill this order. Contact Rift support from rift.trade if you need help.'
                  : 'This order is frozen and needs an operator. Contact Rift support from rift.trade.'}
        </p>
      )}
    </motion.section>
  );
}
