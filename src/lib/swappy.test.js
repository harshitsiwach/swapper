import test from 'node:test';
import assert from 'node:assert/strict';
import cases from '../../tools/draft-cases.json' with { type: 'json' };
import { boardLibrary, completeLesson, defaultBoard, interpret, parseDraft, preferences } from './swappy.js';
import { articleURL, decimalJSON, historyPoints, metric, parseIntel, reading, scale, summary } from './market.js';

test('shared intent evaluation: exact drafts or no draft', () => {
  for (const [text, from, to, amount] of cases) {
    if (from) assert.deepEqual(interpret(text).draft, { from, to, amount }, text);
    else assert.throws(() => parseDraft(text), text);
  }
});

test('preferences are explicit, limited to checked metadata and cannot learn while off', () => {
  const record = { favorites: ['SOL', 'ETH'], guided: true, learned: [] };
  assert.equal(completeLesson(null, 'gas'), null);
  assert.deepEqual(preferences({ ...record, question: 'discard', address: 'discard' }), record);
  assert.deepEqual(completeLesson(completeLesson(record, 'gas'), 'gas').learned, ['gas']);
  assert.deepEqual(interpret('forget my preferences'), { page: 'memory' });
  assert.throws(() => preferences({ ...record, favorites: ['SOL', 'SOL'] }));
  assert.throws(() => completeLesson(record, 'sign'));
});

test('a wallet movement question opens the portfolio page, not an account read or a swap', () => {
  assert.deepEqual(interpret('What moved in my wallet?'), { page: 'portfolio' });
  assert.throws(() => interpret('What moved in my wallet and swap 1 BTC?'));
});

test('boards stay read-only, understand different time windows and reuse only the current topic', () => {
  const { board } = interpret('Build a board for BTC, ETH and SOL with news and sentiment.');
  assert.deepEqual(board, { ...defaultBoard, sections: ['news', 'sentiment'] });
  const weekly = interpret('Weekly board: SOL & ETH with 24-hour volume').board;
  assert.deepEqual(weekly, { ...defaultBoard, symbols: ['SOL', 'ETH'], period: 'week', sections: ['volume'] });
  assert.deepEqual(interpret('Which had the biggest dip?', weekly).board, { ...weekly, lens: 'dip', sections: [] });
  const sol = { ...weekly, focus: 'SOL' };
  assert.deepEqual(interpret('What was its biggest dip?', sol).board.symbols, ['SOL']);
  assert.deepEqual(interpret('Compare it with BTC', sol).board.symbols, ['SOL', 'BTC']);
  assert.throws(() => interpret('Compare it with BTC', weekly));
  assert.throws(() => interpret('Compare it with SOL', sol));
  assert.equal(interpret('Trade lab 25 USDC').size, '25');
  for (const text of ['SOL and DOGE news', 'BTC board and swap 1 ETH', 'build a daily weekly board', 'buy SOL now']) {
    assert.throws(() => interpret(text));
  }
  assert.equal(interpret('Backtest $100 of SOL this week').period, 'week');
  assert.equal(interpret('Paper buy $500 of BTC').mode, 'paper');
});

test('saved boards only serialize explicit settings; duplicate, corrupt and excessive layouts fail', () => {
  const entry = { name: 'My markets', ...defaultBoard };
  assert.deepEqual(boardLibrary([{ ...entry, prompt: 'private', accounts: ['0xabc'] }]), [entry]);
  assert.throws(() => boardLibrary([entry, { ...entry, name: 'MY MARKETS' }]));
  assert.throws(() => boardLibrary([{ ...entry, symbols: ['ETH', 'ETH'] }]));
  assert.throws(() => boardLibrary([{ ...entry, sections: ['order'] }]));
  assert.throws(() => boardLibrary(Array.from({ length: 9 }, (_, i) => ({ ...entry, name: `Board ${i}` }))));
});

test('registered draft review keeps exact direction and rejects ambiguous or unsafe requests', () => {
  const { draft } = interpret('Swap 100 USDC on Base to SOL on Solana');
  assert.deepEqual(draft, { from: 'base.usdc', to: 'solana.sol', amount: '100' });
  assert.deepEqual(parseDraft('How much SOL would I get for 100 USDC on Base?'), draft);
  assert.equal(interpret('Make it 0.000001', { draft }).draft.amount, '0.000001');
  for (const text of ['Swap 0.0000001 USDC on Base to SOL', 'swap 1 ETH to BTC', 'send 1 SOL to BTC',
    'swap 1 SOL to BTC at 0x001', 'swap 1 BTC to BTC', 'swap 1e2 SOL to BTC', 'swap all SOL to USDC']) {
    assert.throws(() => parseDraft(text));
  }
});

