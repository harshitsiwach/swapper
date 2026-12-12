import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  levelForXp, evaluateAchievements, computeStats, deliveredXpFor, XP_AWARDS,
} from './game.js';

test('levels at boundaries', () => {
  assert.equal(levelForXp(0).level, 1);
  assert.equal(levelForXp(0).name, 'Swap Cadet');
  assert.equal(levelForXp(100).level, 2);
  assert.equal(levelForXp(299).level, 2);
  assert.equal(levelForXp(300).level, 3);
  assert.equal(levelForXp(1500).level, 5);
  assert.equal(levelForXp(999999).nextMin, null);
  assert.equal(levelForXp(999999).progress, 1);
});

test('delivered XP: base + hops + cross-chain bonus', () => {
  const same = deliveredXpFor({ fromId: 'ethereum.eth', toId: 'ethereum.usdc', hopCount: 1 });
  assert.equal(same, XP_AWARDS.deliveredBase + 10);
  const cross = deliveredXpFor({ fromId: 'bitcoin.btc', toId: 'solana.sol', hopCount: 3 });
  assert.equal(cross, XP_AWARDS.deliveredBase + 30 + XP_AWARDS.deliveredCrossChain);
});

test('achievements evaluate from delivered stats only', () => {
  const stats = computeStats([
    { status: 'delivered', fromId: 'bitcoin.btc', toId: 'solana.nvda', fromKind: 'native', toKind: 'stock', hopCount: 3 },
    { status: 'awaiting_deposit', fromId: 'ethereum.eth', toId: 'base.usdc' },
  ], 0);
  const ach = Object.fromEntries(evaluateAchievements(stats).map((a) => [a.id, a.unlocked]));
  assert.equal(ach['first-swap'], true);
  assert.equal(ach.bitcoin, true);
  assert.equal(ach.solana, true);
  assert.equal(ach.stock, true);
  assert.equal(ach['cross-chain'], true);
  assert.equal(ach['multi-hop'], true);
  assert.equal(ach['five-swaps'], false);
  assert.equal(ach.vault, false);
});

test('level-5 achievement follows XP', () => {
  const low = evaluateAchievements({ deliveredCount: 0, crossChainCount: 0, maxHops: 0, chainsUsed: [], kindsUsed: [], xp: 100 });
  assert.equal(low.find((a) => a.id === 'level-5').unlocked, false);
  const high = evaluateAchievements({ deliveredCount: 0, crossChainCount: 0, maxHops: 0, chainsUsed: [], kindsUsed: [], xp: 1500 });
  assert.equal(high.find((a) => a.id === 'level-5').unlocked, true);
});
