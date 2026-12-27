import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { base58 } from '@scure/base';
import { PublicKey } from '@solana/web3.js';
import { createdIn, decodeCurve, journal } from './observe-launches.mjs';

const program = new PublicKey('6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P');
const mint = new PublicKey(Buffer.alloc(32, 17));
const [curve] = PublicKey.findProgramAddressSync([Buffer.from('bonding-curve'), mint.toBuffer()], program);
const create = { accounts: [1, 0, 2, ...Array(13).fill(3)], programIdIndex: 0,
  data: base58.encode(Uint8Array.from([214, 144, 76, 236, 95, 139, 49, 180, 0])) };
const message = { accountKeys: [program.toBase58(), mint.toBase58()], instructions: [] };
const meta = { err: null, loadedAddresses: { writable: [curve.toBase58()] }, innerInstructions: [{ instructions: [create] }] };
const block = { blockTime: 1000, transactions: [{ meta, transaction: { message } }] };

function account(change = () => {}) {
  const raw = Buffer.alloc(115);
  raw.set([23, 183, 248, 55, 96, 216, 172, 96]);
  raw.writeBigUInt64LE(10000000000000001n, 32);
  change(raw);
  return { data: [raw.toString('base64'), 'base64'], owner: program.toBase58(), executable: false };
}

test('only successful creates with a matching curve enter the sample, including lookups and inner calls', () => {
  assert.equal(createdIn(block).get(mint.toBase58()), curve.toBase58());
  for (const patch of [{ err: 'failed' }, { loadedAddresses: { writable: [mint.toBase58()] } }]) {
    assert.equal(createdIn({ ...block, transactions: [{ transaction: { message }, meta: { ...meta, ...patch } }] }).size, 0);
  }
  assert.equal(decodeCurve(account()).lamports, '10000000000000001');
  for (const [offset, state] of [[0, 'unrecognized'], [48, 'complete'], [81, 'mayhem'], [114, 'other_currency']]) {
    assert.deepEqual(decodeCurve(account(raw => { raw[offset] = 1; })), { state });
  }
  assert.deepEqual(decodeCurve(null), { state: 'missing' });
});

test('failed discoveries survive restarts without inventing an empty block or a slot', t => {
  const db = new DatabaseSync(':memory:');
  t.after(() => db.close());
  const records = journal(db);
  const incomplete = { ...block, transactions: [{ transaction: { message }, meta: null }] };
  assert.throws(() => records.discover(500, incomplete), /Incomplete/);
  records.missed(500, 1001);
  records.missed(500, 1031);
  records.missed(undefined, 1061);
  assert.equal(db.prepare('SELECT count(*) AS n FROM samples').get().n, 0);
  const resumed = journal(db);
  assert.equal(resumed.report(1070).discoveryGaps, 2);
  resumed.discover(500, block);
  assert.equal(resumed.report(1070).discoveryGaps, 1);
  assert.equal(db.prepare('SELECT launches FROM samples WHERE slot=500').get().launches, 1);
  assert.equal(db.prepare('SELECT count(*) AS n FROM discovery_gaps').get().n, 2, 'retain missed attempts after backfill');
});

test('restarts do not duplicate discoveries and late, incomplete and ended samples never become zeros', async t => {
  const db = new DatabaseSync(':memory:');
  t.after(() => db.close());
  journal(db).discover(500, block);
  const records = journal(db);
  records.discover(500, block);
  assert.deepEqual(records.report(1130), { pending: 8, overdue: 2, discoveryGaps: 0 });
  const read = (at, value) => records.check(async method => method === 'getBlockTime' ? at :
    { context: { slot: at }, value }, at);
  await assert.rejects(read(1010, []));
  await read(1010, [account()]);
  await read(1310, [account(raw => { raw[48] = 1; })]);
  await read(1921, [null]);
  assert.deepEqual(records.report(1921), { observed: 1, gap: 1, complete: 1, missing: 1, pending: 4, overdue: 0, discoveryGaps: 0 });
  assert.equal(db.prepare('SELECT count(reserve_lamports) AS n FROM readings').get().n, 1);
});
