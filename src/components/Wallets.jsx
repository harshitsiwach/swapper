import React, { useState } from 'react';
import { CHAIN_META } from '../lib/assets.js';
import { getEvmChain } from '../lib/chains.js';
import { browserEvmWallets, walletConnectConfigured } from '../lib/wallets/evm.js';
import { privyAppId } from '../lib/wallets/privy.js';
import { browserSolanaWallets } from '../lib/wallets/solana-provider.js';
import { Sheet } from './Sheet.jsx';
import { NetworkBadge } from './Icon.jsx';

function Connected({ wallet, disconnect }) {
  const [status, setStatus] = useState('');
  async function copy() {
    try {
      await navigator.clipboard.writeText(wallet.address);
      setStatus('Address copied.');
    } catch { setStatus('Select and copy the address above.'); }
  }
  return <>
    <code className="wallet-address">{wallet.address}</code>
    <div className="sheet-actions">
      <button type="button" className="btn-brutal btn-small" onClick={copy}>Copy address</button>
      {!wallet.privy && <button type="button" className="btn-brutal btn-small" onClick={disconnect}>Disconnect</button>}
    </div>
    {status && <small role="status">{status}</small>}
  </>;
}

function walletBrowserLinks(solana) {
  const { protocol, origin, host, hostname } = window.location;
  if (protocol !== 'https:' || !hostname.includes('.') || /(?:\.local|\.localhost|\.\d+)$/.test(hostname)) return [];
  // Open a clean chooser in the wallet, not the current URL, order, or login callback.
  if (!solana) return [['MetaMask', `https://link.metamask.io/dapp/${host}/wallets`]];
  const path = `${encodeURIComponent(`${origin}/wallets`)}?ref=${encodeURIComponent(origin)}`;
  return [
    ['Phantom', `https://phantom.com/ul/browse/${path}`],
    ['Solflare', `https://solflare.com/ul/v1/browse/${path}`],
    ['Backpack', `https://backpack.app/ul/v1/browse/${path}`],
  ];
}

function ExternalWallets({ network, online, connect, canBrowse }) {
  const [choices, setChoices] = useState(null);
  const solana = network === 'solana';
  const relay = !solana && walletConnectConfigured();
  const label = solana ? 'Solana browser wallet' : 'Browser wallet';
  const missing = choices?.length === 0;
  const mobile = navigator.maxTouchPoints > 0 || window.matchMedia('(pointer: coarse)').matches ||
    /Android|iPhone|iPad/i.test(navigator.userAgent);
  const links = online && canBrowse && mobile && (missing || (solana && !choices)) ? walletBrowserLinks(solana) : [];

  function discover() {
    const wallets = solana ? browserSolanaWallets() : browserEvmWallets();
    if (wallets.length === 1) connect(wallets[0].id, network, wallets[0].provider);
    else setChoices(wallets);
  }

  return <>
    <div className="sheet-actions">
      {relay && <button type="button" className="btn-brutal btn-small btn-cyan" disabled={!online}
        onClick={() => connect('walletconnect', network)}>WalletConnect</button>}
      <button type="button" className="btn-brutal btn-small btn-primary" disabled={!online}
        onClick={discover}>{label}</button>
    </div>
    {missing ? <p className="field-error" role="alert">
      No {solana ? 'Solana' : 'EVM'} wallet found in this browser. {relay ? 'Try WalletConnect or unlock your extension.' :
        links.length ? 'Choose an app below.' : 'Use a supported wallet browser or extension.'}
    </p> : choices ? <>
      <p role="status">Choose the extension to connect:</p>
      <div className="sheet-actions">
        {choices.map(({ id, name, provider }) => <button key={id} type="button" disabled={!online}
          className="btn-brutal btn-small" onClick={() => connect(id, network, provider)}>{name}</button>)}
      </div>
    </> : !links.length && <p className="fine-print">
      {relay && 'WalletConnect opens a phone app or QR code. '}
      {solana ? 'Use a Phantom, Solflare or Backpack extension or wallet browser.' : 'Browser wallet requires an extension or wallet browser.'}
    </p>}
    {!!links.length && <>
      <p className="fine-print">Open Swapper in an app, then tap <strong>{label}</strong> there.
        This browser's history stays here.</p>
      <div className="sheet-actions">
        {links.map(([name, url]) => <a key={name} className="btn-brutal btn-small" href={url}
          rel="noopener noreferrer" target="_blank" aria-label={`Open in ${name}`}>{name}</a>)}
      </div>
    </>}
  </>;
}

