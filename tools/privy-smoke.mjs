import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { chromium, webkit } from 'playwright';
import { build } from 'vite';
import { perpsFixture } from './perps-fixture.js';

// Replace only the SDK hooks, never the application's session or deposit logic.
// Do not expose a fixture flag in the production build or overwrite dist.
const { output } = await build({
  configFile: false, logLevel: 'error',
  define: { 'import.meta.env.VITE_PRIVY_APP_ID': JSON.stringify('fixture') },
  resolve: { alias: [
    { find: /^@privy-io\/react-auth(\/solana)?$/, replacement: fileURLToPath(new URL('./privy-fixture.js', import.meta.url)) },
    { find: /^buffer$/, replacement: 'buffer/' },
  ] },
  build: { write: false, minify: false },
});
const files = new Map(output.map(file => ['/' + file.fileName, file.code ?? file.source]));
files.set('/appearance.js', await readFile(new URL('../public/appearance.js', import.meta.url)));
const origin = 'https://swapper.test';
const order = {
  id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70', quote_id: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10',
  vault_id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71', status: 'awaiting_deposit', format: 'formatted',
  from: 'base.eth', to: 'ethereum.usdc', amount_in: '0.05', to_address: '0x' + '2'.repeat(40),
  deposit_address: '0x' + '3'.repeat(40), created_at: new Date().toISOString(),
  deposit_deadline: new Date(Date.now() + 604800000).toISOString(),
};
for (const engine of [chromium, webkit]) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 375, height: 812 }, serviceWorkers: 'block' });
    const errors = [];
    const user = '0x' + '1'.repeat(40);
    const venue = perpsFixture(user);
    let released = false;
    let accountHost = 'https://api.hyperliquid-testnet.xyz';
    page.on('pageerror', error => errors.push(error.message));
    await page.route('**/*', route => {
      const request = route.request();
      const { origin: host, pathname } = new URL(request.url());
      if (host === origin && pathname === '/perps-release' && request.method() === 'GET') {
        return route.fulfill({ json: { origin: released ? origin : null }, headers: { 'cache-control': 'no-store' } });
      }
      if (['https://api.hyperliquid.xyz', 'https://api.hyperliquid-testnet.xyz'].includes(host) &&
          pathname === '/info' && request.method() === 'POST') {
        const query = request.postDataJSON();
        if (query.user && (query.user !== user || host !== accountHost)) errors.push(query.type);
        return route.fulfill({ headers: { 'Access-Control-Allow-Origin': origin }, json: venue.read(query) });
      }
      if (host === origin && pathname === `/rift/order/${order.id}` && request.method() === 'GET') {
        return route.fulfill({ json: order });
      }
      if (host === 'https://mainnet.base.org' && request.method() === 'POST') {
        const { method, id } = request.postDataJSON();
        const result = { eth_chainId: '0x2105', eth_getBalance: '0xde0b6b3a7640000', eth_estimateGas: '0x5208',
          eth_call: '0x', eth_gasPrice: '0x3b9aca00' }[method];
        if (result) return route.fulfill({ headers: { 'Access-Control-Allow-Origin': origin },
          json: { jsonrpc: '2.0', id, result } });
      }
      if (request.method() === 'GET' && ['https://api.coinbase.com', 'https://api.coingecko.com',
        'https://api.alternative.me', 'https://api.llama.fi'].includes(host)) return route.abort();
      if (host !== origin || request.method() !== 'GET') {
        if (host !== origin || pathname !== '/rift/quote') errors.push(pathname);
        return route.fulfill({ status: 503, json: {} });
      }
      const path = ['/wallets', '/perps', '/agents', '/home'].includes(pathname) ? '/index.html' : pathname;
      if (!files.has(path)) return route.fulfill({ status: 404 });
      const mime = { js: 'text/javascript', html: 'text/html', css: 'text/css', woff2: 'font/woff2' };
      return route.fulfill({ body: Buffer.from(files.get(path)), contentType: mime[path.split('.').pop()] });
    });
    page.setDefaultTimeout(8000);
    const button = name => page.getByRole('button', { name, exact: true });
    const open = async () => {
      await button('Profile').click();
      await button('Wallets').click();
    };
    const calls = () => page.evaluate(() => window.privyCalls);
    await page.goto(origin + '/wallets');
    await button('Continue with Privy').waitFor();
    assert.equal(await calls(), undefined, 'No SDK initialization before selection');
    await page.evaluate(() => { window.refuse = true; });
    await button('Continue with Privy').click();
    await page.getByText(/Privy sign-in did not finish/).waitFor();
    await page.evaluate(() => { window.refuse = false; });
    await open();
    await button('Continue with Privy').click();
    await page.locator('.profile-button[data-connected=true]').waitFor();
    assert.deepEqual(await calls(), ['login', 'login', 'eth_chainId', 'eth_accounts', 'eth_chainId']);
    await open();
    assert.equal(await page.locator('.wallet-address').count(), 2);
    await button('Close Wallets').click();
    await button('Flip swap direction').click();
    await open();
    await page.getByRole('dialog').getByRole('button', { name: 'Switch to Base' }).click();
    await page.waitForFunction(() => window.privyCalls.includes('switch:8453'));
    await page.locator('.profile-button[data-connected=true]:enabled').waitFor();
    await page.goto(origin + '/home');
    await button('Watch demo').click();
    await button('Next step').click();
    assert.equal(await calls(), undefined, 'The website and its demo must not restore a saved Privy session');
    await page.goto(origin + '/agents');
    await page.getByRole('heading', { name: 'Your first agent' }).waitFor();
    assert.equal(await calls(), undefined, 'A saved login must not load Privy on the paper dashboard');
    await button('Research').click();
    await button('Refresh report').waitFor();
    assert.equal(await calls(), undefined, 'Opening public research must not restore a wallet');
    await page.evaluate(o => {
      localStorage.setItem('swapper-trading-mode-v1', '"live"');
      localStorage.setItem('swapper-orders-v1', JSON.stringify([{
        localId: 'fixture', orderId: o.id, quoteId: o.quote_id, vaultId: o.vault_id, format: o.format,
        fromId: o.from, toId: o.to, amountIn: o.amount_in, estimatedOut: '100', status: o.status,
        depositAddress: o.deposit_address, toAddress: o.to_address, trackingOnly: false,
        createdAt: Date.parse(o.created_at), depositDeadline: o.deposit_deadline,
      }]));
    }, order);
    await page.goto(origin + '/wallets');
    await button('Sign out of Privy').waitFor();
    assert.ok(!(await calls()).includes('login'), 'Restoration must not prompt');
    await button('Close Wallets').click();
    await button('Open deposit panel').click();
    await button('Enable balance checks').click();
    await page.evaluate(id => {
      window.payments = [];
      window.privySend = tx => {
        window.payments.push({ tx, marker: localStorage.getItem(`swapper-payment-${id}-v1`) });
        throw Object.assign(new Error('Declined'), { code: 4001 });
      };
    }, order.id);
    await button('Review deposit').click();
    await button('Send with Privy').waitFor();
    await button('Go back').click();
    assert.ok(!(await calls()).includes('eth_sendTransaction'), 'Opening and cancelling review cannot send');
    await button('Review deposit').click();
    await button('Send with Privy').click();
    await page.locator('.unsent-check').waitFor();
    assert.deepEqual(await page.evaluate(() => window.payments), [{ marker: 'pending', tx: {
      chainId: '0x2105', from: '0x' + '1'.repeat(40), to: order.deposit_address, value: '0xb1a2bc2ec50000',
    } }]);
    assert.equal(await button('Review deposit').count(), 0);
    await open();
    await page.evaluate(() => { window.holdLogout = true; });
    await button('Sign out of Privy').click();
    await page.waitForFunction(() => !!window.finishLogout);
    assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem('swapper-privy-connection-v1'))), 'off');
    await page.evaluate(() => window.finishLogout());
    await page.locator('.profile-button[data-connected=false]:enabled').waitFor();
    assert.equal((await calls()).at(-1), 'logout');
    await page.goto(origin + '/wallets');
    await button('Continue with Privy').waitFor();
    assert.equal(await calls(), undefined, 'A signed-out app must not restore');
    await page.evaluate(() => localStorage.removeItem('swapper-trading-mode-v1'));
    await page.goto(origin + '/perps?live=true');
    await page.locator('#contract-BTC').waitFor();
    assert.equal(await button('Mainnet').getAttribute('aria-pressed'), 'true');
    assert.equal(await page.locator('.pp-wallet').count(), 0);
    await button('Testnet').click();
    await page.getByRole('heading', { name: 'Testnet prices' }).waitFor();
    assert.equal(await button('Continue with Privy').count(), 0);
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await button('Live').click();
    await button('Enable Live trading').click();
    await button('Close Profile').click();
    assert.equal(await button('Testnet').getAttribute('aria-pressed'), 'true');
    await button('Mainnet').click();
    await page.getByRole('heading', { name: 'Live trading locked' }).waitFor();
    await button('Try testnet').click();
    await button('Continue with Privy').waitFor();
    assert.equal(await calls(), undefined);
    await button('Continue with Privy').click();
    await button('Check testnet account').waitFor();
    assert.ok(!venue.state.reads.some(q => q.user), 'The address must not be sent just by signing in');
    await button('Check testnet account').click();
    await button('2x').click();
    await button('Review isolated leverage').click();
    const dialog = page.getByRole('dialog');
    await dialog.getByText('Change BTC margin setting').waitFor();
    const btc = await page.locator('.pp-pair .pp-coin > span').evaluate(el => getComputedStyle(el).backgroundPosition);
    const reviewCoin = () => dialog.locator('.pp-coin > span').evaluate(el => getComputedStyle(el).backgroundPosition);
    assert.equal(await reviewCoin(), btc);
    await button('Go back').click();
    await button('1x').click();
    const margin = page.getByLabel('Margin in USDC', { exact: true });
    await margin.fill('200');
    assert.ok(await button('Review testnet long').isDisabled(), 'The loss allowance applies even to testnet');
    await margin.fill('20');
    await button('Review testnet long').click();
    await dialog.getByText('Open BTC long').waitFor();
    assert.equal(await reviewCoin(), btc);
    assert.ok(await button('Sign testnet action').isDisabled());
    await dialog.getByRole('checkbox').check();
    await page.keyboard.press('Escape');
    assert.ok(!(await calls()).includes('signTypedData'), 'Review and dismissal must not sign');
    await page.evaluate(() => {
      window.privySign = (typed, options) => {
        window.attempt = { typed, options };
        throw Object.assign(new Error('Declined'), { code: 4001 });
      };
    });
    await button('Review testnet long').click();
    await dialog.getByRole('checkbox').check();
    await button('Sign testnet action').click();
    await page.getByText(/Nothing was submitted/).waitFor();
    const attempt = await page.evaluate(() => window.attempt);
    assert.equal(attempt.typed.message.source, 'b');
    assert.equal(attempt.typed.domain.chainId, 1337);
    assert.equal(attempt.options.address, user);
    assert.equal(attempt.options.uiOptions.showWalletUIs, true);
    assert.equal((await calls()).filter(name => name === 'signTypedData').length, 1);
    // Only this intercepted HTTPS origin may advertise an enabled release.
    // The mock wallet always declines. No exchange transport is allowed.
    accountHost = 'https://api.hyperliquid.xyz';
    released = true;
    await button('Mainnet').click();
    await button('Check live account').click();
    await margin.fill('20');
    await button('Review live long').click();
    await dialog.getByText('Open BTC long').waitFor();
    assert.ok(await button('Sign live action').isDisabled());
    await dialog.getByRole('checkbox').check();
    released = false;
    await button('Sign live action').click();
    await page.getByText('Live trading is locked on this site.').waitFor();
    assert.equal((await calls()).filter(name => name === 'signTypedData').length, 1, 'Revocation must stop before Privy');
    released = true;
    await button('Review live long').click();
    await dialog.getByRole('checkbox').check();
    await button('Sign live action').click();
    await page.getByText(/Nothing was submitted/).waitFor();
    assert.equal(await page.evaluate(() => window.attempt.typed.message.source), 'a');
    assert.equal((await calls()).filter(name => name === 'signTypedData').length, 2);
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await button('Paper').click();
    await button('Close Profile').click();
    await page.locator('#contract-BTC').click();
    await button('Long').click();
    await button('Review paper long').waitFor();
    assert.equal(await button('Slide to buy').count(), 0);
    assert.equal(await page.locator('.pp-wallet').count(), 0);
    assert.deepEqual(errors, []);
    console.log(`${engine.name()}: Privy fixtures, login, restore, refusal lock, sign-out, release revocation and reviewed testnet/mainnet refusal passed.`);
  } finally { await browser.close(); }
}
