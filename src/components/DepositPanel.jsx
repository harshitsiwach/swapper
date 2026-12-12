import React, { useState } from 'react';
import { motion } from 'framer-motion';
import { QRCodeSVG } from 'qrcode.react';
import { formatAmountDisplay } from '../lib/amount.js';
import { CHAIN_META, depositModeFor } from '../lib/assets.js';
import { sendEvmDeposit } from '../lib/wallets/evm.js';
import { sendSolanaDeposit } from '../lib/wallets/solana.js';
import { TokenBadge } from './Icon.jsx';

function CopyButton({ value, label = 'Copy' }) {
  const [copied, setCopied] = useState(false);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      setTimeout(() => setCopied(false), 1400);
    } catch {
      setCopied(false);
    }
  };
  return (
    <button type="button" className="btn-brutal btn-small" onClick={copy}>
      {copied ? 'Copied ✓' : label}
    </button>
  );
}

function AddressRow({ label, value }) {
  return (
    <div className="deposit-address-row">
      <span className="deposit-address-label">{label}</span>
      <code className="deposit-address-value" title={value}>{value}</code>
      <CopyButton value={value} />
    </div>
  );
}

export function DepositPanel({
  order, fromAsset, evmWallet, solanaWallet,
  onConnectEvm, onConnectSolana, onDepositSent, onAttachTx, onPollNow, onToast, onClose,
}) {
  const [busy, setBusy] = useState(false);
  const [stepMsg, setStepMsg] = useState('');
  const [manualTx, setManualTx] = useState('');
  const [confirmSend, setConfirmSend] = useState(false);

  if (!order || !fromAsset) return null;
  const mode = depositModeFor(fromAsset);
  const chainMeta = CHAIN_META[fromAsset.chain];
  const terminal = ['delivered', 'refunded', 'expired', 'frozen', 'underfunded'].includes(order.status);
  const amountIn = order.amountIn ?? order.amount_in;

  const runSend = async (kind) => {
    setBusy(true);
    setStepMsg('');
    try {
      const onStep = (m) => setStepMsg(m);
      let result;
      if (kind === 'evm') {
        result = await sendEvmDeposit({ asset: fromAsset, depositAddress: order.depositAddress, amountIn, onStep });
        onDepositSent(order.localId, result.hash, result.explorerUrl);
        onToast({ type: 'success', message: 'Deposit sent! Rift is on it.' });
      } else {
        result = await sendSolanaDeposit({ asset: fromAsset, depositAddress: order.depositAddress, amountIn, onStep });
        onDepositSent(order.localId, result.signature, result.explorerUrl);
        onToast({ type: 'success', message: 'Deposit sent! Rift is on it.' });
      }
      setConfirmSend(false);
    } catch (e) {
      onToast({ type: 'error', message: e?.message ?? 'Deposit failed' });
      setStepMsg('');
    } finally {
      setBusy(false);
    }
  };

  const attachManual = async () => {
    const tx = manualTx.trim();
    if (!tx || busy) return;
    setBusy(true);
    try {
      const ok = await onAttachTx(order, tx);
      if (ok) setManualTx('');
    } finally {
      setBusy(false);
    }
  };

  const btcPaymentUri = fromAsset.chain === 'bitcoin'
    ? `bitcoin:${order.depositAddress}?amount=${amountIn}`
    : null;

  return (
    <motion.section
      id="deposit-panel"
      className="panel deposit-panel"
      aria-label="Send deposit"
      initial={{ opacity: 0, y: 16 }}
      animate={{ opacity: 1, y: 0 }}
      exit={{ opacity: 0, y: 16 }}
    >
      <div className="panel-head-row">
        <h3 className="panel-title"><span className="sticker sticker-lime">SEND THE DEPOSIT</span></h3>
        {onClose ? (
          <button type="button" className="btn-brutal btn-icon btn-small" onClick={onClose} aria-label="Close deposit panel">✕</button>
        ) : null}
      </div>

      <div className="deposit-summary">
        <TokenBadge asset={fromAsset} size={40} />
        <p>
          Send <strong>{formatAmountDisplay(amountIn, 8)} {fromAsset.ticker}</strong> on{' '}
          <strong>{chainMeta?.name}</strong> — only that asset on that chain counts.
          {mode !== 'guided' ? '' : ' Use any wallet or exchange withdrawal.'}
          {' '}Deadline: <strong>{order.depositDeadline ? new Date(order.depositDeadline).toLocaleString() : '—'}</strong>
        </p>
      </div>

      <AddressRow label="Deposit address" value={order.depositAddress} />

      {order.depositTx ? (
        <p className="deposit-tx-line">
          Deposit tx: <code>{order.depositTx}</code>
          {order.depositTxUrl ? <> · <a href={order.depositTxUrl} target="_blank" rel="noreferrer">view</a></> : null}
        </p>
      ) : null}

      {!terminal ? (
        <>
          {mode === 'evm' ? (
            <div className="deposit-actions">
              {!evmWallet?.address ? (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={() => onConnectEvm(fromAsset.chain)}>
                  Connect EVM wallet
                </button>
              ) : (
                <>
                  <p className="fine-print">Connected: <code>{evmWallet.address.slice(0, 6)}…{evmWallet.address.slice(-4)}</code> on {chainMeta?.name}</p>
                  {!confirmSend ? (
                    <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={() => setConfirmSend(true)}>
                      Send deposit from wallet →
                    </button>
                  ) : (
                    <div className="confirm-send-box">
                      <p>
                        <strong>Final check:</strong> this sends {formatAmountDisplay(amountIn, 8)} {fromAsset.ticker} from your wallet to{' '}
                        <code>{order.depositAddress.slice(0, 10)}…</code> on {chainMeta?.name}. Transfers can&apos;t be undone.
                      </p>
                      <div className="modal-actions">
                        <button type="button" className="btn-brutal" disabled={busy} onClick={() => setConfirmSend(false)}>Go back</button>
                        <button type="button" className="btn-brutal btn-danger btn-grow" disabled={busy} onClick={() => runSend('evm')}>
                          {busy ? 'Sending…' : 'Yes, send it'}
                        </button>
                      </div>
                    </div>
                  )}
                </>
              )}
            </div>
          ) : null}

          {mode === 'solana' ? (
            <div className="deposit-actions">
              {!solanaWallet?.address ? (
                <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={onConnectSolana}>
                  Connect Solana wallet
                </button>
              ) : (
                <>
                  <p className="fine-print">Connected: <code>{solanaWallet.address.slice(0, 6)}…{solanaWallet.address.slice(-4)}</code> ({solanaWallet.providerName})</p>
                  {!confirmSend ? (
                    <button type="button" className="btn-brutal btn-primary btn-grow" disabled={busy} onClick={() => setConfirmSend(true)}>
                      Send deposit from wallet →
                    </button>
                  ) : (
                    <div className="confirm-send-box">
                      <p>
                        <strong>Final check:</strong> this sends {formatAmountDisplay(amountIn, 8)} {fromAsset.ticker} from your wallet to the deposit address on Solana. Transfers can&apos;t be undone.
                      </p>
                      <div className="modal-actions">
                        <button type="button" className="btn-brutal" disabled={busy} onClick={() => setConfirmSend(false)}>Go back</button>
                        <button type="button" className="btn-brutal btn-danger btn-grow" disabled={busy} onClick={() => runSend('solana')}>
                          {busy ? 'Sending…' : 'Yes, send it'}
                        </button>
                      </div>
                    </div>
                  )}
                </>
              )}
            </div>
          ) : null}

          {mode === 'guided' && fromAsset.chain === 'bitcoin' ? (
            <div className="guided-box">
              <div className="guided-qr">
                <QRCodeSVG value={btcPaymentUri} size={168} bgColor="#fffdf5" fgColor="#141414" />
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

          {mode === 'guided' && fromAsset.chain === 'hyperliquid' ? (
            <div className="guided-box">
              <div className="guided-steps">
                <p><strong>1.</strong> Hyperliquid deposits are signed spot transfers, not on-chain transactions. Send from the Hyperliquid app/API with your account that holds {fromAsset.ticker}.</p>
                <p><strong>2.</strong> Destination is the deposit address above (a fresh 0x address).</p>
                <p className="warning-text"><strong>Heads up:</strong> Hyperliquid charges 1 USDC for a transfer to a new address, and every Rift deposit address is new — keep at least 1 USDC more than the amount in your account.</p>
              </div>
            </div>
          ) : null}

          {mode === 'guided' && fromAsset.chain !== 'bitcoin' && fromAsset.chain !== 'hyperliquid' ? (
            <div className="guided-box">
              <p className="fine-print">
                This token isn&apos;t in Swapper&apos;s built-in deposit registry, so send the deposit from an external wallet
                (MetaMask/Phantom/exchange) to the address above, then attach the transaction below.
                Tip: add the token as a custom asset with its contract + decimals to enable in-app deposits next time.
              </p>
            </div>
          ) : null}

          {stepMsg ? <p className="deposit-step-msg" role="status">{stepMsg}</p> : null}

          <div className="manual-attach">
            <label htmlFor="manual-tx">Already sent? Paste the transaction hash/txid/signature</label>
            <div className="manual-attach-row">
              <input
                id="manual-tx"
                className="field-input"
                value={manualTx}
                onChange={(e) => setManualTx(e.target.value)}
                placeholder={fromAsset.chain === 'solana' ? 'Solana signature…' : fromAsset.chain === 'bitcoin' ? 'Bitcoin txid…' : '0x transaction hash…'}
                spellCheck={false}
                autoComplete="off"
              />
              <button type="button" className="btn-brutal" disabled={busy || !manualTx.trim()} onClick={attachManual}>Attach</button>
              <button type="button" className="btn-brutal btn-cyan" disabled={busy} onClick={() => onPollNow(order.orderId)}>Poll now</button>
            </div>
            <p className="fine-print">Attaching looks the order up by its deposit transaction and starts tracking it.</p>
          </div>
        </>
      ) : (
        <p className="deposit-terminal-note">
          {order.status === 'delivered'
            ? `Delivered! ${formatAmountDisplay(order.amountOut, 8)} landed at your destination.`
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
