import { createHash, randomInt } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { requestBody } from './request-body.js';
import { invitePattern } from './src/lib/invites.js';

const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const local = fileURLToPath(new URL('./.swappy.local/invites.sqlite', import.meta.url));

const schema = [
  `CREATE TABLE IF NOT EXISTS invites (
    owner TEXT PRIMARY KEY, code TEXT UNIQUE NOT NULL,
    inviter TEXT REFERENCES invites(code), CHECK(inviter <> code)
  )`,
  'CREATE INDEX IF NOT EXISTS accepted ON invites(inviter)',
];

// Check the whole invite chain in the same write transaction as the claim.
// Invalid codes create no record; a retry can never replace a code or inviter.
const claim = `WITH RECURSIVE chain(code) AS (
    SELECT code FROM invites WHERE code = :ref
    UNION SELECT inviter FROM invites JOIN chain ON invites.code = chain.code WHERE inviter IS NOT NULL
  )
  INSERT INTO invites(owner, code, inviter)
  SELECT :owner, :code, :ref WHERE :ref IS NULL OR EXISTS (SELECT 1 FROM chain)
  ON CONFLICT(owner) DO UPDATE SET inviter = excluded.inviter
  WHERE invites.inviter IS NULL AND excluded.inviter IS NOT NULL
    AND invites.code NOT IN (SELECT code FROM chain)`;
const lookup = `SELECT code, inviter,
    (SELECT count(*) FROM invites i WHERE i.inviter = m.code) AS accepted,
    EXISTS (SELECT 1 FROM invites WHERE code = :ref) AS known
  FROM invites m WHERE owner = :owner`;

function bindings({ installation, ref = null }) {
  return { owner: createHash('sha256').update(installation).digest('hex'), ref };
}

function newCode() {
  return Array.from({ length: 8 }, () => alphabet[randomInt(alphabet.length)]).join('');
}

function reply(row, ref) {
  if (row && (!ref || row.inviter === ref)) return { code: row.code, inviter: row.inviter, accepted: row.accepted };
  if (row?.inviter) return { error: 'This installation already accepted an invitation.' };
  if (!row?.known) return { error: 'Code not found. Check all eight characters.' };
  return { error: 'Choose a code outside your own invite chain.' };
}

// One pseudonymous record per installation. The public code cannot authorize
// a claim on behalf of its owner. Never store raw installation IDs or wallets.
export function inviteStore(file = process.env.SWAPPER_INVITE_DB || local) {
  const { DatabaseSync } = process.getBuiltinModule('node:sqlite');
  if (file !== ':memory:') mkdirSync(dirname(resolve(file)), { recursive: true, mode: 0o700 });
  const db = new DatabaseSync(file);
  db.exec(`PRAGMA busy_timeout=2000; ${schema.join(';')}`);
  const write = db.prepare(claim);
  const read = db.prepare(lookup);
  function atomic(work) {
    db.exec('BEGIN IMMEDIATE');
    try {
      const result = work();
      db.exec('COMMIT');
      return result;
    } catch (error) {
      // A busy COMMIT leaves the transaction open on this shared connection.
      db.exec('ROLLBACK');
      throw error;
    }
  }
  return {
    close: () => db.close(),
    request(data) {
      const args = bindings(data);
      return atomic(() => {
        write.run({ ...args, code: newCode() });
        return reply(read.get(args), args.ref);
      });
    },
  };
}

export function hostedInviteStore(client) {
  let ready = false;
  return {
    async request(data) {
      const args = bindings(data);
      // libSQL's write batch runs on the primary and rolls back as a unit.
      const results = await client.batch([
        ...(ready ? [] : schema),
        { sql: claim, args: { ...args, code: newCode() } },
        { sql: lookup, args },
      ], 'write');
      ready = true;
      return reply(results.at(-1).rows[0], args.ref);
    },
  };
}

let store;
function localInvite(data) {
  store ??= inviteStore();
  return store.request(data);
}

const requests = new Map();
let reset = 0;
export async function invites(req, res, { request = localInvite, peer = req.socket.remoteAddress } = {}) {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  const fail = (status, error) => res.writeHead(status).end(JSON.stringify({ error }));
  if (req.url !== '/invites' || req.method !== 'POST') return fail(404, 'Unknown request.');
  if (req.headers['content-type']?.split(';')[0] !== 'application/json') return fail(415, 'Expected JSON.');
  if (Date.now() > reset) { requests.clear(); reset = Date.now() + 60_000; }
  if ((requests.get(peer) || 0) >= 60) return fail(429, 'Try again in a minute.');
  requests.set(peer, (requests.get(peer) || 0) + 1);
  const bytes = await requestBody(req, 512);
  if (!bytes) return fail(413, 'Request too large.');
  let data;
  try { data = JSON.parse(bytes.toString()); } catch { /* invalid */ }
  if (typeof data?.installation !== 'string' || !/^[a-f0-9]{64}$/.test(data.installation) ||
      Object.keys(data).some(key => !['installation', 'ref'].includes(key)) ||
      ('ref' in data && (typeof data.ref !== 'string' || !invitePattern.test(data.ref)))) {
    return fail(400, 'Check the invite code.');
  }
  try {
    const result = await request(data);
    res.writeHead(result.error ? 409 : 200).end(JSON.stringify(result));
  } catch { fail(503, 'Invites are unavailable. Try again later.'); }
}
