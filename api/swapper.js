import { createClient } from '@libsql/client/http';
import { hostedInviteStore } from '../invites.js';
import { productionRoutes } from '../server.js';

let store;
function requestInvite(data) {
  if (!store) {
    const { TURSO_DATABASE_URL: url, TURSO_AUTH_TOKEN: authToken } = process.env;
    // Never fall back to an instance-local database on a serverless host.
    if (!authToken || !/^(?:libsql|https):\/\/[a-z0-9.-]+\.turso\.io\/?$/.test(url)) {
      throw new Error('Hosted invitations are not configured.');
    }
    store = hostedInviteStore(createClient({
      url: url.replace(/^libsql:/, 'https:'), authToken,
      fetch: request => fetch(request, { redirect: 'error', signal: AbortSignal.timeout(6000) }),
    }));
  }
  return store.request(data);
}

export default function swapper(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  return productionRoutes(req, res, error => res.writeHead(error ? 500 : 404).end(), {
    allowRelease: process.env.VERCEL_ENV === 'production',
    // Only this entry point trusts Vercel's edge-provided address for rate limiting.
    inviteOptions: { request: requestInvite, peer: req.headers['x-vercel-forwarded-for'] },
  });
}
