// Asset registry for Swapper (built from the Rift docs in llms.txt).
//
// `id` is the Rift asset identifier: "<chain>.<asset>".
// An asset with an `address` is an ERC-20 contract (EVM) or SPL mint (Solana)
// and can be used for in-app deposits. A `decimals: null` asset resolves its
// decimals on-chain before any deposit. Native assets have no address.
// Assets without an address and not native are quote-only in-app: their
// deposit must be sent from an external wallet (guided flow). This is
// deliberate — a wrong contract address would lose user funds.

export const CHAIN_META = {
  ethereum:   { name: 'Ethereum',    type: 'evm',         accent: '#627eea', native: 'eth' },
  base:       { name: 'Base',        type: 'evm',         accent: '#0052ff', native: 'eth' },
  arbitrum:   { name: 'Arbitrum',    type: 'evm',         accent: '#28a0f0', native: 'eth' },
  polygon:    { name: 'Polygon',     type: 'evm',         accent: '#8247e5', native: 'pol' },
  bsc:        { name: 'BNB Chain',   type: 'evm',         accent: '#f0b90b', native: 'bnb' },
  ink:        { name: 'Ink',         type: 'evm',         accent: '#5b8dff', native: 'eth' },
  mantle:     { name: 'Mantle',      type: 'evm',         accent: '#65d4b0', native: 'mnt' },
  gnosis:     { name: 'Gnosis',      type: 'evm',         accent: '#04795b', native: 'xdai' },
  fraxtal:    { name: 'Fraxtal',     type: 'evm',         accent: '#5f81ff', native: 'frax' },
  plasma:     { name: 'Plasma',      type: 'evm',         accent: '#a7f8e8', native: 'xpl' },
  robinhood:  { name: 'Robinhood',   type: 'evm',         accent: '#00c805', native: 'eth' },
  bitcoin:    { name: 'Bitcoin',     type: 'bitcoin',     accent: '#f7931a', native: 'btc' },
  hyperliquid:{ name: 'Hyperliquid', type: 'hyperliquid', accent: '#6bffce', native: 'hype' },
  solana:     { name: 'Solana',      type: 'solana',      accent: '#9945ff', native: 'sol' },
};

const A = (chain, riftSymbol, ticker, name, kind, decimals, address = null, iconSymbol = null) => ({
  id: `${chain}.${riftSymbol}`,
  chain,
  riftSymbol,
  ticker,
  name,
  kind, // native | stable | token | vault | stock
  decimals,
  address,
  iconSymbol: iconSymbol ?? ticker,
});

