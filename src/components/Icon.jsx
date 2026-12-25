import React, { useState } from 'react';
import {
  TokenETH, TokenBTC, TokenSOL, TokenUSDC, TokenUSDT, TokenBNB, TokenPOL, TokenHYPE,
  TokenMNT, TokenXPL,
  NetworkEthereum, NetworkBase, NetworkArbitrumOne, NetworkPolygon,
  NetworkBinanceSmartChain, NetworkSolana, NetworkBitcoin, NetworkInk,
  NetworkMantle, NetworkGnosis, NetworkFraxtal, NetworkPlasma, NetworkRobinhood,
} from '@web3icons/react';
import { CHAIN_META, iconNetworkForChain } from '../lib/assets.js';

const lazyIcon = name => React.lazy(async () => ({ default: (await import('@web3icons/react/dynamic'))[name] }));
const TokenIcon = lazyIcon('TokenIcon');
const NetworkIcon = lazyIcon('NetworkIcon');
const ExchangeIcon = lazyIcon('ExchangeIcon');

// Tree-shakable static icons for the majors (verified against the package).
const STATIC_TOKENS = {
  ETH: TokenETH, BTC: TokenBTC, SOL: TokenSOL, USDC: TokenUSDC, USDT: TokenUSDT,
  BNB: TokenBNB, POL: TokenPOL, HYPE: TokenHYPE, MNT: TokenMNT,
  XPL: TokenXPL, WETH: TokenETH,
};

export const STATIC_NETWORKS = {
  ethereum: NetworkEthereum,
  base: NetworkBase,
  arbitrum: NetworkArbitrumOne,
  polygon: NetworkPolygon,
  bsc: NetworkBinanceSmartChain,
  solana: NetworkSolana,
  bitcoin: NetworkBitcoin,
  ink: NetworkInk,
  mantle: NetworkMantle,
  gnosis: NetworkGnosis,
  fraxtal: NetworkFraxtal,
  plasma: NetworkPlasma,
  robinhood: NetworkRobinhood,
};

/** Dynamic web3icons components must never crash the app on an unknown icon. */
class IconBoundary extends React.Component {
  constructor(props) {
    super(props);
    this.state = { failed: false };
  }

  static getDerivedStateFromError() {
    return { failed: true };
  }

  componentDidCatch() {
    // Intentionally silent: the letter-tile fallback renders instead.
  }

  render() {
    if (this.state.failed || navigator.onLine === false) return this.props.fallback ?? null;
    return <React.Suspense fallback={this.props.fallback}>{this.props.children}</React.Suspense>;
  }
}

function LetterTile({ label, seed, size, className = '' }) {
  const text = String(label ?? '?').replace(/[^A-Za-z0-9]/g, '').slice(0, 2).toUpperCase() || '?';
  const hue = [...String(seed ?? text)].reduce((acc, ch) => acc + ch.charCodeAt(0), 0) % 360;
  return (
    <span
      className={`icon-tile ${className}`}
      style={{
        width: size,
        height: size,
        background: `hsl(${hue} 90% 62%)`,
        fontSize: Math.max(9, Math.round(size * 0.34)),
      }}
      aria-hidden="true"
    >
      {text}
    </span>
  );
}

/**
 * Token icon for a registry asset (or { ticker, iconSymbol, address, chain }).
 * Order: static branded icon -> dynamic TokenIcon (by address+network, then
 * symbol) -> letter tile fallback.
 */
export function TokenBadge({ asset, size = 40, className = '' }) {
  const [dynamicFailed, setDynamicFailed] = useState(false);
  if (!asset) return <LetterTile label="?" seed="?" size={size} className={className} />;

  const symbol = (asset.iconSymbol ?? asset.ticker ?? '').toUpperCase();
  const StaticIcon = STATIC_TOKENS[symbol];
  if (StaticIcon) {
    return (
      <span className={`icon-badge ${className}`} style={{ width: size, height: size }}>
        <StaticIcon size={size} variant="branded" />
      </span>
    );
  }

  const canDynamicAddress = Boolean(asset.address) && !dynamicFailed;
  const network = asset.address ? iconNetworkForChain(asset.chain) : null;

  try {
    if (canDynamicAddress) {
      return (
        <span className={`icon-badge ${className}`} style={{ width: size, height: size }}>
          <IconBoundary fallback={<LetterTile label={asset.ticker} seed={asset.id} size={size} />}>
            <TokenIcon
              address={asset.address}
              network={network}
              size={size}
              variant="branded"
              fallback={<LetterTile label={asset.ticker} seed={asset.id} size={size} />}
            />
          </IconBoundary>
        </span>
      );
    }
    if (symbol && /^[A-Z0-9]{2,10}$/.test(symbol) && !dynamicFailed) {
      return (
        <span className={`icon-badge ${className}`} style={{ width: size, height: size }}>
          <IconBoundary fallback={<LetterTile label={asset.ticker} seed={asset.id} size={size} />}>
            <TokenIcon
              symbol={symbol.toLowerCase()}
              size={size}
              variant="branded"
              fallback={<LetterTile label={asset.ticker} seed={asset.id} size={size} />}
            />
          </IconBoundary>
        </span>
      );
    }
  } catch {
    setDynamicFailed(true);
  }
  return <LetterTile label={asset.ticker} seed={asset.id} size={size} className={className} />;
}

/** Network/chain icon for a Rift chain name. */
export function NetworkBadge({ chain, size = 28, className = '' }) {
  const key = String(chain ?? '').toLowerCase();
  const StaticIcon = STATIC_NETWORKS[key];
  if (StaticIcon) {
    return (
      <span className={`icon-badge ${className}`} style={{ width: size, height: size }}>
        <StaticIcon size={size} variant="branded" />
      </span>
    );
  }
  const meta = CHAIN_META[key];
  return (
    <span className={`icon-badge ${className}`} style={{ width: size, height: size }}>
      <IconBoundary fallback={<LetterTile label={meta?.name ?? key} seed={key} size={size} />}>
        <NetworkIcon
          network={iconNetworkForChain(key)}
          size={size}
          variant="branded"
          fallback={<LetterTile label={meta?.name ?? key} seed={key} size={size} />}
        />
      </IconBoundary>
    </span>
  );
}

/** Venue/exchange icon for a route step venue id (e.g. "uniswap"). */
export function VenueBadge({ venue, size = 26 }) {
  const label = String(venue ?? '?').replace(/_/g, ' ').toUpperCase().slice(0, 2);
  const short = String(venue ?? '?').replace(/_/g, ' ');
  return (
    <span className="icon-badge venue-badge" style={{ width: size, height: size }} title={short}>
      <IconBoundary fallback={<LetterTile label={label} seed={venue} size={size} />}>
        <ExchangeIcon
          name={String(venue ?? '')}
          size={size}
          variant="branded"
          fallback={<LetterTile label={label} seed={venue} size={size} />}
        />
      </IconBoundary>
    </span>
  );
}