export function Wallets({ chain, evmWallet, solanaWallet, online, connect, disconnect, restoring, cancelRestore, onClose,
  canBrowse, error }) {
  if (restoring) return <Sheet title="Wallets" onClose={onClose}>
    <p role="status">Verifying your Privy session...</p>
    <button type="button" className="btn-brutal" onClick={cancelRestore}>Stop waiting</button>
  </Sheet>;
  const network = getEvmChain(chain) ? chain : 'ethereum';
  const name = CHAIN_META[network].name;
  const mismatch = evmWallet && evmWallet.chainId !== getEvmChain(network).id;
  const embedded = !!evmWallet?.privy;
  const external = !embedded && (evmWallet || solanaWallet);
  const evm = <section className="sheet-section" key="evm">
    <h3><NetworkBadge chain={network} size={24} /> EVM &middot; {name}</h3>
    {evmWallet ? <>
      <p>{embedded ? 'Privy' : evmWallet.walletConnect ? 'WalletConnect' : evmWallet.providerName || 'Browser wallet'} / Chain {evmWallet.chainId}</p>
      {mismatch && (evmWallet.walletConnect ?
        <p className="warning-text">Switch to {name} in your wallet, or disconnect and pair again on {name}.</p> :
        <button type="button" disabled={!online} className="btn-brutal btn-small btn-primary"
          onClick={() => connect(embedded ? 'privy' : evmWallet.connection, network, evmWallet.provider)}>Switch to {name}</button>)}
      <Connected wallet={evmWallet} disconnect={() => disconnect('evm')} />
    </> : <ExternalWallets {...{ network, online, connect, canBrowse }} />}
  </section>;
  const sol = <section className="sheet-section" key="solana">
    <h3><NetworkBadge chain="solana" size={24} /> Solana</h3>
    {solanaWallet ? <>
      <p>{solanaWallet.providerName}</p>
      <Connected wallet={solanaWallet} disconnect={() => disconnect('solana')} />
    </> : <ExternalWallets network="solana" {...{ online, connect, canBrowse }} />}
  </section>;
  return <Sheet title="Wallets" onClose={onClose}>
    <p>Connect to share your address and network. Deposits need separate approval.</p>
    {error && <p className="field-error" role="alert">{error}</p>}
    {!online && <p className="info-strip" role="status">Reconnect to use a wallet.</p>}
    {privyAppId && <section className="privy-card">
      <h3>{embedded ? 'Privy connected' : 'One sign-in, two wallets'}</h3>
      {embedded ? <>
        <p>Sign out to use an external wallet. Your orders stay on this device.</p>
        <button type="button" className="btn-brutal btn-small" onClick={() => disconnect('privy')}>Sign out of Privy</button>
      </> : external ? <p>Disconnect your external wallets first to use Privy.</p> : <>
        <p>Use email for EVM and Solana. This won't import another wallet.</p>
        <button type="button" className="btn-brutal btn-primary" disabled={!online}
          onClick={() => connect('privy', network)}>Continue with Privy</button>
      </>}
    </section>}
    {chain === 'solana' ? [sol, evm] : [evm, sol]}
    <p className="fine-print">No wallet needed for quotes. Public RPCs see your address when checking balances.
      {!embedded && ' Disconnecting stops automatic reconnection. Manage site permissions in your wallet.'}</p>
  </Sheet>;
}
