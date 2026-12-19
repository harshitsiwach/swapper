// Swapper game layer: XP, levels, achievements. Pure functions + constants.
// Progress is stored locally (localStorage), keyed by nothing server-side.
// XP is cosmetic only — it has no monetary value and promises none.

export const XP_AWARDS = {
  quote: 5,
  orderCreated: 20,
  deliveredBase: 100,
  deliveredCrossChain: 50,
  deliveredPerHop: 10,
};

export const LEVELS = [
  { xp: 0, name: 'Swap Cadet' },
  { xp: 100, name: 'Button Masher' },
  { xp: 300, name: 'Route Runner' },
  { xp: 700, name: 'Chain Hopper' },
  { xp: 1500, name: 'Liquidity Legend' },
  { xp: 3000, name: 'Multichain Menace' },
  { xp: 6000, name: 'Swap God' },
];

export function levelForXp(xp) {
  const safe = Math.max(0, Math.floor(Number(xp) || 0));
  let idx = 0;
  for (let i = 0; i < LEVELS.length; i += 1) {
    if (safe >= LEVELS[i].xp) idx = i;
  }
  const current = LEVELS[idx];
  const next = LEVELS[idx + 1] ?? null;
  const span = next ? next.xp - current.xp : 0;
  const into = safe - current.xp;
  return {
    index: idx,
    level: idx + 1,
    name: current.name,
    xp: safe,
    currentMin: current.xp,
    nextMin: next?.xp ?? null,
    nextName: next?.name ?? null,
    progress: next ? Math.min(1, into / span) : 1,
    intoLevel: into,
    span,
  };
}

export const ACHIEVEMENTS = [
  { id: 'first-swap', name: 'First Swap', desc: 'Complete your first swap' },
  { id: 'five-swaps', name: 'Getting Warm', desc: 'Complete 5 swaps' },
  { id: 'fifty-swaps', name: 'Swap Machine', desc: 'Complete 50 swaps' },
  { id: 'cross-chain', name: 'Border Crosser', desc: 'Complete a cross-chain swap' },
  { id: 'bitcoin', name: 'Block Pioneer', desc: 'Swap with Bitcoin on either side' },
  { id: 'solana', name: 'Soluna', desc: 'Swap with Solana on either side' },
  { id: 'hyperliquid', name: 'Hyper Hosier', desc: 'Swap with Hyperliquid on either side' },
  { id: 'vault', name: 'Vault Diver', desc: 'Swap into or out of a vault share' },
  { id: 'stock', name: 'Stonks Rider', desc: 'Trade a tokenized stock' },
  { id: 'multi-hop', name: 'Route Architect', desc: 'Take a 3+ hop route' },
  { id: 'level-5', name: 'High Roller', desc: 'Reach level 5' },
];

/**
 * stats: {
 *   deliveredCount, crossChainCount, maxHops,
 *   chainsUsed: string[], kindsUsed: string[], xp
 * }
 * Returns the full achievement list with `unlocked` booleans.
 */
export function evaluateAchievements(stats) {
  const chains = new Set((stats.chainsUsed ?? []).map((c) => String(c).toLowerCase()));
  const kinds = new Set(stats.kindsUsed ?? []);
  const delivered = stats.deliveredCount ?? 0;
  const checks = {
    'first-swap': delivered >= 1,
    'five-swaps': delivered >= 5,
    'fifty-swaps': delivered >= 50,
    'cross-chain': (stats.crossChainCount ?? 0) >= 1,
    bitcoin: chains.has('bitcoin'),
    solana: chains.has('solana'),
    hyperliquid: chains.has('hyperliquid'),
    vault: kinds.has('vault'),
    stock: kinds.has('stock'),
    'multi-hop': (stats.maxHops ?? 0) >= 3,
    'level-5': levelForXp(stats.xp ?? 0).level >= 5,
  };
  return ACHIEVEMENTS.map((a) => ({ ...a, unlocked: Boolean(checks[a.id]) }));
}

export function computeStats(orders, xp) {
  const delivered = (orders ?? []).filter((o) => !o.trackingOnly && o.status === 'delivered');
  const chainsUsed = new Set();
  const kindsUsed = new Set();
  let crossChainCount = 0;
  let maxHops = 0;
  for (const o of delivered) {
    const fromChain = o.fromId?.split('.')[0]?.toLowerCase();
    const toChain = o.toId?.split('.')[0]?.toLowerCase();
    if (fromChain) chainsUsed.add(fromChain);
    if (toChain) chainsUsed.add(toChain);
    if (fromChain && toChain && fromChain !== toChain) crossChainCount += 1;
    if (o.fromKind) kindsUsed.add(o.fromKind);
    if (o.toKind) kindsUsed.add(o.toKind);
    maxHops = Math.max(maxHops, o.hopCount ?? 0);
  }
  return {
    deliveredCount: delivered.length,
    crossChainCount,
    maxHops,
    chainsUsed: [...chainsUsed],
    kindsUsed: [...kindsUsed],
    xp: xp ?? 0,
  };
}

export function deliveredXpFor(order) {
  if (!order) return 0;
  const fromChain = order.fromId?.split('.')[0]?.toLowerCase();
  const toChain = order.toId?.split('.')[0]?.toLowerCase();
  let xp = XP_AWARDS.deliveredBase + (order.hopCount ?? 1) * XP_AWARDS.deliveredPerHop;
  if (fromChain && toChain && fromChain !== toChain) xp += XP_AWARDS.deliveredCrossChain;
  return xp;
}
