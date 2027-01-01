import { createSwapperServer } from '../server.js';

// Don't inherit a release gate, production invitation database or Rift key.
delete process.env.SWAPPER_PERPS_LIVE_ORIGIN;
delete process.env.SWAPPER_INVITE_DB;
delete process.env.RIFT_API_KEY;

const port = Number(process.env.PORT || 4174);
const preview = createSwapperServer((url, options) => {
  const { hostname, pathname } = new URL(url);
  if (hostname === 'api.rift.trade' && !['/health', '/quote'].includes(pathname)) {
    return Response.json({ error: 'Order requests are disabled on this local preview.' }, { status: 503 });
  }
  return fetch(url, options);
});

preview.listen(port, '127.0.0.1', () => {
  console.log(`Swapper: http://127.0.0.1:${port}/portfolio (Rift quotes only, mainnet Perps locked)`);
});