export const ASSETS = [
  // Ethereum
  A('ethereum', 'eth', 'ETH', 'Ether', 'native', 18),
  A('ethereum', 'usdc', 'USDC', 'USD Coin', 'stable', 6, '0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48'),
  A('ethereum', 'usdt', 'USDT', 'Tether', 'stable', 6, '0xdAC17F958D2ee523a2206206994597C13D831ec7'),
  A('ethereum', 'weth', 'WETH', 'Wrapped Ether', 'token', 18, '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2', 'ETH'),
  A('ethereum', 'steakhouseUSDCHighYield', 'bbqUSDC', 'Steakhouse USDC High Yield (Morpho)', 'vault', 18, '0xbeeff2C5bF38f90e3482a8b19F12E5a6D2FCa757', null),
  // Base
  A('base', 'eth', 'ETH', 'Ether', 'native', 18),
  A('base', 'usdc', 'USDC', 'USD Coin', 'stable', 6, '0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913'),
  A('base', 'usdt', 'USDT', 'Tether (bridged)', 'stable', 6, '0xfde4c96c8593536e31f229ea8f37b2ada2699bb2'),
  A('base', 'weth', 'WETH', 'Wrapped Ether', 'token', 18, '0x4200000000000000000000000000000000000006', 'ETH'),
  A('base', 'steakhouseUSDC', 'steakUSDC', 'Steakhouse USDC (Morpho)', 'vault', null, '0xbeef010f9cb27031ad51e3333f9af9c6b1228183', null),
  A('base', 'gauntletUSDCPrimeV2', 'gtUSDCp', 'Gauntlet USDC Prime V2 (Morpho)', 'vault', null, '0x050ce30b927da55177a4914ec73480238bad56f0', null),
  // Arbitrum
  A('arbitrum', 'eth', 'ETH', 'Ether', 'native', 18),
  A('arbitrum', 'usdc', 'USDC', 'USD Coin', 'stable', 6, '0xaf88d065e77c8cc2239327c5edb3a432268e5831'),
  A('arbitrum', 'usdt0', 'USDT0', 'Tether0', 'stable', 6, null, 'USDT'),
  // Polygon
  A('polygon', 'pol', 'POL', 'Polygon Eco Token', 'native', 18),
  A('polygon', 'usdc', 'USDC', 'USD Coin', 'stable', 6, null),
  A('polygon', 'usdt0', 'USDT0', 'Tether0', 'stable', 6, null, 'USDT'),
  // BNB Chain
  A('bsc', 'bnb', 'BNB', 'BNB', 'native', 18),
  A('bsc', 'usdt', 'USDT', 'Tether (BSC-USD)', 'stable', null, null),
  A('bsc', 'usdc', 'USDC', 'USD Coin (BSC)', 'stable', null, null),
  // Ink / Mantle / Gnosis / Plasma / Fraxtal
  A('ink', 'eth', 'ETH', 'Ether', 'native', 18),
  A('ink', 'usdc', 'USDC', 'USD Coin', 'stable', 6, '0x2d270e6886d130d724215a266106e6832161eaed'),
  A('mantle', 'mnt', 'MNT', 'Mantle', 'native', 18),
  A('mantle', 'usdc', 'USDC', 'USD Coin (bridged)', 'stable', 6, '0x09bc4e0d864854c6afb6eb9a9cdf58ac190d0df9'),
  A('gnosis', 'xdai', 'xDAI', 'xDAI', 'native', 18),
  A('gnosis', 'usdc', 'USDC.e', 'USD Coin (bridged)', 'stable', 6, '0x2a22f9c3b484c3629090feed35f17ff8f88f76f0', 'USDC'),
  A('plasma', 'xpl', 'XPL', 'Plasma', 'native', 18),
  A('plasma', 'usdc', 'USDC', 'USD Coin', 'stable', 6, '0x2d661c89d812261039af9764eceaaee884f5f67f'),
  A('fraxtal', 'frax', 'FRAX', 'Frax', 'native', 18),
  // Robinhood (tokenized stocks)
  A('robinhood', 'eth', 'ETH', 'Ether', 'native', 18),
  A('robinhood', 'nvda', 'NVDA', 'NVIDIA (tokenized)', 'stock', 18, '0xd0601CE157Db5bdC3162BbaC2a2C8aF5320D9EEC', null),
  A('robinhood', 'aapl', 'AAPL', 'Apple (tokenized)', 'stock', null, null, null),
  // Bitcoin
  A('bitcoin', 'btc', 'BTC', 'Bitcoin', 'native', 8),
  // Hyperliquid (guided deposits)
  A('hyperliquid', 'usdc', 'USDC', 'USD Coin (HyperCore)', 'stable', 6, '0x6d1e7cde53ba9467b783cb7c530ce054'),
  A('hyperliquid', 'hype', 'HYPE', 'Hyperliquid', 'native', 18, null, 'HYPE'),
  A('hyperliquid', 'btc', 'UBTC', 'Unit Bitcoin (HyperCore)', 'token', null, '0x8f254b963e8468305d409b33aa137c67', 'BTC'),
  A('hyperliquid', 'eth', 'UETH', 'Unit Ether (HyperCore)', 'token', null, '0xe1edd30daaf5caac3fe63569e24748da', 'ETH'),
  // Solana
  A('solana', 'sol', 'SOL', 'Solana', 'native', 9),
  A('solana', 'usdc', 'USDC', 'USD Coin', 'stable', 6, 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'),
  A('solana', 'usdt', 'USDT', 'Tether', 'stable', 6, 'Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB'),
  A('solana', 'pyusd', 'PYUSD', 'PayPal USD', 'stable', 6, '2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo'),
  A('solana', 'jitosol', 'JitoSOL', 'Jito Staked SOL', 'token', null, 'J1toso1uCk3RLmjorhTtrVwY9HJ7X8V9yYac6Y7kGCPn', 'SOL'),
  A('solana', 'nvda', 'NVDA', 'NVIDIA (Backpack tokenized)', 'stock', null, 'NVDAVuiB7hwd3m5Wa1JuHNovPaPG6BH1QNztbKFxNjv', null),
  A('solana', 'aapl', 'AAPL', 'Apple (Backpack tokenized)', 'stock', null, 'AAPLEDt8RpzPgXyhvFzkMBofvFSQw9gpeMCoUdPdLnB8', null),
];

const registry = new Map(ASSETS.map(asset => [asset.id.toLowerCase(), asset]));

export function getAssetById(id, list = ASSETS) {
  if (typeof id !== 'string' || !id) return null;
  if (list === ASSETS) {
    const asset = registry.get(id.toLowerCase());
    return asset && sameAssetId(asset.id, id) ? asset : null;
  }
  return list.find(a => sameAssetId(a.id, id)) ?? null;
}

export function sameAssetId(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.toLowerCase() !== b.toLowerCase()) return false;
  // Registered symbols ignore case. A Base58 mint can identify a different token after lowercasing.
  return !/^solana\..{32,}$/i.test(a) || a.slice(7) === b.slice(7);
}

