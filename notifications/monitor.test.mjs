import assert from 'node:assert/strict'
import { generateKeyPairSync, verify } from 'node:crypto'
import { createServer } from 'node:http'
import { connect, createServer as createHTTP2Server } from 'node:http2'
import { once } from 'node:events'
import test from 'node:test'
import { provider } from './apns.mjs'
import { handler, matches, openMonitor } from './monitor.mjs'

const id = '10000000-1234-4567-1234-000000000001'
const token = 'ab'.repeat(32)
const alert = { id, base: 'BTC', counter: 'SOL', direction: 'above', target: '1000' }
const rates = { USD: '1', BTC: '0.00001', SOL: '0.01' }
const now = () => 1800000000

test('local HTTP/2 APNs stand-in verifies signed requests, push topics and error handling', async t => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
  const frames = []
  const server = createHTTP2Server((request, response) => {
    frames.push(request.headers)
    request.resume()
    response.writeHead([200, 200, 410, 503][frames.length - 1])
    response.end()
  }).listen(0, '127.0.0.1')
  await once(server, 'listening')
  const client = connect(`http://127.0.0.1:${server.address().port}`)
  t.after(() => { client.close(); server.close() })
  const push = provider({ APNS_TEAM_ID: 'test', APNS_KEY_ID: 'test', APNS_ENV: 'sandbox', APNS_KEY_PATH: 'dummy' },
    host => { assert.equal(host, 'https://api.sandbox.push.apple.com'); return client },
    () => privateKey.export({ format: 'pem', type: 'pkcs8' }))
  assert.equal(await push(token, 'prices', id, { aps: {} }), 'accepted')
  assert.equal(await push(token, 'activities', id, { aps: { event: 'update' } }), 'accepted')
  assert.equal(await push(token, 'activities', id, { aps: { event: 'end' } }), 'invalid')
  assert.equal(await push(token, 'prices', id, { aps: {} }), 'retry')
  assert.equal(frames[0]['apns-topic'], 'com.swapper.ios')
  assert.equal(frames[0]['apns-push-type'], 'alert')
  assert.equal(frames[1]['apns-topic'], 'com.swapper.ios.push-type.liveactivity')
  assert.equal(frames[1]['apns-push-type'], 'liveactivity')
  assert.equal(frames[1]['apns-priority'], '5')
  const [header, claims, signature] = frames[0].authorization.slice(7).split('.')
  assert.ok(verify('sha256', Buffer.from(`${header}.${claims}`), { key: publicKey, dsaEncoding: 'ieee-p1363' },
    Buffer.from(signature, 'base64url')))
})

test('cross rates are inclusive, unrounded, and reject missing or invalid inputs', () => {
  assert.equal(matches(alert, rates), true)
  assert.equal(matches({ ...alert, target: '1000.000000000000000001' }, rates), false)
  assert.equal(matches({ ...alert, direction: 'below' }, rates), true)
  for (const BTC of ['0', undefined, '-1', '1e-5', 0.00001]) assert.equal(matches(alert, { ...rates, BTC }), false)
})

test('one-shot hits survive delivery failures, resync and changing market conditions', async t => {
  const monitor = openMonitor(':memory:')
  t.after(monitor.close)
  const save = () => monitor.replace('owner', 'prices', { token, items: [alert] }, now())
  save()
  let calls = 0
  const push = async (dest, kind, collapse, body) => {
    assert.equal(dest, token)
    assert.equal(collapse, body.alertID)
    assert.equal(kind, 'prices')
    assert.equal(body.aps.category, 'PRICE_ALERT')
    return ++calls === 1 ? 'retry' : 'accepted'
  }
  await monitor.poll({ now, prices: async () => rates, push, warn() {} })
  assert.deepEqual(save(), { hits: [] })
  await monitor.poll({ now, prices: async () => ({}), push })
  assert.deepEqual(save().hits, [{ id, at: now() }])
  await monitor.poll({ now, prices: async () => rates, push })
  assert.equal(calls, 2)
})

test('one read per order, no stale regression to awaiting, final APNs update omits private order fields', async t => {
  const monitor = openMonitor(':memory:')
  t.after(monitor.close)
  const save = (owner, pending) => monitor.replace(owner, 'activities', { items: [{ orderId: id, token, pending }] }, now())
  save('first', true)
  save('second', false)
  let reads = 0, status = 'awaiting_deposit'
  const payloads = []
  const order = async orderId => {
    reads++
    return { id: orderId, status, deposit_address: 'private', to_address: 'private', amount_in: '123' }
  }
  const push = async (_, __, ___, body) => { payloads.push(body.aps); return 'accepted' }
  await monitor.poll({ now, order, push })
  assert.equal(reads, 1)
  assert.deepEqual(payloads.map(p => p['content-state'].status).sort(), ['awaiting_deposit', 'pending'])
  assert.equal(payloads[0]['content-state'].checkedAt, now() - 978307200)
  assert.equal(payloads[0]['stale-date'], now() + 90)
  monitor.replace('first', 'activities', { items: [] }, now())
  status = 'refunded'
  await monitor.poll({ now, order, push })
  await monitor.poll({ now, order, push })
  assert.equal(reads, 2)
  assert.equal(payloads.length, 3)
  assert.equal(payloads.at(-1).event, 'end')
  assert.equal(payloads.at(-1)['content-state'].status, 'refunded')
  assert.doesNotMatch(JSON.stringify(payloads), /private|amount_in|10000000-/)
})

test('deletion during a fetch suppresses the push; expired and mismatched orders do not notify', async t => {
  const monitor = openMonitor(':memory:')
  t.after(monitor.close)
  monitor.replace('me', 'prices', { token, items: [alert] }, now())
  monitor.replace('me', 'activities', { items: [{ orderId: id, token, pending: false }] }, now())
  const prices = async () => { monitor.replace('me', 'prices', { items: [] }, now()); return rates }
  let attempted = 0
  const push = async () => { attempted++ }
  await monitor.poll({ now, prices, push, order: async () => ({ id: 'other', status: 'delivered' }), warn() {} })
  await monitor.poll({ now: () => now() + 8 * 3600, push, order: async () => ({ id, status: 'delivered' }) })
  assert.equal(attempted, 0)
})

test('loopback API scopes replace/delete to one installation and validates subscriptions atomically', async t => {
  const monitor = openMonitor(':memory:')
  const service = createServer(handler(monitor)).listen(0, '127.0.0.1')
  await once(service, 'listening')
  t.after(() => { service.close(); monitor.close() })
  const put = async (key, items) => (await fetch(`http://127.0.0.1:${service.address().port}/v1/prices`, {
    method: 'PUT', headers: { authorization: `Bearer ${key}` }, body: JSON.stringify({ token, items })
  })).status
  assert.equal(await put('bad', [alert]), 401)
  assert.equal(await put('a'.repeat(64), [alert]), 200)
  assert.equal(await put('b'.repeat(64), []), 200)
  assert.equal(await put('a'.repeat(64), [{ ...alert, target: '1e5' }]), 400)
  assert.equal(await put('a'.repeat(64), [alert, alert]), 400)
  let calls = 0
  await monitor.poll({ prices: async () => rates, push: async () => { calls++; return 'accepted' } })
  assert.equal(calls, 1)
})
