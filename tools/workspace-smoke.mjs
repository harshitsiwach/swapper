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
        if (url.href === 'https://api.hyperliquid.xyz/info') {
          const body = JSON.parse(options.body);
          if (body.type !== 'recentTrades' || Object.keys(body).length !== 2) throw new Error('Unexpected account read');
          return Response.json([{ coin: body.coin, time: Date.now() - 2000, tid: 42, side: 'A',
            px: '100.50', sz: '1.25', users: ['buyer-address', 'seller-address'], hash: 'transaction-id' }]);
        }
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
    const dock = page.getByRole('navigation', { name: 'Main' });
    const tab = name => dock.getByRole('link', { name }).click();
    const storage = key => page.evaluate(k => JSON.parse(localStorage.getItem(`swapper-${k}-v1`)), key);
    async function expectAboveDock(control) {
      // A details button is visible before the queued toggle event scrolls it.
      // Observe the layout without tapping: Playwright would scroll for us.
      await page.waitForFunction(([el, nav]) => {
        const { top, bottom, height } = el.getBoundingClientRect();
        return height > 0 && top >= 0 && bottom <= nav.getBoundingClientRect().top;
      }, [await control.elementHandle(), await dock.elementHandle()], { timeout: 1500 });
    }
    async function fit(label) {
      for (const width of [375, 768, 1280]) {
        await page.setViewportSize({ width, height: 812 });
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${label} overflow at ${width}px`);
      }
      await page.setViewportSize({ width: 375, height: 812 });
    }

    await page.goto(origin);
    await button('Try a practice swap').waitFor();
    await fit('Welcome');
    assert.equal(await page.locator('.swap-guide').evaluate(el => el.getAnimations({ subtree: true }).length), 0);
    await page.waitForFunction(() => !!navigator.serviceWorker.controller);
    await context.setOffline(true);
    const welcome = await page.goto(origin + '/welcome');
    assert.ok(welcome?.fromServiceWorker());
    await button('Try a practice swap').waitFor();
    await page.evaluate(() => Promise.all([...document.images].map(img => img.decode())));
    await button('Try a practice swap').press('Enter');
    await button('0.1 ETH').click();
    await page.getByText('150 USDC', { exact: true }).waitFor();
    await button('Check the network').click();
    await button('Ethereum').click();
    assert.ok(await button('Continue').isDisabled());
    await button('Back').click();
    assert.equal(await button('0.1 ETH').getAttribute('aria-pressed'), 'true');
    await button('Check the network').click();
    await button('Base').click();
    await button('Continue').click();
    await fit('Deposit tips');
    assert.deepEqual(swaps, [], 'No quotes or order calls in the first-run tutorial');
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    assert.equal(await storage('guide-seen'), null);
    await context.setOffline(false);
    await button('Explore live quotes').click();
    await button('Get optimal quote').waitFor();
    assert.equal(await storage('guide-seen'), true);
    assert.equal(new URL(page.url()).pathname, '/');
    const cta = await button('Get optimal quote').boundingBox();
    assert.ok(cta.y + cta.height < 640, 'Quote action must be on the first phone screen');
    assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Do not inspect installed wallets before selection');
    const amount = page.locator('#swap-amount');
    await amount.fill('0.37');
    await button('Profile').press('Enter');
    const profile = page.getByRole('dialog', { name: 'Profile' });
    const awards = profile.locator('summary').filter({ hasText: 'Awards' });
    await awards.click();
    await profile.getByRole('region', { name: 'Achievements' }).waitFor();
    await fit('Profile');
    await awards.click();
    await profile.getByRole('link', { name: 'Help & support' }).waitFor();
    await button('Replay intro').click();
    await button('Try a practice swap').click();
    await button('0.01 ETH').click();
    await page.keyboard.press('Escape');
    await button('Replay intro').waitFor();
    assert.equal(await amount.inputValue(), '0.37');
    assert.ok(await button('Replay intro').evaluate(el => el === document.activeElement));
    await profile.getByRole('link', { name: 'Gas tracker' }).click();
    await page.getByText('Ethereum = 1 gwei').waitFor();
    assert.equal(await button('Network fees').getAttribute('aria-pressed'), 'true');
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    const gasReads = await page.evaluate(() => window.rpcReads);
    await tab('Swap');
    assert.equal(await amount.inputValue(), '0.37');
    await button('Save pair').click();
    await button('Flip swap direction').click();
    await page.getByRole('button', { name: /^Pairs/ }).click();
    await page.locator('.pair-choice').first().click();
    assert.equal(await page.locator('#swap-amount').inputValue(), '');
    assert.deepEqual(await storage('pairs'), [{ from: 'ethereum.eth', to: 'base.usdc' }]);
    const connect = page.getByRole('link', { name: 'Connect a wallet', exact: true });
    const chooser = page.getByRole('dialog', { name: 'Wallets' });
    await tab('Portfolio');
    await page.getByText('Paper / Virtual').waitFor();
    assert.equal(await page.locator('.pf-total').innerText(), '$10,000.00');
    assert.equal(await page.getByText('Watchlist', { exact: true }).count(), 0);
    assert.equal(await button('Check balances').count(), 0);
    await fit('Paper portfolio');
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await button('Live').click();
    await button('Enable Live trading').click();
    await button('Close Profile').click();
    await page.getByText('Live / Real funds').waitFor();
    assert.equal(await page.locator('.pf-total').innerText(), '--');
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
    assert.equal(new URL(page.url()).hash, '#swap');
    await button('Profile').click();
    await button('Show balances').waitFor();
    assert.deepEqual(await page.evaluate(() => window.rpcReads), gasReads, 'Connecting is not permission to query an RPC');
    await button('Show balances').click();
    await button('MAX').waitFor();
    assert.ok(await page.evaluate(() => window.rpcReads.includes('eth_getBalance')));
    await fit('Swap');
    const before = swaps.length;
    await tab('Portfolio');
    await button('Check balances').click();
    await page.locator('.pf-total').filter({ hasText: '$2,002.50' }).waitFor();
    assert.equal(await page.getByText('Watchlist', { exact: true }).count(), 0);
    assert.equal(await page.locator('.pf-key').innerText().then(s => /Ethereum/.test(s)), true);
    await fit('Portfolio');
    await page.evaluate(() => window.dispatchEvent(new Event('pagehide')));
    await button('Check balances').waitFor();
    await page.evaluate(() => window.dispatchEvent(new Event('pageshow')));
    assert.equal(await page.locator('.pf-total').innerText(), '--');
    await button('Check balances').click();
    await page.locator('.pf-total').filter({ hasText: '$2,002.50' }).waitFor();
    assert.equal(await storage('watchlist'), null);
    assert.equal(await storage('preferences'), null);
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
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await button('Paper').click();
    await button('Close Profile').click();
    assert.ok((await storage('alerts')).every(rule => rule.hit && rule.read));
    for (const [path, title] of [['/markets', 'Market Pulse'], ['/#lab', 'Strategy Lab'], ['/#strategies', 'Strategy Market'], ['/#research', 'Deep research'],
      ['/#help', 'Swap help'], ['/#practice', 'What if SOL moves?'], ['/#portfolio', 'My portfolio']]) {
      await page.goto(origin + path);
      await page.getByRole('heading', { name: title, exact: true }).waitFor();
      await fit(path);
    }
    await page.locator('.pf-holding').filter({ hasText: 'USDC' }).waitFor();
    assert.equal(await page.locator('.pf-total').innerText(), '$10,000.00', 'Paper mode persists without wallet balances');
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Cold Paper Portfolio must not restore an external wallet');
    await button('Profile').click();
    await page.getByRole('link', { name: 'Market feed', exact: true }).click();
    await page.getByText('1.25 BTC', { exact: true }).waitFor();
    await page.getByRole('link', { name: /Test update/ }).waitFor();
    await fit('Market feed');
    assert.ok(await button('Trades').evaluate(el => el.scrollWidth <= el.clientWidth && el.clientHeight <= 48));
    await button('Trades').click();
    await button('SOL').click();
    await page.getByText('1.25 SOL', { exact: true }).waitFor();
    const tape = await page.locator('.market-tape').innerText();
    assert.match(tape, /Sell[\s\S]*\$125\.63/);
    assert.doesNotMatch(tape, /buyer-address|seller-address|transaction-id|1.25 BTC/);
    await button('News').click();
    assert.equal(await page.locator('.market-tape').count(), 0);
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    await context.setOffline(true);
    assert.ok((await page.goto(origin + '/feed'))?.fromServiceWorker());
    await page.getByText(/Reconnect and keep the feed open/).waitFor();
    assert.equal(await page.locator('.market-tape').count(), 0);
    const home = await page.goto(origin);
    assert.ok(home?.fromServiceWorker());
    await page.locator('#swap-amount').waitFor();
    assert.equal(await page.locator('.swap-guide').count(), 0, 'Return visits bypass the guide');
    const strategies = await page.goto(origin + '/strategies/');
    assert.ok(strategies?.fromServiceWorker(), 'The strategy library must launch offline');
    await page.getByText('Reconnect to check Coinbase history.').waitFor();
    await button('Review plan: Steady buys').click();
    await button('Copy strategy').click();
    await page.reload();
    await button('My copies').click();
    await button('Open copy').click();
    await page.getByText('Saved in My copies.').waitFor();
    assert.equal(await page.getByText('Net return').count(), 0, 'Never invent performance offline');
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Offline practice does not inspect wallets');
    const records = await storage('strategies');
    const agents = await page.goto(origin + '/agents');
    assert.ok(agents?.fromServiceWorker(), 'Saved performance must launch offline');
    await page.getByText('Offline. Showing saved checks only.').waitFor();
    await page.getByText(/Waiting for the first post-copy price/).waitFor();
    await fit('Offline agents');
    assert.deepEqual(await storage('strategies'), records, 'Opening offline must not create a mark');
    assert.deepEqual(await page.evaluate(() => window.walletReads), [], 'Agents must never probe a wallet');
    const legacy = 'SWAPPY1:SOL:1W:100:DIP:10';
    await page.evaluate(code => localStorage.setItem('swapper-strategies-v1', JSON.stringify([code])), legacy);
    await page.reload();
    await button('Track from today').waitFor();
    assert.deepEqual(await storage('strategies'), [legacy], 'Reading a legacy copy must not date it');
    await button('Track from today').click();
    const [started] = await storage('strategies');
    assert.ok(started.since > 0 && !started.samples.length && !started.mark);
    const since = started.since - 4 * 1800000;
    const samples = [50n, 45n, 40n, 50n, 60n].map((price, i) =>
      ({ time: since + i * 1800000, value: String(price * 10n ** 18n) }));
    await page.evaluate(row => localStorage.setItem('swapper-strategies-v1', JSON.stringify([row])), { ...started, since, samples });
    await page.reload();
    await page.locator('.sw-agent-score').getByText('+$23.75').waitFor();
    const chart = page.getByRole('slider', { name: 'Inspect Copy equity samples' });
    await chart.focus();
    await chart.press('ArrowLeft');
    assert.match(await chart.getAttribute('aria-valuetext'), /Copy equity \$111\.88/);
    await page.getByText('Risk & decisions').press('Enter');
    await page.locator('.sw-agent details').getByText(/Paper exit/).waitFor();
    await fit('Forward tracking with a closed position');
    await button('Inspect rules & historical replay').click();
    await page.getByText('Customize rules').click();
    await button('3%').click();
    await page.evaluate(() => localStorage.setItem('swapper-strategies-v1', '[]'));
    await button('Save changes').click();
    await page.getByText(/Reload before saving/).waitFor();
    assert.deepEqual(await storage('strategies'), [], 'A stale edit cannot bring back a removed copy');
    await page.setViewportSize({ width: 375, height: 900 });
    const replay = await page.goto(origin + '/launch-replay');
    assert.ok(replay?.fromServiceWorker(), 'The model and replays must launch offline');
    await button('No, stayed above half').click();
    await page.locator('.sw-replay-answer').waitFor();
    await expectAboveDock(page.getByRole('button', { name: /Next launch/ }));
    await page.getByText('How Swappy scored this').click();
    await fit('Launch replay');
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    assert.equal(await storage('paper'), null);
    for (const [path, title] of [['/brief', 'Your daily brief'], ['/#swappy', 'Your daily brief'],
      ['/perps', 'Perps'], ['/meme-perps/', 'Meme perps'], ['/autopilot/', 'Swappy Autopilot'],
      ['/boards', 'Market Pulse'], ['/#markets', 'Market Pulse'], ['/meme-radar', 'Meme Radar'], ['/explain', 'Inside your quote'],
      ['/memory', 'Swappy Memory'], ['/alerts', 'Alerts'], ['/gas', 'Alerts'], ['/research', 'Deep research'],
      ['/help', 'Swap help'], ['/practice/', 'What if SOL moves?'], ['/lab', 'Strategy Lab'], ['/portfolio', 'My portfolio']]) {
      const response = await page.goto(origin + path);
      assert.ok(response?.fromServiceWorker(), `${path} must launch offline`);
      await page.getByRole('heading', { name: title, exact: true }).waitFor();
      await page.locator('.offline').waitFor();
      if (path === '/help') {
        await button('What can Swappy do?').tap();
        const tools = page.getByRole('region', { name: 'Swappy tools' });
        await tools.getByText('Agent dashboard', { exact: true }).tap();
        const use = tools.getByRole('button', { name: 'Use \u201cAgent dashboard\u201d' });
        await expectAboveDock(use);
        await use.tap();
        assert.equal(await page.locator('#swappy-prompt').inputValue(), 'Agent dashboard');
        await expectAboveDock(page.locator('.sw-composer form'));
        assert.deepEqual(await page.evaluate(() => window.walletReads), []);
      }
      if (path === '/perps' || path === '/meme-perps/') {
        await page.locator('.pp-offline .pp-coin > span').first().evaluate(async el => {
          const image = new Image();
          image.src = getComputedStyle(el).backgroundImage.match(/url\(["']?([^"')]+)/)[1];
          await image.decode();
        });
        assert.equal(await page.locator('button.pp-market-row, .trade-sides').count(), 0);
        if (path === '/meme-perps/') {
          assert.equal(await button('Memes').getAttribute('aria-pressed'), 'true');
          assert.equal(await button('Live').count(), 0);
        }
      }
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
