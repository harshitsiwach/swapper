import { createServer } from 'node:http'
import { setTimeout as sleep } from 'node:timers/promises'
import { provider } from './apns.mjs'
import { handler, openMonitor, order, prices } from './monitor.mjs'

process.umask(0o077)
const push = provider(process.env)
const monitor = openMonitor(process.env.SWAPPER_DB || 'swapper.sqlite')
const server = createServer({ requestTimeout: 15000 }, handler(monitor))
server.listen(Number(process.env.PORT || 8787), '127.0.0.1', () => {
  console.log(`Swapper monitor listening on loopback (${process.env.APNS_ENV})`)
})

// One worker, no overlapping samples. A slow provider never produces a burst
// of catch-up requests. The next cycle always refreshes the latest Rift state.
while (true) {
  const start = Date.now()
  try { await monitor.poll({ prices, order, push }) } catch { console.warn('Monitoring cycle failed') }
  const elapsed = Date.now() - start
  if (elapsed > 30000) console.warn('Monitoring lag (ms):', elapsed)
  await sleep(Math.max(1000, 30000 - elapsed))
}
