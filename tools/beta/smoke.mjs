import assert from 'node:assert/strict';
import { once } from 'node:events';
import { chromium, webkit } from 'playwright';
import { createBetaServer } from './server.mjs';

const mint = '8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR';
const tokenProgram = 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb';
const upstream = [];
const server = await createBetaServer(async (url, options) => {
  const { id, method, params } = JSON.parse(options.body);
  upstream.push([url, method, params[0]]);
  const result = method === 'getBlockTime' ? Math.floor(Date.now() / 1000) - 5 : {
    context: { slot: 808 }, value: { owner: tokenProgram, executable: false, space: 350, data: {
      program: 'spl-token-2022', space: 350, parsed: { type: 'mint', info: {
        isInitialized: true, supply: '9007199254740993', decimals: 6, mintAuthority: null,
        freezeAuthority: null, extensions: [{ extension: 'transferHook' }],
      } },
    } },
  };
  return Response.json({ id, jsonrpc: '2.0', result });
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;

async function exercise(engine) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 375, height: 812 }, reducedMotion: 'reduce' });
    page.setDefaultTimeout(10000);
    const issues = [], reads = [];
    const link = name => page.getByRole('link', { name, exact: true });
    const button = name => page.getByRole('button', { name, exact: typeof name === 'string' });
    const local = key => page.evaluate(key => localStorage.getItem(key), key);
    page.on('pageerror', e => issues.push(e.message));
    page.on('console', msg => { if (/content.security.policy/i.test(msg.text())) issues.push(msg.text()); });
    await page.addInitScript(() => {
      window.walletReads = [];
      for (const key of ['ethereum', 'solana', 'phantom', 'solflare', 'backpack']) {
        Object.defineProperty(window, key, { get() { window.walletReads.push(key); } });
      }
      Object.defineProperty(navigator, 'clipboard', { value: { writeText: async note => { window.copied = note; } } });
      for (const id of ['privy-connection', 'orders', 'paper', 'radar']) localStorage.setItem(`swapper-${id}-v1`, 'untouched');
      window.addEventListener('securitypolicyviolation', () => window.walletReads.push('CSP violation'));
    });
    await page.route('**/*', route => {
      const request = route.request(), url = new URL(request.url()), path = url.pathname;
      const headers = { 'access-control-allow-origin': '*' };
      if (request.method() !== 'GET' || request.postData()) issues.push(request.method());
      if (url.origin === origin) {
        if (path.startsWith('/market-news/')) return route.fulfill({ status: 503 });
        if (!['/', '/appearance.js', '/favicon.svg', '/swappyhello.png', '/swappyready.png', `/mint-check/${mint}`].includes(path)
          && !path.startsWith('/assets/')) issues.push(path);
        return route.continue();
      }
      reads.push(url.hostname);
      if (url.origin === 'https://datapi.jup.ag' && path === `/v2/charts/${mint}`) {
        return route.fulfill({ headers, json: { candles: [] } });
      }
      if (url.origin === 'https://api.jup.ag' && path === '/tokens/v2/toptrending/1h') {
        return route.fulfill({ headers, json: [{ id: mint, tokenProgram, symbol: 'DEMO', decimals: 6, launchpad: 'pump.fun',
          updatedAt: new Date(Date.now() - 2000).toISOString(), audit: { mintAuthorityDisabled: false } }] });
      }
      if (url.origin === 'https://api.coinbase.com') {
        const base = path.split('/')[3]?.split('-')[0];
        const count = url.searchParams.get('period') === 'month' ? 30 : 7;
        const prices = Array.from({ length: count + 1 }, (_, i) => ({
          time: String(Math.floor(Date.now() / 1000) - (count - i) * 86400 - (i ? 40 : -40)), price: String(50 + i % 4),
        }));
        const data = path.endsWith('/historic') ? { base, currency: 'USD', prices } :
          { currency: 'USD', rates: { USD: '1', SOL: '0.02', BTC: '0.00001' } };
        return route.fulfill({ headers, json: { data } });
      }
      if (!['api.alternative.me', 'api.coingecko.com', 'api.llama.fi'].includes(url.hostname)) issues.push(url.hostname);
      return route.fulfill({ status: 503, headers });
    });
    async function fit() {
      for (const width of [320, 375, 768, 1024, 1280, 1440]) {
        await page.setViewportSize({ width, height: 812 });
        await page.emulateMedia({ colorScheme: width < 1000 ? 'dark' : 'light' });
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true,
          `${engine.name()} ${width} ${page.url()}`);
      }
      await page.setViewportSize({ width: 375, height: 812 });
    }
    await page.goto(origin);
    await link('Start the tour').waitFor();
    await page.evaluate(() => document.fonts.ready);
    await fit();
    assert.deepEqual(reads, []);
    await link('Start the tour').press('Enter');
    await button(/^Inspect DEMO/).click();
    await button('Retry chart').waitFor();
    assert.equal(await link('Meme perps').count(), 0);
    await button('Save mint').click();
    assert.deepEqual(JSON.parse(await local('swapper-beta-radar-v1')), [mint]);
    await button('Check on Solana').click();
    const shield = page.getByRole('region', { name: 'Swappy Shield' });
    await shield.getByText(/Finalized slot 808/).waitFor();
    await shield.getByText(/Sources disagree/).waitFor();
    assert.ok(await button('Buy').isDisabled());
    assert.ok(await button('Exit Preview').isDisabled());
    assert.deepEqual(upstream.splice(0), [
      ['https://api.mainnet-beta.solana.com', 'getAccountInfo', mint],
      ['https://api.mainnet-beta.solana.com', 'getBlockTime', 808],
    ]);
    await page.context().setOffline(true);
    await button('Try sample Shield').click();
    await page.getByRole('region', { name: 'Sample Swappy Shield' }).getByText(/Sources disagree/).waitFor();
    assert.equal(await button('Check round trip').count(), 0);
    await fit();
    await link('Next: Research').click();
    await page.getByText(/Reconnect to check public sources/).waitFor();
    await page.context().setOffline(false);
    await page.getByRole('heading', { name: /Against BTC/ }).waitFor();
    await fit();
    await link('Next: Launch replay').click();
    const readCount = reads.length;
    await button('Yes, by 50% or more').click();
    await button(/^Next launch/).click();
    await page.getByText('Case 2 / 10').waitFor();
    await link('Next: Practice').click();
    await button('-10%').click();
    await page.getByText('-$11.40', { exact: true }).waitFor();
    for (const answer of ['No', 'ETH', 'Solana']) {
      await button(answer).click();
      if (answer !== 'Solana') await button('Next check').click();
    }
    assert.equal(reads.length, readCount);
    await button('Finish practice').click();
    await page.getByRole('heading', { name: /Historical replay/ }).waitFor();
    await button('Moving average').click();
    await page.getByText(/SMA 5\/20/).first().waitFor();
    await fit();
    await link('Next: Paper trade').click();
    const buy = button('Paper buy SOL');
    await buy.click();
    await button('Cancel').click();
    assert.equal(await local('swapper-beta-paper-v1'), null);
    await buy.press('Space');
    await button('Record paper trade').click();
    await page.getByText('Paper trade recorded. No real funds moved.').waitFor();
    assert.equal(JSON.parse(await local('swapper-beta-paper-v1')).length, 1);
    await fit();
    await link('Next: Feedback').click();
    await page.getByLabel('Tool you would revisit').selectOption('Practice');
    await page.getByLabel('First thing that slowed you down').selectOption('Fees');
    await button('Copy feedback').click();
    assert.equal(await page.evaluate(() => window.copied), "Swapper practice tour. I'd revisit: Practice. First snag: Fees.");
    await fit();
    await link('Back to the tour').click();
    await link('Start the tour').waitFor();
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    assert.deepEqual(await page.evaluate(() => navigator.serviceWorker.getRegistrations().then(r => r.map(x => x.scope))), []);
    for (const id of ['privy-connection', 'orders', 'paper', 'radar']) assert.equal(await local(`swapper-${id}-v1`), 'untouched');
    assert.deepEqual(issues, []);
    console.log(`${engine.name()}: six stops, offline sample, paper review, optional feedback and wallet isolation passed.`);
  } finally { await browser.close(); }
}

try {
  for (const path of ['/sw.js', '/rift/health', '/swap', '/perps-release', '/.swappy.local/', '/?key=test']) {
    assert.equal((await fetch(origin + path)).status, 404);
  }
  assert.equal((await fetch(`${origin}/rift/order`, { method: 'POST' })).status, 405);
  assert.equal((await fetch(origin)).headers.get('cache-control'), 'no-store');
  assert.deepEqual(upstream, []);
  for (const engine of [chromium, webkit]) await exercise(engine);
} finally { server.close(); }
