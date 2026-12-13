import { createHash } from 'node:crypto'
import { DatabaseSync } from 'node:sqlite'
import { setTimeout as sleep } from 'node:timers/promises'

const currencies = new Set('BTC ETH SOL USDC USDT PYUSD BNB POL XPL HYPE JITOSOL USD'.split(' '))
const terminal = new Set(['delivered', 'refunded', 'expired', 'underfunded', 'frozen'])
const statuses = new Set(['awaiting_deposit', 'funded', 'executing', ...terminal])
const uuid = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i
const token = /^(?:[a-f0-9]{2}){32,128}$/
const scale = 10n ** 18n

function scaled(value) {
  if (typeof value !== 'string' || value.length > 100 || !/^\d+(?:\.\d{1,18})?$/.test(value)) return null
  const [integer, fraction = ''] = value.split('.')
  return BigInt(integer + fraction.padEnd(18, '0')) || null
}

export function matches({ base, counter, direction, target }, rates) {
  const denominator = scaled(rates[base])
  const numerator = scaled(rates[counter])
  const limit = scaled(target)
  if (!denominator || !numerator || !limit || scaled(rates.USD) !== scale) return false
  const difference = numerator * scale - limit * denominator
  return direction === 'above' ? difference >= 0n : difference <= 0n
}

export function livePayload(status, now, deadline) {
  const end = terminal.has(status)
  const expiry = status === 'awaiting_deposit' ? Date.parse(deadline) / 1000 : NaN
  const stale = Number.isFinite(expiry) ? Math.min(Math.floor(expiry), now + 90) : now + 90
  return { aps: {
    timestamp: now, event: end ? 'end' : 'update',
    // JSONEncoder's default Date is seconds since the Apple reference date (2001).
    'content-state': { status, checkedAt: now - 978307200 },
    ...(end ? { 'dismissal-date': now + 180 } : { 'stale-date': stale })
  } }
}

function validate(condition) {
  if (!condition) throw new TypeError('Invalid subscription')
}

function subscriptions(kind, body) {
  validate(Array.isArray(body?.items) && body.items.length <= (kind === 'prices' ? 64 : 8))
  const ids = new Set()
  return body.items.map(item => {
    const price = kind === 'prices'
    const id = price ? item?.id : item?.orderId
    const destination = price ? body.token : item?.token
    validate(typeof id === 'string' && uuid.test(id) && !ids.has(id.toLowerCase()))
    validate(typeof destination === 'string' && token.test(destination))
    ids.add(id.toLowerCase())
    if (price) {
      const { base, counter, direction, target } = item
      validate(currencies.has(base) && base !== 'USD' && currencies.has(counter) && counter !== base)
      validate(['above', 'below'].includes(direction) && scaled(target))
      return { id, token: destination, spec: JSON.stringify({ base, counter, direction, target }) }
    }
    validate(typeof item.pending === 'boolean')
    return { id, token: destination, spec: JSON.stringify({ pending: item.pending }) }
  })
}

