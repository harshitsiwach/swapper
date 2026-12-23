import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';
import { chromium, webkit } from 'playwright';
import { build } from 'vite';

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
    page.on('pageerror', error => errors.push(error.message));
    await page.route('**/*', route => {
      const request = route.request();
      const { origin: host, pathname } = new URL(request.url());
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
      if (host !== origin || request.method() !== 'GET') {
        if (host !== origin || pathname !== '/rift/quote') errors.push(pathname);
        return route.fulfill({ status: 503, json: {} });
      }
      const path = pathname === '/wallets' ? '/index.html' : pathname;
      if (!files.has(path)) return route.fulfill({ status: 404 });
      const mime = { js: 'text/javascript', html: 'text/html', css: 'text/css', woff2: 'font/woff2' };
      return route.fulfill({ body: Buffer.from(files.get(path)), contentType: mime[path.split('.').pop()] });
    });
    page.setDefaultTimeout(8000);
    const button = name => page.getByRole('button', { name, exact: true });
    const open = () => page.locator('.wallet-strip button').first().click();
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
    await button('Show balances').waitFor();
    assert.deepEqual(await calls(), ['login', 'login', 'eth_chainId', 'eth_accounts', 'eth_chainId']);
    await open();
    assert.equal(await page.locator('.wallet-address').count(), 2);
    await button('Close Wallets').click();
    await button('Flip swap direction').click();
    await open();
    await page.getByRole('dialog').getByRole('button', { name: 'Switch to Base' }).click();
    await page.waitForFunction(() => window.privyCalls.includes('switch:8453'));
    await button('Show balances').waitFor();
    await page.evaluate(o => {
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
    await button('Connect EVM wallet').waitFor();
    assert.equal((await calls()).at(-1), 'logout');
    await page.goto(origin + '/wallets');
    await button('Continue with Privy').waitFor();
    assert.equal(await calls(), undefined, 'A signed-out app must not restore');
    assert.deepEqual(errors, []);
    console.log(`${engine.name()}: Privy cancellation, dual accounts, network switch, restore, reviewed deposit, refusal lock and sign-out passed.`);
  } finally { await browser.close(); }
}
