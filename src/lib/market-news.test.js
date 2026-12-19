import assert from 'node:assert/strict';
import test from 'node:test';
import { DOMParser } from '@xmldom/xmldom';
import { marketNews } from '../../market-news.js';
import { intel } from './market.js';

const published = new Date(Date.now() - 60000).toUTCString();
const desk = 'https://www.coindesk.com/markets/2026/01/12/bitcoin';
const decrypt = 'https://decrypt.co/12345/bitcoin';
const item = link => `<item><title>BTC &amp; ETH</title><link>${link}</link><pubDate>${published}</pubDate></item>`;
const rss = items => `<?xml version="1.0"?><rss><channel>${items}</channel></rss>`;

async function request(url, method = 'GET') {
  const res = {
    status: 200, headers: {},
    setHeader(name, value) { this.headers[name] = value; },
    writeHead(code) { this.status = code; return this; },
    end(body) { this.body = body; },
  };
  await marketNews({ url, method, headers: { cookie: 'fixture', authorization: 'fixture' } }, res,
    () => { res.next = true; });
  return res;
}

test('the RSS relay serves only fixed GET paths and shares one cookieless fetch per publisher', async t => {
  const fetch = t.mock.method(globalThis, 'fetch', async () => new Response(rss(item(desk))));
  assert.equal((await request('/')).next, true);
  for (const path of ['/market-news', '/market-news/unknown', '/market-news/coindesk?q=1', '/market-news/decrypt/']) {
    assert.equal((await request(path)).status, 404);
  }
  assert.equal((await request('/market-news/coindesk', 'POST')).status, 405);
  assert.equal(fetch.mock.callCount(), 0);
  const load = () => request('/market-news/coindesk');
  for (const result of [...await Promise.all([load(), load()]), await load()]) {
    assert.equal(result.status, 200);
    assert.ok(result.body.includes(`<link>${desk}</link>`));
    assert.ok(result.body.includes('<title>BTC &amp; ETH</title>'));
    assert.equal(result.headers['X-Content-Type-Options'], 'nosniff');
    assert.match(result.headers['Content-Type'], /^text\/plain/);
  }
  assert.equal(fetch.mock.callCount(), 1);
  const [url, init] = fetch.mock.calls[0].arguments;
  assert.equal(url, 'https://www.coindesk.com/arc/outboundfeeds/rss/');
  assert.equal(init.redirect, 'error');
  assert.equal(init.credentials, 'omit');
  assert.deepEqual(Object.keys(init.headers), ['accept']);
});

test('malformed, unsafe and oversized news feeds are unavailable and do not poison a retry', async t => {
  const load = () => request('/market-news/decrypt');
  let payload;
  t.mock.method(globalThis, 'fetch', async () => new Response(payload));
  for (payload of [
    '<rss><channel><item>', '<html><rss><channel><item/></channel></rss></html>',
    '<rss><item/></rss>', rss(item(decrypt)).replace('<rss>', '<!DOCTYPE rss><rss>'),
    '<!ENTITY name "test"><rss><channel><item/></channel></rss>',
    rss(item(decrypt) + '\0'), rss(item(decrypt) + 'a'.repeat(256000)),
    rss('<item><title>Title only</title></item>'), rss(item(desk)), rss(item('https://decrypt.co.other/12345/story')),
    rss(item('javascript:alert(1)')), rss(item(decrypt).replace(published, 'Wed, 01 Jan 2020 00:00:00 GMT')),
    rss(item(decrypt).replace(published, 'not a date')), rss(item(decrypt).replace('BTC &amp; ETH', ' ')),
  ]) {
    const error = await load();
    assert.equal(error.status, 503);
    assert.equal(error.body, 'Feed unavailable');
  }
  payload = rss(item(decrypt) + item('https://example.com/unrelated'));
  const retry = await load();
  assert.equal(retry.status, 200);
  assert.ok(retry.body.includes(`<link>${decrypt}</link>`));
  assert.ok(!retry.body.includes('example.com'));
});

test('a publisher whose last story ages out is retried at both cache layers without redating the other', async t => {
  let now = Date.parse(published) + 180000;
  t.mock.method(Date, 'now', () => now);
  const original = globalThis.DOMParser;
  globalThis.DOMParser = DOMParser;
  t.after(() => {
    if (original) globalThis.DOMParser = original;
    else delete globalThis.DOMParser;
  });
  const almostStale = new Date(now - 72 * 3600000 + 2000).toUTCString();
  const reads = { desk: 0, decrypt: 0 };
  t.mock.method(globalThis, 'fetch', async url => {
    if (url.startsWith('/market-news/')) {
      const { status, body } = await request(url);
      return new Response(body, { status });
    }
    if (url.startsWith('https://decrypt.co/')) {
      reads.decrypt++;
      return new Response(rss(item(decrypt).replace('BTC', 'SOL')));
    }
    reads.desk++;
    return new Response(rss(item(desk).replace(published, reads.desk === 1 ? almostStale : published)));
  });
  const first = await intel('news');
  assert.deepEqual(first.missing, []);
  now += 3000;
  const second = await intel('news');
  assert.deepEqual(second.missing, []);
  assert.deepEqual(reads, { desk: 2, decrypt: 1 });
  assert.equal(second.items.find(s => s.source === 'Decrypt').checked, first.checked);
});
