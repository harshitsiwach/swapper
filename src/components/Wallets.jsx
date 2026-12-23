import React, { useState } from 'react';
import { CHAIN_META } from '../lib/assets.js';
import { getEvmChain } from '../lib/chains.js';
import { walletConnectConfigured } from '../lib/wallets/evm.js';
import { privyAppId } from '../lib/wallets/privy.js';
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

export function Wallets({ chain, evmWallet, solanaWallet, online, connect, disconnect, restoring, cancelRestore, onClose }) {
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
      <p>{embedded ? 'Privy' : evmWallet.walletConnect ? 'WalletConnect' : 'Browser wallet'} / Chain {evmWallet.chainId}</p>
      {mismatch && (evmWallet.walletConnect ?
        <p className="warning-text">Switch to {name} in your wallet, or disconnect and pair again on {name}.</p> :
        <button type="button" disabled={!online} className="btn-brutal btn-small btn-primary"
          onClick={() => connect(embedded ? 'privy' : 'injected', network)}>Switch to {name}</button>)}
      <Connected wallet={evmWallet} disconnect={() => disconnect('evm')} />
    </> : <>
      <div className="sheet-actions">
        <button type="button" className="btn-brutal btn-small btn-primary" disabled={!online}
          onClick={() => connect('injected', network)}>Browser wallet</button>
        {walletConnectConfigured() && <button type="button" className="btn-brutal btn-small btn-cyan" disabled={!online}
          onClick={() => connect('walletconnect', network)}>WalletConnect</button>}
      </div>
      <p className="fine-print">Browser wallet requires an extension or a wallet browser.</p>
    </>}
  </section>;
  const sol = <section className="sheet-section" key="solana">
    <h3><NetworkBadge chain="solana" size={24} /> Solana</h3>
    {solanaWallet ? <>
      <p>{solanaWallet.providerName}</p>
      <Connected wallet={solanaWallet} disconnect={() => disconnect('solana')} />
    </> : <>
      <button type="button" disabled={!online} className="btn-brutal btn-small btn-primary"
        onClick={() => connect('solana', 'solana')}>Solana browser wallet</button>
      <p className="fine-print">Use a Phantom, Solflare or Backpack extension or wallet browser.</p>
    </>}
  </section>;
  return <Sheet title="Wallets" onClose={onClose}>
    <p>Connecting lets Swapper read your address and network. A deposit always needs separate approval.</p>
    {!online && <p className="info-strip" role="status">Reconnect to use a wallet.</p>}
    {privyAppId && <section className="privy-card">
      <h3>{embedded ? 'Privy connected' : 'One sign-in, two wallets'}</h3>
      {embedded ? <>
        <p>Sign out to disconnect both accounts. Your orders stay on this device.</p>
        <button type="button" className="btn-brutal btn-small" onClick={() => disconnect('privy')}>Sign out of Privy</button>
      </> : external ? <p>Disconnect your external wallets first to use Privy.</p> : <>
        <p>Use an email code to open or create your EVM and Solana wallets. This won't import funds from another wallet.</p>
        <button type="button" className="btn-brutal btn-primary" disabled={!online}
          onClick={() => connect('privy', network)}>Continue with Privy</button>
      </>}
    </section>}
    {chain === 'solana' ? [sol, evm] : [evm, sol]}
    <p className="fine-print">No wallet needed for quotes. Public RPCs see your address when checking balances.
      {!embedded && ' Disconnecting stops automatic reconnection. Manage site permissions in your wallet.'}</p>
  </Sheet>;
}
