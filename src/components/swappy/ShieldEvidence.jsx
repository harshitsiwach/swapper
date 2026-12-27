import React from 'react';
import { extensionNotes } from '../../lib/shield.js';

function Authority({ label, feed, chain }) {
  return <tr>
    <th scope="row">{label}</th>
    <td className={feed === 'Active' ? 'down' : ''}>{feed}</td>
    <td className={chain === 'Active' ? 'down' : ''}>{chain ?? 'Unknown'}</td>
  </tr>;
}

export function ShieldEvidence({ row, reading }) {
  return <>
    <table className="shield-table" aria-label="Token authorities by source">
      <thead><tr><th scope="col">Authority</th><th scope="col">Jupiter</th><th scope="col">Solana</th></tr></thead>
      <tbody>
        <Authority label="Mint" feed={row.mintControl} chain={reading?.mintControl} />
        <Authority label="Freeze" feed={row.freezeControl} chain={reading?.freezeControl} />
      </tbody>
    </table>
    {reading && <div className="shield-supply">
      <small>{[reading.program, `${reading.decimals} decimals`, reading.metadata].filter(Boolean).join(' / ')}</small>
      <span>Mint supply: <b>{reading.supply} <bdi>{row.symbol}</bdi></b></span>
    </div>}
    <small>Minting can increase supply. Freezing can stop transfers. Neither verification nor disabled controls guarantee safety.</small>
    {reading?.conflict && <p className="radar-warning">Sources disagree. The checks may have been taken at different times.</p>}
    {reading?.extensions.map(name => <p key={name} className="shield-note">{extensionNotes[name]}</p>)}
  </>;
}
