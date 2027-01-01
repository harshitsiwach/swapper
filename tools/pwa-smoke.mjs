// Real production server and service worker, synthetic Rift. Never forward an order.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { chromium, webkit } from 'playwright';
import { QRCodeSVG } from 'qrcode.react';
import { createElement } from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { createSwapperServer } from '../server.js';
import { externalWallets } from './external-wallet-smoke.mjs';
import { website } from './site-smoke.mjs';
import { workspace } from './workspace-smoke.mjs';

const orderId = '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70';
const deposit = '0x' + '3'.repeat(40);
const deposits = {
  'ethereum.eth': deposit,
  'bitcoin.btc': '1BoatSLRHtKNngkdXEeobR76b53LETtpyT',
  'solana.sol': 'CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8',
};
const recipient = '0x' + '2'.repeat(40);
const depositTx = '0x' + '6'.repeat(64);
const payoutTx = '0x' + '7'.repeat(64);
const marker = `swapper-payment-${orderId}-v1`;
const log = [];
let quote, order, revision = 1;
process.env.SWAPPER_INVITE_DB = ':memory:';
const source = await readFile(new URL('../dist/sw.js', import.meta.url), 'utf8');
const app = createSwapperServer(async (url, init) => {
  const { pathname: path, hostname } = new URL(url);
  if (hostname === 'www.coindesk.com') {
    return new Response(`<rss><channel><item><title>Test update</title><link>https://www.coindesk.com/markets/2026/01/12/bitcoin</link>
      <pubDate>${new Date(Date.now() - 60000).toUTCString()}</pubDate></item></channel></rss>`);
  }
  if (hostname !== 'api.rift.trade') return new Response('Unavailable', { status: 503 });
  const body = init.body && JSON.parse(init.body);
  log.push({ url, path, method: init.method, body, headers: init.headers });
  if (path === '/health') return new Response('ok');
  if (path === '/quote') {
    const { from, to, amount_in } = body;
    quote = {
      ...body, id: `019a3c7e-5b1a-7c3e-9a51-${String(log.length).padStart(12, '0')}`,
      expires_at: new Date(Date.now() + 600000).toISOString(), estimated_amount_out: '100', estimated_execution_cost: '1',
      route: [
        { type: 'venue', venue: 'relay', from, to, amount_in, amount_out: '101' },
        { type: 'delivery', amount_in: '101', amount_out: '100', execution_cost: '1', integrator_fee: '0' },
      ],
    };
    if (!body.include_candidates) return Response.json(quote);
    const alternative = {
      ...quote, format: undefined, estimated_amount_out: '99.5', estimated_execution_cost: '1.5',
      route: [
        { ...quote.route[0], venue: 'kyberswap', to: 'ethereum.usdc', amount_out: '102' },
        { ...quote.route[0], venue: 'across', from: 'ethereum.usdc', amount_in: '102' },
        { ...quote.route[1], amount_out: '99.5', execution_cost: '1.5' },
      ],
    };
    return Response.json({ ...quote, quote_candidates: {
      single_hop: { candidates: [{ best: true, status: 'quoted', quote }] },
      multi_hop: { routes: [{ best: false, status: 'quoted', quote: alternative }] },
    } });
  }
  if (path === '/order' && init.method === 'POST') {
    if (body.quote_id !== quote.id || quote.quote_mode !== 'optimal') return Response.json({ error: 'Stale' }, { status: 410 });
    order = {
      ...quote, ...body, id: orderId, vault_id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71',
      deposit_address: deposits[quote.from], status: 'awaiting_deposit', created_at: new Date().toISOString(),
      deposit_deadline: new Date(Date.now() + 604800000).toISOString(),
    };
    return Response.json(order, { status: 201 });
  }
  if (path === `/order/${orderId}` && order) return Response.json(order);
  return Response.json({ error: 'Missing fixture' }, { status: 404 });
});
const server = createServer((req, res) => {
  if (req.url === '/sw.js' && revision === 2) {
    res.writeHead(200, { 'Content-Type': 'text/javascript', 'Cache-Control': 'no-cache' });
    return res.end(source.replace("const version = '", "const version = 'next-"));
  }
  app.emit('request', req, res);
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;
const writes = () => log.filter(row => row.path === '/order' && row.method === 'POST');

async function checkHost() {
  const release = await fetch(origin + '/perps-release');
  assert.equal(release.headers.get('cache-control'), 'no-store');
  assert.deepEqual(await release.json(), { origin: null });
  assert.doesNotMatch(source, /\/perps-release|\/assets\/Exchange-|\/assets\/PrivySession-/);
  const health = await fetch(`${origin}/rift/health`, {
    headers: { cookie: 'test=only', authorization: 'fixture', 'x-api-key': 'browser-fixture' },
  });
  assert.equal(await health.text(), 'ok');
  assert.equal(health.headers.get('cache-control'), 'no-store');
  assert.equal(log[0].headers.authorization, undefined);
  assert.equal(log[0].headers.cookie, undefined);
  assert.notEqual(log[0].headers['x-api-key'], 'browser-fixture');
  assert.equal((await fetch(origin + '/rift/no-route')).status, 404);
  assert.equal((await fetch(origin + '/rift/order', { method: 'POST', body: 'test' })).status, 415);
  const post = (path, body, headers) => fetch(`${origin}/rift/${path}`, {
    method: 'POST', body, headers: { 'Content-Type': 'application/json', ...headers },
  });
  const request = { from: 'ethereum.eth', to: 'base.usdc', amount_in: '0.5', format: 'formatted', quote_mode: 'fast' };
  const crossSite = { origin: 'https://example.org' };
  assert.equal((await post('quote', JSON.stringify(request), crossSite)).status, 403);
  assert.equal((await post('order', '{')).status, 400);
  assert.equal((await post('order', ' '.repeat(4097))).status, 413);
  for (const invalid of [{}, { ...request, format: 'raw' }, { ...request, amount_in: 12 },
    { ...request, include_candidates: true }, { ...request, integrator_fee_bps: '1' }]) {
    assert.equal((await post('quote', JSON.stringify(invalid))).status, 400);
  }
  assert.equal(log.length, 1);
  const news = await fetch(origin + '/market-news/coindesk');
  assert.equal(news.headers.get('cache-control'), 'no-store');
  assert.match(await news.text(), /<title>Test update<\/title>/);
  assert.equal((await fetch(origin + '/market-news/decrypt')).status, 503);
  for (const path of ['/rift', '/market-news/invalid', '/assets/missing.js', '/other/data', '/unknown']) {
    assert.equal((await fetch(origin + path)).status, 404);
  }
  const launch = await fetch(origin + '/practice/?source=home');
  assert.match(launch.headers.get('content-type'), /text\/html/);
  assert.equal(launch.headers.get('cache-control'), 'no-cache');
  assert.equal(launch.headers.get('referrer-policy'), 'no-referrer');
  assert.equal(launch.headers.get('x-content-type-options'), 'nosniff');
  assert.match(launch.headers.get('content-security-policy'), /frame-ancestors 'none'/);
  const wallets = await fetch(origin + '/wallets');
  assert.equal(wallets.status, 200);
  assert.match(wallets.headers.get('content-type'), /text\/html/);
  const [, entry] = (await launch.text()).match(/src="(\/assets\/[^"]+\.js)"/);
  const script = await fetch(origin + entry, { headers: { 'accept-encoding': 'gzip' } });
  assert.equal(script.headers.get('content-encoding'), 'gzip');
  assert.match(script.headers.get('cache-control'), /immutable/);
  await script.body.cancel();
  const worker = await fetch(origin + '/sw.js');
  assert.equal(worker.headers.get('cache-control'), 'no-cache');
  const manifest = await fetch(origin + '/manifest.webmanifest');
  assert.match(manifest.headers.get('content-type'), /manifest\+json/);
  const data = await manifest.json();
  assert.equal(data.display, 'standalone');
  assert.equal(data.start_url, '/');
  for (const icon of [...data.icons, { src: 'icons/apple-touch-icon.png', sizes: '180x180' }]) {
    const response = await fetch(`${origin}/${icon.src}`);
    assert.equal(response.headers.get('content-type'), 'image/png');
    const image = Buffer.from(await response.arrayBuffer());
    assert.equal(`${image.readUInt32BE(16)}x${image.readUInt32BE(20)}`, icon.sizes);
  }
}

// Exercise the actual image decoder, not a stubbed address parser.
async function scanRecipient(page) {
  const button = name => page.getByRole('button', { name, exact: true });
  await button('Scan destination QR').click();
  async function upload(value) {
    const svg = renderToStaticMarkup(createElement(QRCodeSVG, { value, size: 360, marginSize: 4 }));
    const png = await page.evaluate(async source => {
      const image = new Image();
      image.src = `data:image/svg+xml,${encodeURIComponent(source)}`;
      await image.decode();
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 360;
      canvas.getContext('2d').drawImage(image, 0, 0);
      return canvas.toDataURL().split(',')[1];
    }, svg.replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" '));
    await page.getByLabel('Address QR image').setInputFiles({
      name: 'recipient.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64'),
    });
  }
  await upload(`ethereum:${recipient}@8453?value=1`);
  await page.getByText(/Use a single address-only QR/).waitFor();
  assert.equal(await button('Use scanned address').count(), 0);
  await upload(`ethereum:${recipient}@8453`);
  await button('Use scanned address').click();
  assert.equal(await page.locator('#review-to').inputValue(), recipient);
  await button('Open destination address book').click();
  await page.getByLabel('Contact name').fill('Test contact');
  await button('Save contact').click();
  await button('Use Test contact').waitFor();
  await page.keyboard.press('Escape');
  await page.locator('#review-to').clear();
  await button('Open destination address book').click();
  await button('Use Test contact').click();
  assert.equal(await page.locator('#review-to').inputValue(), recipient);
  assert.equal(writes().length, 0);
}

async function checkInvites(browser) {
  const options = { viewport: { width: 320, height: 760 }, serviceWorkers: 'block', reducedMotion: 'reduce' };
  const owner = await browser.newPage(options);
  const guestContext = await browser.newContext(options);
  const guest = await guestContext.newPage();
  const button = (page, name) => page.getByRole('button', { name, exact: true });
  try {
    for (const page of [owner, guest]) {
      page.setDefaultTimeout(10000);
      await page.context().route('https://**', route => route.abort());
    }
    await owner.goto(`${origin}/invite`);
    await button(owner, 'Get my invite code').click();
    const code = await owner.locator('.invite-ticket strong').textContent();
    assert.match(code, /^[A-HJ-NP-Z2-9]{8}$/);
    await owner.locator('#invite-code').fill(code);
    await button(owner, 'Accept invite').click();
    await owner.getByText(/outside your own invite chain/).waitFor();
    const link = `${origin}/invite?ref=${code}`;
    await guest.goto(link);
    await guest.locator('#invite-code').waitFor();
    assert.equal(await guest.locator('#invite-code').inputValue(), code);
    assert.equal(await guest.evaluate(() => localStorage.getItem('swapper-invite-id-v1')), null);
    for (const [name, scheme] of [['iPhone', 'ios'], ['Android', 'android']]) {
      assert.equal(await guest.getByRole('link', { name: `Open on ${name}` }).getAttribute('href'),
        `swapper-${scheme}://invite?code=${code}`);
    }
    const other = await guestContext.newPage();
    await other.goto(link);
    await Promise.all([guest, other].map(async page => {
      await button(page, 'Accept invite').click();
      await page.getByText(`Joined with ${code}`).waitFor();
      assert.equal(await page.evaluate(() => localStorage.getItem('swapper-trading-mode-v1')), null);
      assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    }));
    assert.equal(await guest.locator('.invite-ticket strong').textContent(), await other.locator('.invite-ticket strong').textContent());
    await button(owner, 'Refresh count').click();
    await owner.locator('.invite-ticket').filter({ hasText: '1 accepted' }).waitFor();
  } finally {
    await guestContext.close();
    await owner.close();
  }
}

async function checkDeposit(browser, from) {
  const bitcoin = from === 'bitcoin.btc';
  const amount = bitcoin ? '0.00010001' : '0.1';
  const page = await browser.newPage({
    isMobile: true, hasTouch: true, viewport: { width: 375, height: 812 }, reducedMotion: 'reduce',
  });
  page.setDefaultTimeout(12000);
  await page.route('https://**', route => route.abort());
  await page.addInitScript(({ bitcoin, marker }) => {
    localStorage.setItem('swapper-trading-mode-v1', '"live"');
    const local = window.fetch.bind(window);
    window.rpcReads = [];
    window.signatures = [];
    // A controlling worker can bypass Playwright routes. Never let SDK calls reach a real RPC.
    window.fetch = async (input, options) => {
      if (new URL(input.url ?? input, location.href).origin === location.origin) return local(input, options);
      const { id, method } = await new Request(input, options).json();
      window.rpcReads.push(method);
      const system = '1'.repeat(32);
      const result = {
        getGenesisHash: '5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d',
        getLatestBlockhash: { blockhash: system, lastValidBlockHeight: 1234 },
        getFeeForMessage: 5000,
        getBalance: 1000000000,
        simulateTransaction: { err: null, logs: [], accounts: [
          { executable: false, data: ['', 'base64'], owner: system, lamports: 899995000, rentEpoch: 0 },
        ] },
      }[method];
      if (result === undefined || bitcoin) throw new Error('Unexpected RPC call');
      return Response.json({ jsonrpc: '2.0', id, result: method === 'getGenesisHash' ? result :
        { context: { slot: 123 }, value: result } });
    };
    if (!bitcoin) window.phantom = { solana: {
      isPhantom: true,
      publicKey: { toBase58: () => '4vJ9JU1bJJE96FWSJKvHsmmFADCg4gpZQff4P3bkLKi' },
      async connect() { return { publicKey: this.publicKey }; },
      async signTransaction(tx) {
        window.signatures.push([localStorage.getItem(marker), tx.instructions[0].keys[1].pubkey.toBase58()]);
        throw Object.assign(new Error('Declined'), { code: 4001 });
      },
    } };
  }, { bitcoin, marker });
  const button = name => page.getByRole('button', { name, exact: true });
  const state = () => page.evaluate(key => localStorage.getItem(key), marker);
  const before = writes().length;
  await page.goto(origin + '/swap');
  await page.waitForFunction(() => !!navigator.serviceWorker.controller);
  await page.getByRole('button', { name: /^Choose token to send/ }).click();
  await page.getByLabel('Search tokens and chains').fill(from);
  await page.locator('.asset-card').filter({ hasText: from }).click();
  if (!bitcoin) {
    await button('Profile').click();
    await button('Wallets').click();
    await button('Solana browser wallet').click();
    await page.locator('.profile-button[data-connected=true]').waitFor();
  }
  await page.locator('#swap-amount').fill(amount);
  await button('Get optimal quote').click();
  await button('Review & swap').click();
  await page.locator('#review-to').fill(recipient);
  await button('Create order').click();
  await page.locator('#deposit-panel').waitFor();
  assert.equal(order.from, from);
  assert.equal(order.amount_in, amount);
  assert.equal(writes().length, before + 1);
  assert.deepEqual(await page.evaluate(() => window.rpcReads), []);
  if (bitcoin) {
    await button('Show manual deposit').click();
    await page.locator('.guided-qr svg').waitFor();
    assert.equal(await page.locator('.uri-code').textContent(), `bitcoin:${deposits[from]}?amount=${amount}`);
    assert.equal(await state(), 'external');
    await button("I've sent my deposit").click();
  } else {
    await button('Enable balance checks').click();
    await button('Review deposit').click();
    await page.locator('.confirm-send-box').getByText('0.000005 SOL').waitFor();
    assert.deepEqual(await page.evaluate(() => window.signatures), []);
    await button('Yes, send it').click();
    await page.getByText(/Wallet declined the request/).waitFor();
    assert.deepEqual(await page.evaluate(() => window.signatures), [['pending', deposits[from]]]);
    const calls = await page.evaluate(() => window.rpcReads);
    assert.ok(calls.includes('simulateTransaction') && !calls.includes('sendTransaction'));
  }
  await page.locator('.unsent-check').waitFor();
  await page.reload();
  await button('Open deposit panel').click();
  await page.locator('.unsent-check').waitFor();
  assert.equal(await state(), bitcoin ? 'external-pending' : 'pending');
  assert.equal(await page.locator('.deposit-address-value,.deposit-actions,.guided-qr').count(), 0);
  await page.close();
}

async function run(engine) {
  log.length = 0;
  revision = 1;
  order = null;
  const browser = await engine.launch();
  try {
    const context = await browser.newContext({
      isMobile: true, hasTouch: true, viewport: { width: 375, height: 812 }, reducedMotion: 'reduce',
    });
    context.setDefaultTimeout(12000);
    const errors = [], foreign = [];
    context.on('request', request => { if (new URL(request.url()).origin !== origin) foreign.push(request.url()); });
    await context.route('https://**', route => route.abort());
    await context.addInitScript(({ deposit, depositTx }) => {
      const local = window.fetch.bind(window);
      window.foreignReads = [];
      window.txLookups = [];
      window.fetch = async (input, options) => {
        const url = new URL(input.url ?? input, location.href);
        if (url.origin === location.origin) return local(input, options);
        window.foreignReads.push(url.hostname);
        const request = new Request(input, options);
        if (request.method !== 'POST') return new Response(null, { status: 503 });
        const { id, method, params } = await request.json();
        if (method === 'eth_chainId') return Response.json({ jsonrpc: '2.0', id, result: '0x1' });
        if (method === 'eth_getTransactionReceipt') {
          window.txLookups.push(params[0]);
          const result = window.receiptStatus ? {
            transactionHash: depositTx, to: deposit, blockHash: '0x' + 'b'.repeat(64),
            blockNumber: '0x10', status: window.receiptStatus,
          } : null;
          return Response.json({ jsonrpc: '2.0', id, result });
        }
        return new Response(null, { status: 503 });
      };
    }, { deposit, depositTx });
    context.on('page', p => p.on('pageerror', error => errors.push(error.message)));
    let page = await context.newPage();
    context.on('requestfailed', req => {
      if (req.resourceType() === 'script' || req.resourceType() === 'document') {
        console.error(new URL(req.url()).pathname, req.failure()?.errorText);
      }
    });
    const button = name => page.getByRole('button', { name, exact: true });
    const review = async (compare = false) => {
      await button('Get optimal quote').click();
      if (compare) {
        await page.getByText('Compare 2 routes', { exact: false }).click();
        await page.getByText('Rift pick: 0.5 USDC more than the next estimate.').waitFor();
        assert.match(await page.locator('.route-comparison ol').innerText(), /99\.5 USDC/);
        assert.equal(await page.locator('.route-comparison li button').count(), 0);
        await page.getByText('Compare 2 routes', { exact: false }).click();
      }
      await button('Review & swap').click();
      const reviewedRoute = page.getByRole('dialog', { name: 'Review swap' }).getByRole('list', { name: 'Trade route' });
      await reviewedRoute.getByText('relay', { exact: true }).waitFor();
      await reviewedRoute.getByText('Delivery', { exact: true }).waitFor();
      assert.doesNotMatch(await reviewedRoute.innerText(), /kyberswap|across/i);
      await page.locator('#review-to').fill('bad-address');
      assert.equal(await button('Create order').isEnabled(), false);
      if (compare) await scanRecipient(page);
      else await page.locator('#review-to').fill(recipient);
    };
    const offline = async value => {
      await context.setOffline(value);
      await page.locator('.offline').waitFor({ state: value ? 'visible' : 'hidden' });
    };
    async function reopenOffline(cold = false) {
      if (cold) {
        await page.close();
        page = await context.newPage();
      }
      const shell = cold ? await page.goto(origin + '/swap?source=home') : await page.reload();
      assert.ok(shell?.fromServiceWorker(), 'The worker must serve the offline navigation');
      await page.locator('.amount-input').waitFor();
      assert.equal(await page.evaluate(() => navigator.onLine), false, 'Still offline after reopening');
      await page.locator('.offline').waitFor();
    }
    await page.goto(origin);
    await page.waitForFunction(() => !!navigator.serviceWorker.controller);
    await page.getByRole('combobox', { name: 'Appearance' }).selectOption('dark');
    await page.getByRole('banner').getByRole('link', { name: 'Launch app' }).click();
    assert.equal(new URL(page.url()).pathname, '/app');
    assert.equal(await page.getByRole('combobox', { name: 'Appearance' }).inputValue(), 'dark');
    await button('Skip intro').click();
    await button('Get optimal quote').waitFor();
    const appearance = page.getByRole('combobox', { name: 'Appearance' });
    const amount = await page.locator('#swap-amount').inputValue();
    assert.equal(await appearance.count(), 0);
    assert.equal(await page.getByRole('button', { name: /wallet/i }).count(), 0);
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await appearance.selectOption('light');
    assert.equal(await button('Paper').getAttribute('aria-pressed'), 'true');
    await button('Live').click();
    assert.equal(await button('Paper').getAttribute('aria-pressed'), 'true');
    await button('Enable Live trading').click();
    await button('Close Profile').click();
    assert.equal(await page.locator('html').getAttribute('data-theme'), 'light');
    assert.equal(await page.locator('#swap-amount').inputValue(), amount);
    assert.equal(await page.locator('.progress-panel, .history-panel').count(), 0);
    assert.deepEqual(await page.evaluate(() => window.foreignReads), []);
    assert.ok(!foreign.some(url => /walletconnect|reown|web3modal|fonts\.google/.test(url)));
    if (engine === chromium) {
      const cdp = await context.newCDPSession(page);
      assert.deepEqual((await cdp.send('Page.getAppManifest')).errors, []);
      assert.deepEqual((await cdp.send('Page.getInstallabilityErrors')).installabilityErrors, []);
      await cdp.detach();
    }
    await button('Install app').click();
    await page.getByText(/Offline access ready/).waitFor();
    await page.keyboard.press('Escape');
    await page.getByRole('dialog').waitFor({ state: 'hidden' });
    await page.locator('.amount-input').fill('0.5000');
    await review(true);
    assert.deepEqual(log.filter(row => row.path === '/quote').map(({ body }) => [body.quote_mode, body.include_candidates]),
      [['fast', undefined], ['optimal', true]]);
    await offline(true);
    await page.getByRole('dialog').waitFor({ state: 'hidden' });
    assert.equal(await button('Create order').count(), 0);
    assert.equal(writes().length, 0);
    const lastRead = log.length;
    // Simulate standalone detection only. Storage, worker and network state are real.
    await context.addInitScript(ios => {
      if (ios) Object.defineProperty(navigator, 'standalone', { value: true });
      else {
        const match = window.matchMedia.bind(window);
        window.matchMedia = query => match(query === '(display-mode: standalone)' ? 'all' : query);
      }
    }, engine === webkit);
    await reopenOffline(true);
    assert.equal(await button('Install app').count(), 0);
    await page.locator('.offline a').click();
    await button('No').click();
    await button('Next check').click();
    await page.locator('#swappy-prompt').fill('Swap 25 USDC on Base to SOL');
    await page.locator('#swappy-prompt').press('Enter');
    assert.equal(await button('Use draft & get live quote').isDisabled(), true);
    assert.equal(log.length, lastRead);
    await offline(false);
    await page.getByRole('link', { name: 'Swap', exact: true }).click();
    await review();
    await button('Create order').evaluate(el => {
      el.click();
      window.dispatchEvent(new Event('pagehide'));
      window.dispatchEvent(new Event('pageshow'));
    });
    await page.locator('.quote-error').filter({ hasText: 'Review interrupted' }).waitFor();
    await button('Try again').click();
    await button('Review & swap').click();
    await page.locator('#review-to').fill(recipient);
    assert.equal(writes().length, 0);
    const reviewed = quote.id;
    await button('Create order').click();
    const original = page.getByRole('list', { name: 'Originally quoted route' });
    assert.match(await original.innerText(), /relay/i);
    assert.doesNotMatch(await original.innerText(), /kyberswap|across/i);
    await button('Use an external wallet').click();
    await page.locator('.deposit-address-value').waitFor();
    assert.deepEqual(writes().map(row => row.body), [{ quote_id: reviewed, to_address: recipient }]);
    assert.equal(await page.evaluate(key => localStorage.getItem(key), marker), 'external');
    await offline(true);
    assert.equal(await page.locator('.deposit-address-value').count(), 0);
    await reopenOffline();
    assert.match(await original.innerText(), /ETH.*Ethereum.*USDC.*Base/i);
    await button('View details').click();
    assert.match(await page.locator('#deposit-panel').getByRole('list', { name: 'Originally quoted route' }).innerText(), /relay/i);
    assert.equal(await page.locator('#manual-tx,.deposit-address-value,.deposit-actions').count(), 0);
    assert.equal(await page.locator('.history-panel').count(), 0);
    assert.equal(await page.locator('.quest-panel').count(), 1, 'Keep the active order available offline');
    await offline(false);
    await button('Show manual deposit').waitFor();
    assert.equal(await page.locator('.deposit-address-value').count(), 0, 'Require a fresh choice after reconnect');
    const second = await context.newPage();
    await second.goto(origin + '/activity');
    await second.locator('.history-item').waitFor();
    assert.equal(await second.locator('.history-item').count(), 1);
    await second.getByRole('button', { name: 'Open deposit panel' }).click();
    await second.getByRole('button', { name: 'Show manual deposit' }).waitFor();
    assert.equal(await second.locator('.deposit-actions .btn-primary').count(), 0);
    await second.close();
    assert.equal(writes().length, 1);

    // A provider's receipt is a read-only observation, not an order transition.
    order = { ...order, status: 'funded', deposit_tx: depositTx };
    await button('Poll now').click();
    const tx = page.getByRole('group', { name: 'Deposit seen by Rift on Ethereum' });
    await tx.waitFor();
    assert.deepEqual(await page.evaluate(() => window.txLookups), [], 'No automatic transaction disclosure');
    for (const [status, message] of [[null, 'Not confirmed yet'], ['0x0', 'reports a failed transaction'],
      ['0x1', 'Only Rift can confirm']]) {
      await page.evaluate(value => { window.receiptStatus = value; }, status);
      await tx.getByRole('button', { name: 'Check transaction' }).click();
      await tx.getByText(message, { exact: false }).waitFor();
      assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem('swapper-orders-v1'))[0].status), 'funded');
      assert.equal(await page.evaluate(key => localStorage.getItem(key), marker), 'external');
      assert.equal(await page.locator('.deposit-actions,.deposit-address-value').count(), 0);
    }
    assert.deepEqual(await page.evaluate(() => window.txLookups), [depositTx, depositTx, depositTx]);
    order = { ...order, status: 'delivered', amount_out: '98.123456', payout_tx: payoutTx };
    await button('Poll now').click();
    await button('Preview receipt').waitFor();
    assert.match(await page.getByRole('link', { name: 'View delivery' }).getAttribute('href'), /basescan\.org\/tx\//);
    await button('Profile').click();
    await page.getByRole('link', { name: 'Activity', exact: true }).click();
    await page.getByRole('heading', { name: 'Activity', exact: true }).waitFor();
    await offline(true);
    const activity = await page.reload();
    assert.ok(activity.fromServiceWorker());
    await page.locator('.history-item').click();
    await page.getByText('Delivered: 98.123456 USDC on Base').waitFor();
    assert.equal(await button('Check transaction').count(), 0);
    const preview = button('Preview receipt');
    await preview.press('Enter');
    const dialog = page.getByRole('dialog', { name: 'Receipt preview' });
    const png = dialog.getByRole('img', { name: 'Delivered: ETH on Ethereum to USDC on Base' });
    await png.waitFor();
    assert.deepEqual(await png.evaluate(async img => {
      await img.decode();
      return [img.naturalWidth, img.naturalHeight, img.getBoundingClientRect().right <= innerWidth];
    }), [1080, 1152, true]);
    for (const value of [orderId, recipient, deposit, depositTx, payoutTx, order.amount_out]) {
      assert.ok(!(await dialog.innerText()).includes(value));
    }
    const download = page.waitForEvent('download');
    await dialog.getByRole('link', { name: 'Download PNG' }).click();
    const file = await download;
    assert.equal(file.suggestedFilename(), 'Swapper-receipt.png');
    assert.equal((await readFile(await file.path())).toString('hex', 0, 8), '89504e470d0a1a0a');
    await page.keyboard.press('Escape');
    await dialog.waitFor({ state: 'hidden' });
    assert.ok(await preview.evaluate(el => el === document.activeElement));
    const predictions = await context.newPage();
    const landing = await predictions.goto(origin + '/predictions');
    assert.ok(landing.fromServiceWorker(), 'Predictions must cold-start without loading a quote or wallet');
    await predictions.getByText(/Reconnect for Polymarket prices/).waitFor();
    assert.equal(await predictions.getByRole('button', { name: 'My picks' }).count(), 0);
    await predictions.getByRole('button', { name: 'Profile', exact: true }).click();
    await predictions.getByText('Settings', { exact: true }).click();
    await predictions.getByRole('button', { name: 'Paper', exact: true }).click();
    await predictions.getByRole('button', { name: 'Close Profile' }).click();
    await page.locator('#deposit-panel').waitFor({ state: 'detached' });
    await predictions.getByRole('button', { name: 'My picks' }).click();
    await predictions.getByText(/No paper picks yet/).waitFor();
    await predictions.getByRole('button', { name: 'Profile', exact: true }).click();
    await predictions.getByRole('link', { name: 'Activity', exact: true }).click();
    await predictions.locator('.history-item').waitFor();
    assert.deepEqual(await predictions.evaluate(() => window.foreignReads), []);
    await predictions.close();
    await offline(false);
    await page.locator('.history-item').click();
    await button('Preview receipt').waitFor();
    assert.equal(await page.locator('.deposit-actions,.deposit-address-value').count(), 0);
    assert.equal(writes().length, 1);
    const cached = await page.evaluate(async () => {
      const cache = await caches.open((await caches.keys()).find(k => k.startsWith('swapper-shell-')));
      return (await cache.keys()).map(request => new URL(request.url).pathname);
    });
    assert.ok(cached.includes('/index.html') && cached.includes('/appearance.js'));
    assert.ok(cached.some(path => /^\/assets\/Manrope-.*\.woff2$/.test(path)));
    assert.ok(cached.includes('/swappy_notices.txt'));
    assert.ok(cached.every(path => /^\/(assets\/[^/]+\.(?:js|css|woff2)|assets\/perp-coins-[\w-]+\.webp|icons\/[^/]+\.png|swappy\w+\.png|swappy_notices\.txt|index\.html|appearance\.js|favicon\.svg|manifest\.webmanifest)$/.test(path)));
    if (engine === chromium) {
      revision = 2;
      await page.evaluate(async () => {
        await caches.open('unrelated');
        await (await navigator.serviceWorker.getRegistration()).update();
      });
      await button('Update available').waitFor();
      assert.equal(await page.locator('#deposit-panel').count(), 1);
      await page.close();
      const next = await context.newPage();
      await next.goto(origin + '/#practice');
      await next.waitForFunction(async () => (await caches.keys()).some(key => key.startsWith('swapper-shell-next-')));
      await next.waitForFunction(async () => (await caches.keys()).filter(key => key.startsWith('swapper-shell-')).length === 1);
      assert.ok(await next.evaluate(() => caches.has('unrelated')));
      assert.equal(await next.evaluate(key => localStorage.getItem(key), marker), 'external');
    }
    assert.deepEqual(errors, []);
    await context.close();
    await website(browser, origin);
    await workspace(browser, origin);
    await externalWallets(browser, origin);
    await checkInvites(browser);
    await checkDeposit(browser, 'bitcoin.btc');
    await checkDeposit(browser, 'solana.sol');
    console.log(`${engine.name()}: cold offline launch, practice, routes, QR, contacts, interruption, order, two tabs, restart, transaction checks, offline receipt, portfolio, invites, wallet links, alerts, Bitcoin and Solana passed.`);
  } finally { await browser.close(); }
}

try {
  await checkHost();
  await run(chromium);
  await run(webkit);
} finally { server.close(); }
