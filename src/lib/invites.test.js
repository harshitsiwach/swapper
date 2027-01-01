import { strict as assert } from 'node:assert';
import { randomUUID } from 'node:crypto';
import { unlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import test from 'node:test';
import { pathToFileURL } from 'node:url';
import { createClient } from '@libsql/client';
import { hostedInviteStore, inviteStore } from '../../invites.js';
import { inviteFrom, invitePattern } from './invites.js';

test('an invitation is accepted once across retries, never by the owner or a cycle', t => {
  const db = inviteStore(':memory:');
  t.after(() => db.close());
  const register = (installation, ref) => db.request({ installation, ref });
  const { code } = register('browser');
  assert.match(code, invitePattern);
  assert.ok(register('browser', code).error);
  assert.ok(register('iphone', 'NOTACODE').error);
  const phone = register('iphone', code);
  assert.equal(phone.inviter, code);
  assert.equal(register('iphone', code).code, phone.code);
  const android = register('android', phone.code);
  assert.equal(android.inviter, phone.code);
  assert.ok(register('browser', android.code).error);
  assert.ok(register('android', code).error);
  assert.equal(register('browser').accepted, 1);
  assert.equal(register('iphone').accepted, 1);
});

test('a blocked invite commit can be retried once the reader leaves and survives a restart', t => {
  const file = join(tmpdir(), `swapper-invites-${randomUUID()}.sqlite`);
  let store = inviteStore(file);
  const reader = new DatabaseSync(file);
  t.after(() => { reader.close(); store.close(); unlinkSync(file); });
  const owner = { installation: 'browser' };
  const guest = { installation: 'phone', ref: store.request(owner).code };

  // A read lock permits BEGIN IMMEDIATE and the write, but prevents COMMIT.
  reader.exec('BEGIN; SELECT code FROM invites');
  assert.throws(() => store.request(guest), /database is locked/);
  reader.exec('COMMIT');
  assert.equal(store.request(owner).accepted, 0);
  const { code } = store.request(guest);
  store.close();
  store = inviteStore(file);
  assert.equal(store.request(guest).code, code);
  assert.equal(store.request(owner).accepted, 1);
});

test('independent function instances share one libSQL claim without sharing raw installation IDs', async t => {
  const file = join(tmpdir(), `swapper-hosted-${randomUUID()}.sqlite`);
  const url = pathToFileURL(file).href;
  const first = createClient({ url }), second = createClient({ url });
  t.after(() => { first.close(); second.close(); unlinkSync(file); });
  const web = hostedInviteStore(first), mobile = hostedInviteStore(second);
  const browser = { installation: 'a'.repeat(64) }, phone = { installation: 'b'.repeat(64) };
  assert.ok((await web.request({ ...phone, ref: 'ABC23456' })).error);
  assert.equal((await second.execute('SELECT owner FROM invites')).rows.length, 0);

  const owner = await web.request(browser);
  const guest = await mobile.request(phone);
  const claim = { ...phone, ref: owner.code };
  const [accepted, retry] = await Promise.all([mobile.request(claim), web.request(claim)]);
  assert.deepEqual(accepted, retry);
  assert.equal(accepted.code, guest.code);
  assert.equal(accepted.inviter, owner.code);
  assert.ok((await web.request({ ...browser, ref: guest.code })).error);
  assert.ok((await web.request({ ...browser, ref: owner.code })).error);
  const another = await mobile.request({ installation: 'c'.repeat(64), ref: owner.code });
  assert.ok((await web.request({ ...phone, ref: another.code })).error);
  assert.equal((await hostedInviteStore(second).request(browser)).accepted, 2);
  const { rows } = await first.execute('SELECT owner FROM invites');
  assert.equal(rows.length, 3);
  assert.ok(rows.every(row => ![browser.installation, phone.installation].includes(row.owner)));
});

test('links supply only a single valid public code', () => {
  const parse = query => inviteFrom(new URL(`https://example.org/invite?${query}`));
  assert.equal(parse('ref=ABC23456'), 'ABC23456');
  assert.equal(inviteFrom(new URL('https://example.org/swap?ref=ABC23456#invite')), '');
  for (const invalid of ['ref=A0C23456', 'ref=ABC23456&ref=ABC23456', 'ref=ABC23456%2F', 'ref=',
    'ref=ABC23456&mode=live', 'accept=1&ref=ABC23456', 'ref=ABC23456#perps']) assert.equal(parse(invalid), '');
});
