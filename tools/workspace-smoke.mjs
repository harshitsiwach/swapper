import assert from 'node:assert/strict';
import { ASSETS } from '../src/lib/assets.js';

// Run against the production shell in a clean profile, never a real extension or RPC.
export async function workspace(browser, origin) {
  const context = await browser.newContext({ viewport: { width: 375, height: 812 }, hasTouch: true, reducedMotion: 'reduce' });
  try {
    const page = await context.newPage();
    page.setDefaultTimeout(10000);
    const errors = [], swaps = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', req => { if (req.url().includes('/rift/')) swaps.push(req.url()); });
    await context.route('https://**', route => route.abort());
    // Playwright routes alone cannot intercept every request from a worker-controlled page.
    await page.addInitScript(tokens => {
      Object.defineProperty(navigator, 'standalone', { value: true });
      window.walletCalls = [];
      window.walletReads = [];
      window.priceReads = 0;
      window.rpcReads = [];
      const provider = { request: async ({ method }) => {
        window.walletCalls.push(method);
        if (method === 'eth_chainId') return '0x1';
        if (method === 'eth_accounts' || method === 'eth_requestAccounts') return ['0x' + '1'.repeat(40)];
        throw new Error(`Unexpected wallet request: ${method}`);
      } };
      for (const key of ['ethereum', 'solana', 'phantom', 'solflare', 'backpack']) {
        Object.defineProperty(window, key, { get() {
          window.walletReads.push(key);
          return key === 'ethereum' ? provider : undefined;
        } });
      }
      const local = window.fetch.bind(window);
      window.fetch = async (input, options) => {
        const url = new URL(input.url ?? input, location.href);
        if (url.origin === location.origin) return local(input, options);
        if (url.hostname === 'api.coinbase.com') {
          if (url.pathname.endsWith('/exchange-rates')) {
            window.priceReads++;
            return Response.json({ data: { currency: 'USD', rates: {
              USD: '1', ETH: '0.0005', SOL: '0.01', BTC: '0.000012', USDC: '1', USDT: '1', BNB: '0.002',
            } } });
          }
          const base = url.pathname.split('/')[3]?.split('-')[0];
          const prices = [86300, 43200, 60].map(age => ({ time: Math.floor(Date.now() / 1000) - age, price: '100' }));
          return Response.json({ data: { base, currency: 'USD', prices } });
        }
        const request = new Request(input, options);
        if (request.method !== 'POST') return new Response(null, { status: 503 });
        const { method, params, id } = await request.json();
        window.rpcReads.push(method);
        let result = { eth_chainId: '0x1', eth_getBalance: '0xde0b6b3a7640000', eth_gasPrice: '0x3b9aca00' }[method];
        if (method === 'eth_call') {
          const token = tokens.find(a => a.address.toLowerCase() === params[0].to.toLowerCase());
          const n = params[0].data === '0x313ce567' ? token.decimals : token.id === 'ethereum.usdc' ? 2500000 : 0;
          result = '0x' + n.toString(16).padStart(64, '0');
        }
        return result ? Response.json({ jsonrpc: '2.0', id, result }) : new Response(null, { status: 503 });
      };
    }, ASSETS.filter(a => a.chain === 'ethereum' && a.address));
    const button = name => page.getByRole('button', { name, exact: true });
    const tab = name => page.getByRole('navigation', { name: 'Main' }).getByRole('link', { name }).click();
    const storage = key => page.evaluate(k => JSON.parse(localStorage.getItem(`swapper-${k}-v1`)), key);
    async function fit(label) {
      for (const width of [375, 768, 1280]) {
        await page.setViewportSize({ width, height: 812 });
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${label} overflow at ${width}px`);
      }
      await page.setViewportSize({ width: 375, height: 812 });
    }

    await page.goto(origin);
    await button('Get optimal quote').waitFor();
    await page.waitForFunction(() => !!navigator.serviceWorker.controller);
    const cta = await button('Get optimal quote').boundingBox();
    assert.ok(cta.y + cta.height < 640, 'Quote action must be on the first phone screen');
    assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Do not inspect installed wallets before selection');
    await button('Save pair').click();
    await button('Flip swap direction').click();
    await page.getByRole('button', { name: /^Pairs/ }).click();
    await page.locator('.pair-choice').first().click();
    assert.equal(await page.locator('#swap-amount').inputValue(), '');
    assert.deepEqual(await storage('pairs'), [{ from: 'ethereum.eth', to: 'base.usdc' }]);
    const connect = page.getByRole('link', { name: 'Connect a wallet', exact: true });
    const chooser = page.getByRole('dialog', { name: 'Wallets' });
    await tab('Portfolio');
    await connect.waitFor();
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    await connect.click();
    await chooser.waitFor();
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Opening Wallets must not probe browser extensions');
    assert.deepEqual(await page.evaluate(() => window.walletCalls), [], 'Opening Wallets is not permission to connect');
    await page.keyboard.press('Escape');
    await chooser.waitFor({ state: 'hidden' });
    await page.goBack();
    await connect.click();
    await button('Browser wallet').click();
    await button('Show balances').waitFor();
    assert.equal(new URL(page.url()).hash, '#swap');
    assert.deepEqual(await page.evaluate(() => window.rpcReads), [], 'Connecting is not permission to query an RPC');
    await button('Show balances').click();
    await button('MAX').waitFor();
    assert.ok(await page.evaluate(() => window.rpcReads.includes('eth_getBalance')));
    await fit('Swap');
    const before = swaps.length;
    await tab('Portfolio');
    await button('Check balances').click();
    await page.getByText(/Supported holdings:|Total unavailable/).waitFor();
    assert.match(await page.locator('.sw-result').innerText(), /Supported holdings: \$2,002\.50/);
    await fit('Portfolio');
    await page.evaluate(() => window.dispatchEvent(new Event('pagehide')));
    await button('Check balances').waitFor();
    await page.evaluate(() => window.dispatchEvent(new Event('pageshow')));
    await button('Edit watchlist').click();
    await button('USDC').click();
    await button('Save watchlist').click();
    assert.deepEqual(await storage('watchlist'), ['BTC', 'ETH', 'SOL', 'USDC']);
    assert.equal(await storage('preferences'), null);
    await page.locator('.sw-ticker').filter({ hasText: 'ETH' }).click();
    await button('Set ETH alert').click();
    await page.getByText('1 ETH = $2,000.00').waitFor();
    await page.getByLabel('Target (USD)').fill('2000');
    await button('Save alert').click();
    assert.equal((await storage('alerts'))[0].hit, null, 'Do not reuse an earlier observation');
    const checks = await page.evaluate(() => window.priceReads);
    await button('Refresh rates').click();
    await button('Mark as read').click();
    assert.ok(await page.evaluate(() => window.priceReads) > checks);
    await button('Network fees').click();
    await page.getByText('Ethereum = 1 gwei').waitFor();
    await page.getByLabel('At or below (gwei)').fill('1');
    await button('Save alert').click();
    await button('Refresh rates').click();
    await button('Mark as read').waitFor();
    await fit('Alerts');
    assert.deepEqual(await page.evaluate(() => [...new Set(window.walletCalls)].sort()),
      ['eth_accounts', 'eth_chainId', 'eth_requestAccounts']);
    await page.reload();
    await button('Mark as read').click();
    assert.ok((await storage('alerts')).every(rule => rule.hit && rule.read));
    for (const [path, title] of [['/markets', 'Market Pulse'], ['/#lab', 'Strategy Lab'], ['/#research', 'Deep research'],
      ['/#help', 'Swap help'], ['/#practice', 'What if SOL moves?'], ['/#portfolio', 'My portfolio']]) {
      await page.goto(origin + path);
      await page.getByRole('heading', { name: title, exact: true }).waitFor();
      await fit(path);
    }
    await page.locator('.sw-ticker').filter({ hasText: 'USDC' }).waitFor();
    await context.setOffline(true);
    for (const [path, title] of [['/brief', 'Your daily brief'], ['/#swappy', 'Your daily brief'],
      ['/boards', 'Market Pulse'], ['/#markets', 'Market Pulse'], ['/explain', 'Inside your quote'],
      ['/memory', 'Swappy Memory'], ['/alerts', 'Alerts'], ['/research', 'Deep research'],
      ['/help', 'Swap help'], ['/practice/', 'What if SOL moves?'], ['/lab', 'Strategy Lab'], ['/portfolio', 'My portfolio']]) {
      const response = await page.goto(origin + path);
      assert.ok(response?.fromServiceWorker(), `${path} must launch offline`);
      await page.getByRole('heading', { name: title, exact: true }).waitFor();
      await page.locator('.offline').waitFor();
    }
    const walletPage = await page.goto(origin + '/wallets/');
    assert.ok(walletPage?.fromServiceWorker());
    await chooser.getByText('Reconnect to use a wallet.').waitFor();
    assert.ok(await button('Browser wallet').isDisabled());
    assert.equal(swaps.length, before, 'Read-only tools must not contact Rift');
    assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
    assert.deepEqual(errors, []);
  } finally { await context.close(); }
}
