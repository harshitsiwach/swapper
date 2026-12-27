import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';
import { apiRoutes } from '../../server.js';
import { checkShield, staleShield } from './shield.js';

const mint = '8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR';
const program = 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb';
const authority = 'CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8';
const at = Math.floor(Date.now() / 1000) * 1000;
const row = { mint, program, decimals: 6, updated: at, mintControl: 'Disabled', freezeControl: 'Unknown' };
const reading = { mint, program, decimals: 6, supply: '18446744073709551615', slot: 441, at, canMint: true, canFreeze: false, extensions: [] };
const info = { isInitialized: true, supply: reading.supply, decimals: 6, mintAuthority: authority,
  freezeAuthority: null, extensions: [{ extension: 'tokenMetadata', state: { name: 'untrusted' } },
    { extension: 'transferHook' }, { extension: 'newType' }, { extension: 'anotherType' }] };
const data = { parsed: { type: 'mint', info }, program: 'spl-token-2022', space: 350 };
const account = { owner: program, executable: false, space: 350, data };

async function relay(t, upstream) {
  const server = createServer((req, res) => apiRoutes(req, res, () => res.writeHead(500).end(), upstream));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  return (id = mint, options) => fetch(`http://127.0.0.1:${server.address().port}/mint-check/${id}`, options);
}

test('the Shield relay only reads one finalized mint and its own slot time; it strips addresses and metadata', async t => {
  const calls = [];
  const load = await relay(t, async (url, options) => {
    const { body, headers, method, credentials, redirect } = options;
    calls.push({ url, headers, method, credentials, redirect, request: JSON.parse(body) });
    const { id } = JSON.parse(body);
    const result = id === 'getBlockTime' ? at / 1000 : { context: { slot: 441 }, value: account };
    return Response.json({ id, jsonrpc: '2.0', result });
  });
  for (const id of ['SOL', '0'.repeat(32), mint + '?taker=x', mint + '/' + authority, `${mint},${authority}`]) {
    assert.equal((await load(id)).status, 404);
  }
  assert.equal((await load(mint, { method: 'POST' })).status, 405);
  assert.equal((await load(mint, { headers: { origin: 'https://other.example' } })).status, 403);
  assert.equal(calls.length, 0);
  const res = await load(mint, { headers: { cookie: 'fixture', authorization: 'fixture' } });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await res.json(), { ...reading, extensions: ['tokenMetadata', 'transferHook', 'unreviewed'] });
  const call = (method, params) => ({
    url: 'https://api.mainnet-beta.solana.com', headers: { 'content-type': 'application/json' },
    method: 'POST', credentials: 'omit', redirect: 'error', request: { jsonrpc: '2.0', id: method, method, params },
  });
  assert.deepEqual(calls, [call('getAccountInfo', [mint, { commitment: 'finalized', encoding: 'jsonParsed' }]),
    call('getBlockTime', [441])]);
});

test('a missing authority is not a disabled authority; reject malformed mints, incomplete snapshots and stale slots', async t => {
  let value, clock = at / 1000, badId = false;
  const load = await relay(t, async (_, { body }) => {
    const { id } = JSON.parse(body);
    const result = id === 'getBlockTime' ? clock : { context: { slot: 441 }, value };
    return Response.json({ id: badId ? 'other' : id, jsonrpc: '2.0', result });
  });
  const withInfo = patch => ({ ...account, data: { ...data, parsed: { type: 'mint', info: { ...info, ...patch } } } });
  for (value of [null, { ...account, executable: true }, { ...account, owner: authority },
    { ...account, data: { ...data, parsed: { type: 'account', info } } }, withInfo({ mintAuthority: undefined }),
    withInfo({ isInitialized: false }), withInfo({ freezeAuthority: false }), withInfo({ extensions: undefined }),
    withInfo({ supply: '18446744073709551616' }), withInfo({ extensions: [null] }),
    withInfo({ extensions: [{ extension: ' ' }] }), withInfo({ extensions: [info.extensions[0], info.extensions[0]] })]) {
    assert.equal((await load()).status, 503);
  }
  value = account;
  for (clock of [null, '0', at / 1000 - 300, at / 1000 + 120]) assert.equal((await load()).status, 503);
  clock = at / 1000;
  badId = true;
  assert.equal((await load()).status, 503);
});

test('Shield compares the selected mint, not the ticker, and never invents a missing Jupiter state', async () => {
  const check = (patch, token = row) => checkShield(token, new AbortController().signal,
    () => JSON.stringify({ ...reading, ...patch }), () => at);
  const result = await check({ extensions: ['metadataPointer', 'tokenMetadata', 'transferFeeConfig'] });
  assert.equal(result.supply, '18446744073709.551615');
  assert.equal(result.program, 'Token-2022');
  assert.equal(result.metadata, 'Metadata on mint');
  assert.deepEqual(result.extensions, ['transferFeeConfig']);
  assert.equal((await check({ supply: '0' })).supply, '0');
  assert.equal(result.mintControl, 'Active');
  assert.equal(result.freezeControl, 'Disabled');
  assert.equal(result.conflict, true);
  assert.equal((await check({ canMint: false })).conflict, false);
  assert.equal(staleShield(result, at + 300000), true);
  assert.equal(staleShield(result, at - 1), true);
  assert.match((await check({ decimals: 9 })).blocked, /differ/);
  assert.match((await check({ extensions: ['nonTransferable'] })).blocked, /does not allow/);
  for (const patch of [{ mint: authority }, { slot: 0 }, { at: at - 300000 }, { at: at + 1 }, { canFreeze: 'false' },
    { supply: undefined }, { supply: 1 }, { supply: '18446744073709551616' }, { supply: '-1' },
    { extensions: ['constructor'] }, { extensions: ['transferHook', 'transferHook'] }]) {
    await assert.rejects(check(patch));
  }
  let calls = 0;
  const get = () => { calls++; };
  await assert.rejects(checkShield(row, AbortSignal.abort(), get));
  await assert.rejects(checkShield({ ...row, updated: null }, new AbortController().signal, get));
  await assert.rejects(checkShield({ ...row, updated: at + 1 }, new AbortController().signal, get, () => at));
  assert.equal(calls, 0);
});
