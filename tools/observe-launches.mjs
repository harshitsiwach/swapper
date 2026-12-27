// Local research only. Independent of the app, its watchlists and Jupiter.
import { mkdirSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';
import { base58 } from '@scure/base';
import { PublicKey } from '@solana/web3.js';

// pump-fun/pump-public-docs, idl/pump.json at e244b35ba70864c029411e81ed1bbd4dee4d2926.
const program = new PublicKey('6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P');
const creates = new Set(['181ec828051c0777', 'd6904cec5f8b31b4']);
const curveTag = Buffer.from([23, 183, 248, 55, 96, 216, 172, 96]);
const horizons = [0, 60, 300, 900, 3600, 21600, 86400, 604800];
const validTime = n => Number.isSafeInteger(n) && n > 0;

export function createdIn(block) {
  const rows = new Map();
  if (!validTime(block?.blockTime) || !Array.isArray(block.transactions)) throw new Error('Incomplete block');
  for (const { transaction, meta } of block.transactions) {
    if (meta?.err === undefined) throw new Error('Incomplete transaction metadata');
    if (meta.err !== null) continue;
    const message = transaction.message;
    const keys = [...message.accountKeys, ...meta.loadedAddresses?.writable ?? [], ...meta.loadedAddresses?.readonly ?? []];
    const index = keys.indexOf(program.toBase58());
    if (index < 0) continue;
    const inner = meta.innerInstructions?.flatMap(group => group.instructions) ?? [];
    for (const ix of [...message.instructions, ...inner]) {
      if (ix.programIdIndex !== index || ix.accounts.length < 14 || ix.data.length > 1800) continue;
      if (!creates.has(Buffer.from(base58.decode(ix.data)).subarray(0, 8).toString('hex'))) continue;
      const mint = new PublicKey(keys[ix.accounts[0]]);
      const [curve] = PublicKey.findProgramAddressSync([Buffer.from('bonding-curve'), mint.toBuffer()], program);
      if (curve.toBase58() === keys[ix.accounts[2]]) rows.set(mint.toBase58(), curve.toBase58());
    }
  }
  return rows;
}

export function decodeCurve(account) {
  if (account === null) return { state: 'missing' };
  if (account?.owner !== program.toBase58() || account.executable !== false ||
      account.data?.[1] !== 'base64' || typeof account.data[0] !== 'string') return { state: 'unrecognized' };
  const data = Buffer.from(account.data[0], 'base64');
  if (data.length < 115 || !data.subarray(0, 8).equals(curveTag) ||
      data[48] > 1 || data[81] > 1 || data[82] > 1) return { state: 'unrecognized' };
  // The default pubkey at offset 83 is native SOL. Never interpret another
  // quote currency, a completed curve or an unusual launch as lost liquidity.
  if (data.subarray(83, 115).some(Boolean)) return { state: 'other_currency' };
  if (data[81]) return { state: 'mayhem' };
  if (data[48]) return { state: 'complete' };
  return { state: 'observed', lamports: data.readBigUInt64LE(32).toString(), tokens: data.readBigUInt64LE(24).toString() };
}

export function journal(db) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS samples (slot INTEGER PRIMARY KEY, block_time INTEGER NOT NULL, launches INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS discovery_gaps (slot INTEGER UNIQUE, missed_at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS launches (
      mint TEXT PRIMARY KEY, curve TEXT NOT NULL UNIQUE, launch_slot INTEGER NOT NULL REFERENCES samples(slot)
    );
    CREATE TABLE IF NOT EXISTS readings (
      mint TEXT NOT NULL REFERENCES launches(mint), horizon_s INTEGER NOT NULL, due INTEGER NOT NULL,
      checked_slot INTEGER, checked_at INTEGER, state TEXT NOT NULL DEFAULT 'pending',
      reserve_lamports TEXT, reserve_tokens TEXT, PRIMARY KEY(mint, horizon_s)
    );
    CREATE INDEX IF NOT EXISTS pending ON readings(due) WHERE state='pending';
  `);
  function atomic(work) {
    db.exec('BEGIN IMMEDIATE');
    try { work(); db.exec('COMMIT'); }
    catch (error) { db.exec('ROLLBACK'); throw error; }
  }
  const add = db.prepare('INSERT OR IGNORE INTO samples VALUES (?, ?, ?)');
  // NULL means getSlot itself failed. A successful backfill resolves a known
  // slot without erasing its first miss or inventing a launch count.
  const miss = db.prepare('INSERT INTO discovery_gaps VALUES (?, ?) ON CONFLICT(slot) DO NOTHING');
  const gaps = db.prepare(`SELECT count(*) AS n FROM discovery_gaps
    LEFT JOIN samples USING(slot) WHERE samples.slot IS NULL`);
  const launch = db.prepare('INSERT INTO launches VALUES (?, ?, ?)');
  const plan = db.prepare('INSERT INTO readings (mint, horizon_s, due) VALUES (?, ?, ?)');
  const due = db.prepare(`SELECT mint, curve, launch_slot, min(due) AS target FROM readings
    JOIN launches USING(mint) WHERE state='pending' AND due<=? GROUP BY mint ORDER BY target, mint LIMIT 100`);
  const finish = db.prepare(`UPDATE readings SET checked_slot=?, checked_at=?, state=?, reserve_lamports=?, reserve_tokens=?
    WHERE mint=? AND state='pending' AND due BETWEEN ? AND ?`);
  const stats = db.prepare(`SELECT state, count(*) AS count FROM readings GROUP BY state ORDER BY state`);
  return {
    missed(slot, at) {
      miss.run(validTime(slot) ? slot : null, at);
    },
    discover(slot, block) {
      if (!validTime(slot)) throw new Error('Invalid launch slot');
      const launches = createdIn(block);
      atomic(() => {
        if (!add.run(slot, block.blockTime, launches.size).changes) return;
        for (const [mint, curve] of launches) {
          launch.run(mint, curve, slot);
          for (const seconds of horizons) plan.run(mint, seconds, block.blockTime + seconds);
        }
      });
      return launches.size;
    },
    async check(rpc, now) {
      const rows = due.all(now);
      if (!rows.length) return;
      const minContextSlot = Math.max(...rows.map(r => r.launch_slot));
      const { context, value } = await rpc('getMultipleAccounts', [rows.map(r => r.curve), {
        encoding: 'base64', commitment: 'finalized', minContextSlot, dataSlice: { offset: 0, length: 115 },
      }]);
      if (!validTime(context?.slot) || context.slot < minContextSlot || !Array.isArray(value) || value.length !== rows.length) {
        throw new Error('Incomplete account batch');
      }
      const at = await rpc('getBlockTime', [context.slot]);
      if (!validTime(at) || at > now + 30) throw new Error('Invalid observation time');
      atomic(() => rows.forEach(({ mint }, i) => {
        const row = decodeCurve(value[i]);
        // A late sample is evidence only at its actual slot. The 45 s window
        // cannot overlap the next target, even across restarts or backfills.
        finish.run(context.slot, at, 'gap', null, null, mint, 0, at - 46);
        finish.run(context.slot, at, row.state, row.lamports ?? null, row.tokens ?? null, mint, at - 45, at);
      }));
    },
    report(now) {
      const overdue = db.prepare("SELECT count(*) AS n FROM readings WHERE state='pending' AND due < ?").get(now - 45);
      return { ...Object.fromEntries(stats.all().map(r => [r.state, r.count])),
        overdue: overdue.n, discoveryGaps: gaps.get().n };
    },
  };
}

async function rpc(method, params) {
  const response = await fetch('https://api.mainnet-beta.solana.com', {
    method: 'POST', credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(15000),
    headers: { 'content-type': 'application/json' }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  });
  if (!response.ok) throw new Error(`${method}: HTTP ${response.status}`);
  const data = await response.json();
  if (data.id !== 1 || data.error || data.result == null) throw new Error(`${method}: ${data.error?.code ?? 'missing result'}`);
  return data.result;
}

async function main() {
  const { values } = parseArgs({ options: {
    samples: { type: 'string', default: '1' }, slot: { type: 'string' }, follow: { type: 'boolean' },
  } });
  const count = Number(values.samples), backfill = Number(values.slot);
  if (!validTime(count) || count > 60 || (values.slot != null && (!validTime(backfill) || count !== 1 || values.follow))) {
    throw new Error('Use --samples 1..60 [--follow] or --slot <one finalized slot>');
  }
  const folder = new URL('../.swappy.local/radar/', import.meta.url);
  mkdirSync(folder, { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(fileURLToPath(new URL('launches.sqlite', folder)));
  const records = journal(db);
  try {
    for (let n = 0; n < count; n++) {
      const start = Date.now();
      let slot;
      try {
        if (!values.follow) {
          slot = backfill || (await rpc('getSlot', [{ commitment: 'finalized' }])) - 20;
          if (!validTime(slot)) throw new Error('Invalid finalized slot');
          const block = await rpc('getBlock', [slot, { encoding: 'json', commitment: 'finalized', rewards: false,
            transactionDetails: 'full', maxSupportedTransactionVersion: 1 }]);
          console.log(`Finalized sample ${slot}: ${records.discover(slot, block)} launches`);
        }
      } catch (error) {
        process.exitCode = 1;
        records.missed(slot, Math.floor(start / 1000));
        console.error('Missed discovery slot:', slot ?? 'unknown', error.message);
      }
      const now = Math.floor(Date.now() / 1000);
      try { await records.check(rpc, now); }
      catch (error) { process.exitCode = 1; console.error('Read pending:', error.message); }
      console.log(new Date().toISOString(), records.report(now));
      if (n + 1 < count) await sleep(Math.max(1000, start + 30000 - Date.now()));
    }
  } finally { db.close(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();