export function parseAssetId(id) {
  if (!id || typeof id !== 'string') return null;
  const dot = id.indexOf('.');
  if (dot <= 0 || dot === id.length - 1) return null;
  return { chain: id.slice(0, dot).toLowerCase(), asset: id.slice(dot + 1) };
}

export function chainTypeOf(chainId) {
  return CHAIN_META[String(chainId).toLowerCase()]?.type ?? null;
}

export function isNativeAsset(asset) {
  if (!asset) return false;
  return asset.address === null && CHAIN_META[asset.chain]?.native === asset.riftSymbol.toLowerCase();
}

/** Can Swapper send this deposit in-app, given the source asset? */
export function depositModeFor(asset) {
  // A pasted contract, a ticker or a cached custom record is not a verified Rift mapping.
  const registered = asset && getAssetById(asset.id);
  if (!registered || asset.custom || asset.chain !== registered.chain || asset.riftSymbol !== registered.riftSymbol ||
      asset.address !== registered.address || asset.decimals !== registered.decimals) return 'guided';
  const type = chainTypeOf(asset.chain);
  if ((type === 'evm' || type === 'solana') && (isNativeAsset(asset) || asset.address)) return type;
  return 'guided'; // bitcoin + hyperliquid: external wallet flow
}

/** web3icons network identifier for a Rift chain name. */
export function iconNetworkForChain(chain) {
  const c = String(chain).toLowerCase();
  if (c === 'bsc') return 'bsc';
  return c;
}

export function searchAssets(query, list = ASSETS) {
  const text = String(query ?? '').trim();
  const q = text.toLowerCase();
  if (!q) return list;
  if (/^(?:0x[a-f\d]{40}|[1-9A-HJ-NP-Za-km-z]{32,44})$/i.test(text)) {
    return list.filter(asset => asset.chain === 'solana' ? asset.address === text : asset.address?.toLowerCase() === q);
  }
  const words = q.split(/\s+/);
  return list.filter(
    a => {
      const index = `${a.id} ${a.ticker} ${a.name} ${CHAIN_META[a.chain]?.name}`.toLowerCase();
      return words.every(word => index.includes(word));
    },
  );
}

export const ASSET_KINDS = [
  ['all', 'Everything'],
  ['native', 'Gas coins'],
  ['stable', 'Stables'],
  ['token', 'Tokens'],
  ['vault', 'Vaults'],
  ['stock', 'Stocks'],
];
