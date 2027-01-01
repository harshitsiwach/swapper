import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { createServer } from 'node:http';
import test from 'node:test';
import swapper from '../../api/swapper.js';
import { requestBody } from '../../request-body.js';
import config from '../../vercel.json' with { type: 'json' };
import { launchPaths, siteHeaders } from './routes.js';

test('Vercel serves the same app links and headers as Node without rewriting API or asset misses to HTML', () => {
  const policy = config.headers.find(rule => rule.source === '/(.*)');
  assert.deepEqual(Object.fromEntries(policy.headers.map(({ key, value }) => [key, value])), siteHeaders);
  const rewrite = path => config.rewrites.find(rule => new RegExp(`^${rule.source}$`).test(path))?.destination;
  for (const path of launchPaths) {
    if (path !== '/' && path !== '/index.html') assert.equal(rewrite(path), '/index.html', path);
  }
  for (const path of ['/rift/quote', '/rift/order', '/market-news/decrypt', '/mint-check/mint', '/invites', '/perps-release']) {
    assert.equal(rewrite(path), '/api/swapper', path);
  }
  for (const path of ['/sw.js', '/manifest.webmanifest', '/assets/missing.js', '/invite/other', '/missing']) {
    assert.equal(rewrite(path), undefined, path);
  }
});

test('a buffered POST replayed as events respects the byte limit across chunks', async () => {
  const replay = limit => {
    const req = new EventEmitter();
    const read = requestBody(req, limit);
    req.emit('data', Buffer.from('{"a":'));
    req.emit('data', Buffer.from('1}'));
    req.emit('end');
    return read;
  };
  assert.equal((await replay(7)).toString(), '{"a":1}');
  assert.equal(await replay(6), null);
});

test('the hosted API forwards only validated requests and fails closed without shared storage', async t => {
  const local = globalThis.fetch;
  const upstream = t.mock.method(globalThis, 'fetch', async () => Response.json({ route: [] }));
  const server = createServer(swapper).listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  const origin = `http://127.0.0.1:${server.address().port}`;
  const post = (path, data, from = origin) => local(origin + path, {
    method: 'POST', headers: { origin: from, 'Content-Type': 'application/json' }, body: JSON.stringify(data),
  });
  const vars = ['TURSO_AUTH_TOKEN', 'SWAPPER_PERPS_LIVE_ORIGIN', 'VERCEL_ENV', 'RIFT_API_KEY'];
  for (const key of vars) {
    const before = process.env[key];
    delete process.env[key];
    t.after(() => {
      if (before === undefined) delete process.env[key];
      else process.env[key] = before;
    });
  }
  process.env.VERCEL_ENV = 'preview';
  process.env.SWAPPER_PERPS_LIVE_ORIGIN = origin.replace('http:', 'https:');
  const release = await local(origin + '/perps-release');
  assert.equal(release.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await release.json(), { origin: null });
  assert.equal((await local(origin + '/perps-release?live=1')).status, 404);
  assert.equal((await local(origin + '/api/swapper')).status, 404);
  process.env.VERCEL_ENV = 'production';
  assert.deepEqual(await (await local(origin + '/perps-release')).json(), { origin: process.env.SWAPPER_PERPS_LIVE_ORIGIN });
  delete process.env.SWAPPER_PERPS_LIVE_ORIGIN;
  assert.deepEqual(await (await local(origin + '/perps-release')).json(), { origin: null });

  const data = { installation: 'a'.repeat(64) };
  assert.equal((await post('/invites', data, 'https://another.example')).status, 403);
  assert.equal((await post('/invites', { ...data, ref: 'bad' })).status, 400);
  const unavailable = await post('/invites', data);
  assert.equal(unavailable.status, 503);
  assert.equal(unavailable.headers.get('cache-control'), 'no-store');
  assert.equal(upstream.mock.callCount(), 0);

  const quote = { from: 'ethereum.eth', to: 'base.usdc', amount_in: '0.1' };
  assert.equal((await post('/rift/quote', { ...quote, extra: true })).status, 400);
  assert.equal((await post('/rift/quote', quote)).status, 200);
  assert.equal(upstream.mock.callCount(), 1);
  const [url, options] = upstream.mock.calls[0].arguments;
  assert.equal(url, 'https://api.rift.trade/quote');
  assert.deepEqual(JSON.parse(options.body), quote);
});
