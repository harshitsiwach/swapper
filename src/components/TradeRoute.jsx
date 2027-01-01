import React from 'react';
import { CHAIN_META, getAssetById, parseAssetId } from '../lib/assets.js';
import { NetworkBadge, VenueBadge } from './Icon.jsx';

export function assetLabel(id) {
  const { chain, asset } = parseAssetId(id);
  const ticker = getAssetById(id)?.ticker ?? (/^[A-Za-z0-9]{2,12}$/.test(asset) ?
    asset.toUpperCase() : `${asset.slice(0, 5)}…${asset.slice(-4)}`);
  return `${ticker} · ${CHAIN_META[chain]?.name ?? chain}`;
}

export function TradeRoute({ route, to, label = 'Trade route' }) {
  return <ol className="quoted-route" aria-label={label}>
    {route.map((step, index) => step.type === 'delivery' ?
      <li key={index}>
        <NetworkBadge chain={parseAssetId(to).chain} size={24} />
        <strong>Delivery</strong>
        <span title={to}>{assetLabel(to)}</span>
      </li> :
      <li key={index}>
        <VenueBadge venue={step.venue} size={24} />
        <strong>{step.venue.replaceAll('_', ' ').replace(/\bcctp\b/i, 'CCTP')}</strong>
        <span title={`${step.from} → ${step.to}`}>{assetLabel(step.from)} &rarr; {assetLabel(step.to)}</span>
      </li>)}
  </ol>;
}

export function OrderRoute({ order }) {
  if (!order.quotedRoute) return <p className="fine-print">
    {assetLabel(order.fromId)} &rarr; {assetLabel(order.toId)}. Original venues unavailable.
  </p>;
  return <div className="order-route">
    <strong>Originally quoted route</strong>
    <TradeRoute route={order.quotedRoute} to={order.toId} label="Originally quoted route" />
    <small>Rift can change the route at execution.</small>
  </div>;
}
