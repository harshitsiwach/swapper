import test from 'node:test';
import assert from 'node:assert/strict';
import { getAssetById } from './assets.js';
import { toolDirectory } from './intelligence.js';
import { currentToken, exitPreview, radarMint, radarPercent, radarPins, radarQuery, radarRows, staleToken } from './radar.js';
import { paperEntry, paperExit, radarPositions } from './radarPaper.js';
import { interpret, parseDraft } from './swappy.js';

const mint = '8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR';
const other = 'CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8';
const usd = getAssetById('solana.usdc').address;
const row = { id: mint, symbol: '$BEAN', decimals: 6, name: 'Bean', launchpad: 'pump.fun',
  tokenProgram: 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb', updatedAt: '2026-12-25T12:00:00.000001234Z' };
const now = Date.parse('2026-12-25T12:00:00Z');

test('Meme Radar is an explicit, read-only destination, never an order or automatic request for a quote', () => {
  const example = toolDirectory.find(tool => tool.id === 'radar').command;
  for (const text of [example, 'Open meme radar', 'Show me meme coins', 'New Solana tokens', 'Exit preview',
    'Open Swappy Shield', 'Show me Swappy Shield']) {
    assert.deepEqual(interpret(text), { page: 'radar' });
    assert.throws(() => parseDraft(text));
  }
  for (const text of ['Meme radar then send SOL', 'Exit preview then buy BTC', `Meme radar ${mint}`, 'Swappy Shield then buy BTC']) {
    assert.throws(() => interpret(text));
  }
});

test('tickers never replace a case-sensitive mint, including saved-list lookups', () => {
  assert.equal(radarQuery(mint), mint);
  assert.equal(radarQuery(' $bean '), 'BEAN');
  for (const text of [usd, '1'.repeat(32), 'z'.repeat(44), `${mint},${other}`, 'send me SOL', 'https://x']) {
    assert.equal(radarMint(text), false);
    assert.equal(radarQuery(text), null);
  }
  assert.throws(() => radarPins([mint, mint]));
  assert.throws(() => radarPins([`${mint}&taker=x`]));
  const tokens = JSON.stringify([null, row, row, { ...row, id: other, symbol: 'BEAN', launchpad: null },
    { ...row, id: usd }, { ...row, symbol: 'xx\u202e' }]);
  assert.deepEqual(radarRows(tokens, 'search', 'BEAN', now).map(r => r.mint), [mint, other]);
  assert.deepEqual(radarRows(tokens, 'trending', '', now).map(r => r.mint), [mint]);
  for (const [tab, query] of [['saved', [other]], ['search', other]]) {
    assert.deepEqual(radarRows(tokens, tab, query, now).map(r => r.mint), [other]);
  }
});

test('unknown audits and sparse volume stay unknown, decimal references and the source clock stay precise', () => {
  const text = JSON.stringify([{ ...row, usdPrice: 1.34e-9, stats1h: { priceChange: -0.25, numSells: 0, buyVolume: 7 },
    audit: { freezeAuthorityDisabled: false, topHoldersPercentage: 112 } }]).replace('1.34e-9', '1.340000001e-9');
  const [r] = radarRows(text, 'recent', '', now);
  assert.equal(r.price, 1340000001n);
  assert.equal(r.sells, 0);
  assert.equal(r.volume, null);
  assert.equal(r.concentration, null);
  assert.equal(radarPercent(r.move), '-0.25%');
  assert.equal(r.mintControl, 'Unknown');
  assert.equal(r.freezeControl, 'Active');
  assert.equal(staleToken(r, now), false);
  assert.equal(staleToken(r, now + 300000), true);
  assert.equal(staleToken({ updated: null }, now), true);
  assert.equal(radarRows(text, 'recent', '', now - 1)[0].updated, null);
});

test('Jupiter flag presence is a warning even if the field is false and verification is true', () => {
  const raw = JSON.stringify([{ ...row, audit: { isSus: false, mintAuthorityDisabled: true }, liquidity: 20, isVerified: true }]);
  const token = radarRows(raw, 'recent', '', now)[0];
  assert.equal(token.flagged, true);
  assert.equal(currentToken(token, now).mintControl, 'Disabled');
  const expired = currentToken(token, now + 300_000);
  assert.equal(expired.flagged, true);
  assert.equal(expired.verified, null);
  assert.equal(expired.liquidity, null);
  assert.equal(expired.mintControl, 'Unknown');
});

test('activity scores are bounded and never substitute zero for an unknown score', () => {
  const raw = JSON.stringify([{ ...row, organicScore: 72.93 }, { ...row, id: other, organicScore: 101 }]);
  assert.deepEqual(radarRows(raw, 'recent', '', now).map(r => r.score), [72930000000000000000n, null]);
});

test('names are explicit and exact, never instructions, extra query parameters or a mint alias', () => {
  const name = radarQuery(' Name: Test Bean ');
  assert.equal(name, 'name:Test Bean');
  for (const query of [`name:${mint}`, 'name:bean&amount=5', 'name:hello,bye', 'name:', 'Test Bean']) {
    assert.equal(radarQuery(query), null);
  }
  const rows = radarRows(JSON.stringify([{ ...row, name: 'Test Bean Extra' }, { ...row, id: other, name: 'test BEAN' }]),
    'search', name, now);
  assert.deepEqual(rows.map(r => r.mint), [other]);
});

test('pool age and Jupiter graduation use independent dates, a valid pool and current evidence', () => {
  const date = days => new Date(now - days * 86400000).toISOString();
  const sample = { ...row, createdAt: date(45), firstPool: { id: other, createdAt: date(30) }, graduatedAt: date(7),
    graduatedPool: other, audit: { devBalancePercentage: 0 }, mcap: 123.45 };
  const feed = (tab, patch = {}) => radarRows(JSON.stringify([{ ...sample, ...patch }]), tab, '', now);
  const [token] = feed('graduated');
  assert.deepEqual(feed('older'), [token]);
  assert.equal(token.created, Date.parse(date(45)));
  assert.equal(token.graduated, Date.parse(date(7)));
  assert.equal(token.firstPoolId, other);
  assert.equal(token.graduatedPoolId, other);
  assert.equal(feed('recent', { firstPool: { id: 'not a pool', createdAt: date(42) } })[0].firstPoolId, null);
  assert.equal(token.cap, 123450000000000000000n);
  assert.equal(token.creator, 0n);
  assert.equal(feed('older', { firstPool: { createdAt: date(29) } }).length, 0);
  for (const patch of [{ graduatedPool: 'pump.fun' }, { graduatedPool: mint }, { graduatedAt: null },
    { graduatedAt: date(-1) }, { graduatedAt: date(8) }, { firstPool: { createdAt: date(1) } },
    { updatedAt: date(1) }, { firstPool: { createdAt: '2026-11-31T00:00:00Z' } }]) {
    assert.equal(feed('graduated', patch).length, 0);
  }
  const [without] = feed('recent', { audit: { devBalancePercentage: 101 }, graduatedPool: null });
  assert.equal(without.creator, null);
  assert.equal(without.graduated, null);
  const stale = currentToken(token, now + 300000);
  for (const key of ['created', 'graduated', 'firstPoolId', 'graduatedPoolId', 'cap', 'creator']) assert.equal(stale[key], null);
});

function leg(path, patch) {
  const url = new URL(path, 'https://api.jup.ag');
  assert.equal(url.pathname, '/swap/v2/order');
  assert.deepEqual([...url.searchParams.keys()], ['inputMint', 'outputMint', 'amount']);
  const { inputMint, outputMint, amount } = Object.fromEntries(url.searchParams);
  const first = inputMint === usd;
  assert.deepEqual([inputMint, outputMint, amount], first ? [usd, mint, '25000000'] : [mint, usd, '9007199254740993']);
  return JSON.stringify({ inputMint, outputMint, inAmount: amount, outAmount: first ? '9007199254740993' : '24123456',
    transaction: null, mode: 'ultra', swapMode: 'ExactIn', router: 'metis', ...patch });
}

test('Exit Preview reverses exactly the output units, even beyond Number precision', async () => {
  const result = await exitPreview(mint, '25', new AbortController().signal, leg);
  assert.equal(result.returned, '24.123456');
  assert.equal(result.difference, '-0.876544');
  assert.equal(result.change, '-3.51%');
});

test('a paper position saves only the virtual entry and rechecks one exact return, not another buy', async () => {
  const signal = new AbortController().signal;
  const [token] = radarRows(JSON.stringify([row]), 'recent', '', now);
  const preview = await exitPreview(mint, '25', signal, leg, () => now);
  const position = paperEntry(token, preview, now);
  assert.throws(() => paperEntry(token, preview, preview.expires));
  assert.throws(() => paperEntry({ ...token, flagged: true }, preview, now));
  assert.throws(() => paperEntry({ ...token, mint: other }, preview, now));
  assert.deepEqual(radarPositions([{ ...position, returned: '999' }]), [{ mint, size: '25', units: '9007199254740993',
    decimals: 6, symbol: '$BEAN', program: row.tokenProgram, opened: now }]);
  assert.throws(() => radarPositions([position, position]));
  const requests = [];
  const later = now + 86400000;
  const testExit = (patch = {}, reading = { at: later - 280000 }, entry = position) => paperExit(entry, signal, {
    clock: () => later,
    load(tab, id) {
      assert.deepEqual([tab, id], ['search', mint]);
      return { rows: [{ ...token, updated: later, ...patch }] };
    },
    shield: () => reading,
    get(path) { requests.push(path); return leg(path, { outAmount: '26000001' }); },
  });
  const result = await testExit();
  assert.equal(result.returned, '26.000001');
  assert.equal(result.difference, '+1.000001');
  assert.equal(result.expires, later + 20000);
  for (const patch of [{ mint: other }, { flagged: true }, { updated: now }, { decimals: 9 }, { program: 'unknown' }]) {
    await assert.rejects(testExit(patch));
  }
  for (const reading of [{ at: now }, { at: later + 1 }, { blocked: 'Non-transferable' }, { at: later, conflict: true }, {}]) {
    await assert.rejects(testExit({}, reading));
  }
  for (const units of ['0', '1&amount=2', '18446744073709551616', 123]) {
    await assert.rejects(testExit({}, undefined, { ...position, units }));
  }
  assert.deepEqual(requests, [`/swap/v2/order?inputMint=${mint}&outputMint=${usd}&amount=9007199254740993`]);
});

test('a wrong leg, transaction, cancellation, missing return or stale quote cannot produce an estimate', async () => {
  for (const patch of [{ inputMint: other }, { outputMint: other }, { inAmount: '1' }, { outAmount: '0' },
    { outAmount: '18446744073709551616' }, { transaction: 'unexpected' }, { transaction: undefined },
    { swapMode: 'ExactOut' }, { errorCode: 1 }, { errorCode: 0 }, { error: '' }, { router: 'unknown' }]) {
    let calls = 0;
    await assert.rejects(exitPreview(mint, '25', new AbortController().signal, path => leg(path, patch && ++calls === 2 ? patch : {})),
      /return quote/);
    assert.equal(calls, 2);
  }
  const controller = new AbortController();
  let calls = 0;
  await assert.rejects(exitPreview(mint, '25', controller.signal, path => { calls++; controller.abort(); return leg(path); }));
  assert.equal(calls, 1);
  const times = [now, now + 30000];
  await assert.rejects(exitPreview(mint, '25', new AbortController().signal, leg, () => times.shift()), /expired/);
});