test('an amount on the right cannot silently reverse the pair in a swap instruction', () => {
  for (const text of ['Swap SOL for 0.01 BTC', 'Trade BTC for 1 SOL', 'Quote BTC for 1 SOL',
    'Swap SOL with 0.01 BTC', 'How much BTC would I swap for 1 SOL?']) {
    assert.throws(() => parseDraft(text), text);
  }
  const expected = { from: 'solana.sol', to: 'bitcoin.btc', amount: '1' };
  assert.deepEqual(interpret('Trade 1 SOL for BTC').draft, expected);
  assert.deepEqual(interpret('How much BTC would I get for 1 SOL?').draft, expected);
});

test('a draft requires a sending amount and complete network names, not just a recognizable ticker', () => {
  for (const text of ['Swap 1 SOL to BTC on', 'Swap 1 SOL on get to BTC', 'Swap 1 SOL on to BTC',
    'Swap 1 Solana on SOL to BTC', 'How much BTC on my would I get for 1 SOL?',
    'Get 1 SOL for BTC', 'I want 1 SOL for BTC', 'Quote me 1 SOL to receive for BTC']) {
    assert.throws(() => parseDraft(text), text);
  }
  const draft = interpret('Swap 1 SOL from Solana to BTC on Bitcoin').draft;
  assert.deepEqual(interpret('How much BTC on Bitcoin can I receive using 1 SOL on Solana?').draft, draft);
});

test('a recovered dip remains visible, stale prices and partial rankings do not', () => {
  const now = Date.UTC(2026, 0, 2);
  const data = { base: 'ETH', currency: 'USD', prices: ['110', '75', '100'].map((price, i) =>
    ({ price, time: String(now / 1000 - i * 43200) })) };
  const row = reading('ETH', historyPoints(data, 'ETH', 'day', now));
  assert.equal(metric(row, 'change'), '+10.00%');
  assert.equal(metric(row, 'dip'), '25.00%');
  assert.match(summary([row], 2, 'change'), /No ranking/);
  assert.throws(() => historyPoints(data, 'ETH', 'day', now + 86400000));
  assert.throws(() => historyPoints(data, 'BTC', 'day', now));
});

test('financial feed parsing preserves unrounded numbers, matches IDs and admits only publisher articles', () => {
  const now = Date.UTC(2026, 0, 2);
  const rows = decimalJSON('[{"name":"Ethereum","tvl":12345678.12345678912345},{"name":"BSC","tvl":0}]');
  const tvl = parseIntel('tvl', rows, now);
  assert.equal(tvl.values.Ethereum, 12345678n * scale + 123456789123450000n);
  assert.equal(tvl.partial, true);
  assert.throws(() => parseIntel('volume', [{ symbol: 'btc', id: 'bitcoin', last_updated: '2025-01-01', total_volume: '50' }], now));
  assert.throws(() => parseIntel('sentiment', { data: [{ value: '101', timestamp: '1767312000', value_classification: 'Fear' }] }, now));
  assert.ok(articleURL('Decrypt', 'https://decrypt.co/1234/story'));
  for (const url of ['https://decrypt.co.evil/1234/story', 'https://decrypt.co/12/story?track=3', 'javascript:alert(1)']) {
    assert.ok(!articleURL('Decrypt', url));
  }
});

test('trends require distinct ranks and IDs, and text and amounts are bounded', () => {
  const now = Date.UTC(2026, 0, 2);
  const coin = { id: 'bitcoin', score: 0, symbol: 'BTC', name: 'Bitcoin' };
  const trends = (...items) => parseIntel('trending', { coins: items.map(item => ({ item })) }, now);
  assert.equal(trends(coin).items[0].rank, 1);
  assert.throws(() => trends(coin, { ...coin, score: 1 }));
  assert.throws(() => trends(coin, { ...coin, id: 'other' }));
  assert.throws(() => trends({ ...coin, name: 'Bad\u200Bdata' }));
  assert.throws(() => trends({ ...coin, id: 'not a slug' }));
  assert.throws(() => parseIntel('tvl', [{ name: 'Ethereum', tvl: '9999999999999999' }], now));
});