export function openMonitor(path) {
  const db = new DatabaseSync(path)
  db.exec(`PRAGMA journal_mode=WAL;
    CREATE TABLE IF NOT EXISTS watches (
      owner TEXT, kind TEXT, id TEXT, token TEXT NOT NULL, spec TEXT NOT NULL,
      expires INTEGER NOT NULL, hit INTEGER, sent INTEGER, status TEXT,
      PRIMARY KEY (owner, kind, id)
    )`)
  const get = db.prepare('SELECT * FROM watches WHERE owner=? AND kind=? AND id=?')
  const remove = db.prepare('DELETE FROM watches WHERE owner=? AND kind=? AND id=?')
  const byOwner = db.prepare('SELECT * FROM watches WHERE owner=? AND kind=?')
  const upsert = db.prepare(`INSERT INTO watches(owner,kind,id,token,spec,expires) VALUES(?,?,?,?,?,?)
    ON CONFLICT(owner,kind,id) DO UPDATE SET token=excluded.token, spec=excluded.spec, expires=excluded.expires`)
  const mark = db.prepare('UPDATE watches SET hit=? WHERE owner=? AND kind=? AND id=?')
  const sent = db.prepare('UPDATE watches SET sent=?, status=? WHERE owner=? AND kind=? AND id=? AND token=?')
  const prune = db.prepare('DELETE FROM watches WHERE expires<=?')
  const pending = db.prepare("SELECT * FROM watches WHERE kind=? AND (kind='activities' OR sent IS NULL)")

  // Each PUT replaces one installation's complete set for this kind. Retain
  // triggered rows until the phone reconciles, even if a response is lost.
  function replace(owner, kind, body, now) {
    const items = subscriptions(kind, body)
    db.exec('BEGIN IMMEDIATE')
    try {
      const current = byOwner.all(owner, kind)
      const hits = []
      for (const row of current) {
        const item = items.find(i => i.id === row.id)
        if (!item) remove.run(owner, kind, row.id)
        else if (kind === 'prices') {
          validate(item.spec === row.spec)
          if (row.sent) hits.push({ id: row.id, at: row.hit })
        }
      }
      const expires = now + (kind === 'prices' ? 30 * 86400 : 8 * 3600)
      for (const { id, token, spec } of items) upsert.run(owner, kind, id, token, spec, expires)
      db.exec('COMMIT')
      return { hits }
    } catch (error) {
      db.exec('ROLLBACK')
      throw error
    }
  }

  async function poll({ prices, order, push, now = () => Math.floor(Date.now() / 1000), warn = console.warn }) {
    prune.run(now())
    async function deliver(row, status, payload) {
      const key = [row.owner, row.kind, row.id]
      const current = get.get(...key)
      if (!current || current.token !== row.token || current.spec !== row.spec) return
      try {
        const result = await push(row.token, row.kind, row.id, payload)
        if (get.get(...key)?.token !== row.token) return
        if (result === 'invalid') {
          remove.run(...key)
          warn('APNs invalidated a subscription')
        } else if (result === 'accepted') {
          if (terminal.has(status)) remove.run(...key)
          else sent.run(now(), status, ...key, row.token)
        } else warn('APNs delivery deferred')
      } catch { warn('APNs unavailable; will retry') }
    }

    const alerts = pending.all('prices')
    let rates = {}
    if (alerts.some(row => !row.hit)) {
      try { rates = await prices() } catch { warn('Reference prices unavailable') }
    }
    for (const row of alerts) {
      const spec = JSON.parse(row.spec)
      if (!row.hit) {
        if (!matches(spec, rates)) continue
        // Store the hit first so a temporary APNs error can't lose a crossing.
        mark.run(now(), row.owner, row.kind, row.id)
      }
      await deliver(row, 'hit', {
        aps: { alert: { title: 'Price target reached', body: `${spec.base} / ${spec.counter} reached your target. Open Swapper for a fresh quote.` },
          category: 'PRICE_ALERT', sound: 'default' },
        alertID: row.id
      })
    }

    const grouped = Map.groupBy(pending.all('activities'), row => row.id)
    for (const [id, rows] of grouped) {
      let remote
      try { remote = await order(id) } catch { warn('Order refresh deferred'); continue }
      if (remote?.id !== id || !statuses.has(remote.status)) { warn('Invalid order response'); continue }
      for (const row of rows) {
        const status = remote.status === 'awaiting_deposit' && JSON.parse(row.spec).pending ? 'pending' : remote.status
        if (row.status === status && now() - row.sent < 60) continue
        await deliver(row, status, livePayload(status, now(), remote.deposit_deadline))
      }
    }
  }
  return { replace, poll, close: () => db.close() }
}

async function readJSON(url) {
  const response = await fetch(url, { signal: AbortSignal.timeout(10000), redirect: 'error', cache: 'no-store' })
  if (!response.ok) throw new Error('Upstream unavailable')
  return response.json()
}

export async function prices() {
  const { data } = await readJSON('https://api.coinbase.com/v2/exchange-rates?currency=USD')
  if (data?.currency !== 'USD' || scaled(data?.rates?.USD) !== scale) throw new Error('Invalid snapshot')
  return data.rates
}

// This single-process service queues all keyless Rift requests through one limiter.
let next = 0
export async function order(id) {
  validate(uuid.test(id))
  const start = Math.max(Date.now(), next)
  next = start + 1050
  if (start > Date.now()) await sleep(start - Date.now())
  return readJSON(`https://api.rift.trade/order/${id}`)
}

export function handler(monitor) {
  return async (req, res) => {
    res.setHeader('cache-control', 'no-store')
    res.setHeader('content-type', 'application/json')
    const match = /^\/v1\/(prices|activities)$/.exec(req.url)
    if (req.method !== 'PUT' || !match) return res.writeHead(404).end()
    const auth = req.headers.authorization
    if (!/^Bearer [a-f0-9]{64}$/.test(auth)) return res.writeHead(401).end()
    try {
      const chunks = []
      let size = 0
      for await (const chunk of req) {
        size += chunk.length
        if (size > 32768) return res.writeHead(413).end()
        chunks.push(chunk)
      }
      const owner = createHash('sha256').update(auth).digest('hex')
      const body = JSON.parse(Buffer.concat(chunks))
      const result = monitor.replace(owner, match[1], body, Math.floor(Date.now() / 1000))
      res.end(JSON.stringify(result))
    } catch (error) {
      res.writeHead(error instanceof TypeError || error instanceof SyntaxError ? 400 : 503).end()
    }
  }
}
