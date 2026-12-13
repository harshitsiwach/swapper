import { createPrivateKey, sign } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { connect } from 'node:http2'

function encode(object) {
  return Buffer.from(JSON.stringify(object)).toString('base64url')
}

export function provider(env, open = connect, read = readFileSync) {
  const { APNS_KEY_ID: kid, APNS_TEAM_ID: iss, APNS_ENV: mode, APNS_BUNDLE_ID: bundle = 'com.swapper.ios' } = env
  if (!kid || !iss || !['sandbox', 'production'].includes(mode) || !env.APNS_KEY_PATH) {
    throw new Error('Set APNS_KEY_ID, APNS_TEAM_ID, APNS_ENV and APNS_KEY_PATH before starting')
  }
  const key = createPrivateKey(read(env.APNS_KEY_PATH))
  if (key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error('Expected an APNs P-256 key')
  const host = mode === 'sandbox' ? 'https://api.sandbox.push.apple.com' : 'https://api.push.apple.com'
  let session, authorization, refresh = 0
  return async (token, kind, id, body) => {
    const now = Math.floor(Date.now() / 1000)
    if (now >= refresh) {
      const claims = `${encode({ alg: 'ES256', kid })}.${encode({ iss, iat: now })}`
      const signature = sign('sha256', Buffer.from(claims), { key, dsaEncoding: 'ieee-p1363' })
      authorization = `bearer ${claims}.${signature.toString('base64url')}`
      refresh = now + 45 * 60
    }
    if (!session || session.closed || session.destroyed) {
      session = open(host)
      session.on('error', () => console.warn('APNs connection unavailable'))
    }
    const live = kind === 'activities'
    const stream = session.request({
      ':method': 'POST', ':path': `/3/device/${token}`, authorization,
      'apns-topic': live ? `${bundle}.push-type.liveactivity` : bundle,
      'apns-push-type': live ? 'liveactivity' : 'alert',
      'apns-priority': live && body.aps.event !== 'end' ? '5' : '10',
      'apns-expiration': String(now + (live ? 90 : 3600)),
      'apns-collapse-id': id
    })
    stream.setTimeout(10000, () => stream.destroy(new Error('APNs timeout')))
    let status, response = ''
    stream.on('response', headers => { status = headers[':status'] })
    stream.end(JSON.stringify(body))
    for await (const chunk of stream) response += chunk
    if (status === 200) return 'accepted'
    if (status === 410 || (status === 400 && JSON.parse(response).reason === 'BadDeviceToken')) return 'invalid'
    return 'retry'
  }
}
