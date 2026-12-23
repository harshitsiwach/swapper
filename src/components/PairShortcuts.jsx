import React, { useState } from 'react';
import { CHAIN_META, getAssetById } from '../lib/assets.js';
import { savedPairs } from '../lib/shortcuts.js';
import { STORAGE_KEYS } from '../lib/store.js';
import { useLocal } from '../lib/useLocal.js';
import { TokenBadge } from './Icon.jsx';
import { Sheet } from './Sheet.jsx';

const starters = [
  { from: 'ethereum.eth', to: 'base.usdc' },
  { from: 'base.usdc', to: 'solana.sol' },
  { from: 'solana.sol', to: 'bitcoin.btc' },
];

function PairAsset({ id }) {
  const asset = getAssetById(id);
  return <span className="pair-asset">
    <TokenBadge asset={asset} size={30} />
    <span>{asset.ticker}<small>{CHAIN_META[asset.chain].name}</small></span>
  </span>;
}

export function PairShortcuts({ from, to, onSelect, busy }) {
  const [open, setOpen] = useState(false);
  const library = useLocal(STORAGE_KEYS.pairs, savedPairs, []);
  const pairs = library.value ?? [];
  const saved = pairs.find(pair => pair.from === from.id && pair.to === to.id);
  const remove = pair => library.save(pairs.filter(p => p !== pair));
  const label = saved ? 'Remove saved pair' : 'Save pair';
  return <>
    <div className="swap-heading">
      <h1>Swap</h1>
      <button type="button" className="mini-action" disabled={busy} aria-haspopup="dialog" onClick={() => setOpen(true)}>
        Pairs{pairs.length > 0 && <b>{pairs.length}</b>} <span aria-hidden="true">&#9662;</span>
      </button>
      {!from.custom && !to.custom && <button type="button" className="mini-action star-button"
        aria-pressed={!!saved} aria-label={label} title={label} disabled={busy || !library.value}
        onClick={() => saved ? remove(saved) : library.save([{ from: from.id, to: to.id }, ...pairs])}>
        <span aria-hidden="true">{saved ? <>&#9733;</> : <>&#9734;</>}</span>
        <span>{saved ? 'Saved' : 'Save pair'}</span>
      </button>}
    </div>
    {library.error && !open && <p className="field-error" role="alert">{library.error}</p>}
    {open && <Sheet title="Swap pairs" onClose={() => setOpen(false)}>
      <p>Choose a pair, then enter an amount. Only the tokens and networks are saved on this device.</p>
      {library.error && <p className="field-error" role="alert">{library.error}</p>}
      {pairs.length > 0 && <h3>Saved pairs</h3>}
      {!pairs.length && <p className="fine-print">Star a registered pair on Swap to pin it here.</p>}
      {[pairs, starters].map((group, i) => <React.Fragment key={i}>
        {i === 1 && <h3>Quick picks</h3>}
        {group.map(pair => <div key={pair.from + ':' + pair.to} className="pair-row">
          <button type="button" className="pair-choice" onClick={() => { setOpen(false); onSelect(pair); }}>
            <PairAsset id={pair.from} /><span aria-hidden="true">&rarr;</span><PairAsset id={pair.to} />
          </button>
          {i === 0 && <button className="mini-action" type="button" aria-label={`Remove ${pair.from} to ${pair.to}`}
            onClick={() => remove(pair)}>&times;</button>}
        </div>)}
      </React.Fragment>)}
    </Sheet>}
  </>;
}
