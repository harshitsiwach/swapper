import React from 'react';
import { toolDirectory } from '../../lib/intelligence.js';

function ToolDirectory({ fill }) {
  if (!toolDirectory.length) return <p role="alert">The tool list is unavailable. Try an example in Ask Swappy.</p>;
  return <section className="sw-block" aria-label="Swappy tools">
    <h2>Swappy tools</h2>
    <p className="sw-callout">I can help you research, practice and prepare swaps. I can&rsquo;t place orders, sign or move funds.</p>
    <p>Agents only simulate trades. I can&rsquo;t predict prices or guarantee profits. Never enter a private key or recovery phrase.</p>
    <p>Using an example only fills the editor. Review it before asking.</p>
    {[true, false].map(editable => {
      const items = toolDirectory.filter(tool => !!tool.command === editable);
      return <div className="sw-tool-list" key={String(editable)}>
        <h3>{editable ? 'Editable commands' : 'Guides only'} ({items.length})</h3>
        {items.map(({ id, title, detail, command }) => <details key={id} name="swappy-tools" onToggle={e => {
          if (e.currentTarget.open) e.currentTarget.scrollIntoView({ block: 'nearest' });
        }}>
          <summary>{title}</summary>
          <p>{detail}</p>
          {command && <button type="button" className="sw-primary" onClick={() => fill(command)}>
            Use &ldquo;{command}&rdquo;
          </button>}
        </details>)}
      </div>;
    })}
  </section>;
}

export function Help({ tools, limits, clarify, fill, go, edit }) {
  if (limits) return <section className="sw-block" aria-label="Swappy limits">
    <h2>Swappy&rsquo;s limits</h2>
    <p className="sw-callout">I can&rsquo;t predict prices, promise profits, pick trades or trade for you.</p>
    <p>You can lose money trading. Keep money for rent and bills out of trades.</p>
    <p>Practice uses virtual funds. Its results don&rsquo;t predict future returns.</p>
  </section>;
  if (clarify) return <section className="sw-block" aria-label="Clarify request">
    <h2>Which task did you mean?</h2>
    <p>Name one task or choose a tool. A chat reply can&rsquo;t approve or repeat a payment.</p>
    <div className="sw-actions">
      <button type="button" className="sw-primary" onClick={edit}>Edit request</button>
      <button type="button" onClick={() => go({ page: 'help', tools: true })}>Browse Swappy tools</button>
    </div>
  </section>;
  if (tools) return <ToolDirectory fill={fill} />;
  return <section className="sw-block">
    <h2>Swap help</h2>
    <p className="sw-callout">A quote is an estimate. Creating an order reserves an address. Only a deposit moves funds.</p>
    <button type="button" onClick={() => go({ page: 'help', tools: true })}>What can Swappy do?</button>
    <details open>
      <summary>Where is my swap?</summary>
      <p>Open Profile &gt; <a href="#activity">Activity</a> for the last saved status. Return there to resume checks.
        If the order is missing, choose Recover a swap and enter the order ID or deposit transaction.
        Check the full recipient and date before tracking it.</p>
    </details>
    <details>
      <summary>How do I connect a wallet?</summary>
      <p>Choose the sending network on Swap, then open <a href="#wallets" aria-haspopup="dialog">Wallets</a>.
        Choose Privy where available to sign in by email and use both EVM and Solana wallets.
        For an existing EVM wallet, use a browser wallet or WalletConnect. For external Solana, open Swapper in a supported wallet browser
        or use an extension. You can also pay externally after review. Connecting never approves a deposit.</p>
    </details>
    <details>
      <summary>My wallet closed or declined</summary>
      <p>Check wallet history, pending approvals and the explorer. A submitted request is not proof of delivery.
        If you sent a transfer, attach its transaction in Activity and wait. An empty lookup is not proof of failure.
        Recheck an unpaid order only when nothing was sent or is pending. Never pay twice.</p>
    </details>
    <details>
      <summary>Which token, network and address?</summary>
      <p>Use the exact sending asset and network in the order. The recipient belongs on the receiving network.
        The refund address belongs on the sending network. Bare 0x addresses don't identify a network.
        Choose an address you control, especially when paying from an exchange.</p>
    </details>
    <details>
      <summary>Why did the estimate change?</summary>
      <p>Rift re-prices when it executes. The delivery cost is already deducted. Network gas, wallet adjustments
        and any new Solana token account rent are separate. Only approve a transfer whose amount, chain and address you checked.</p>
    </details>
    <details>
      <summary>Expired, refunded, underfunded or frozen?</summary>
      <p>Never pay an expired order or top up a problem order. A refund is in the sending asset.
        For a frozen, underfunded or missing transfer, contact support through <a href="https://www.rift.trade"
          rel="noreferrer" target="_blank">rift.trade</a>. Share your order ID only with trusted support.</p>
    </details>
    <details>
      <summary>Did my prediction move money?</summary>
      <p>No. In <a href="#predictions">Predictions</a>, My picks records paper trades on this device.
        Check result waits for Polymarket to confirm the winning outcome.
        Open on Polymarket checks your region using your IP address. Only Polymarket can place a real order
        after you review it there.</p>
    </details>
    <details>
      <summary>Using the installed app offline</summary>
      <p>Practice and saved activity are available after setup. Quotes, order updates, price checks and payments need a connection.
        An installed app and browser may have separate storage. Keep a private copy of each order ID.</p>
    </details>
    <small>Swapper never needs your recovery phrase or private key.</small>
    <div className="sw-actions"><a href="#practice">Try a practice swap</a><a href="#swap">Return to Swap</a></div>
  </section>;
}
