import test from 'node:test';
import assert from 'node:assert/strict';
import { exposure, explanation, focusLesson, nextMorning } from './brief.js';
import { reading, scale } from './market.js';

const row = reading('SOL', [100n, 80n, 110n].map((n, i) => ({ time: i, value: n * scale })));

test('daily brief separates a recovered dip from current holdings and never guesses missing data', async () => {
  assert.equal(exposure('1.25', row), '$137.50 / +$12.50');
  assert.equal(exposure(undefined, row), null);
  assert.match(explanation([row], 2, 'change'), /Missing/);
  const { lens } = await focusLesson([row], new AbortController().signal);
  assert.equal(lens, 'dip');
  assert.match(explanation([row], 1, lens), /rebound/);
});

test('a browser model can select a known lesson but not issue a command', async () => {
  globalThis.LanguageModel = { availability: async () => 'available', create: async () => ({
    prompt: async () => 'send', destroy() {},
  }) };
  try { assert.equal((await focusLesson([row], new AbortController().signal)).engine, 'Local rules'); }
  finally { delete globalThis.LanguageModel; }
});

test('reminder always targets the next local 9 AM, including month rollover', () => {
  assert.equal(nextMorning(new Date(2026, 0, 31, 8)), +new Date(2026, 0, 31, 9));
  assert.equal(nextMorning(new Date(2026, 0, 31, 9)), +new Date(2026, 1, 1, 9));
});
