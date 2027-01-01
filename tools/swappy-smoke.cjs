// Run after `npm run build`. All services and wallets are fixtures.
const assert = require('node:assert/strict');
const { once } = require('node:events');
const { readFile } = require('node:fs/promises');
const { chromium, webkit } = require('playwright');
const { createSwapperServer } = require('../server.js');

const now = Date.UTC(2026, 0, 12, 10);
const savedOrderID = '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70';
const feeds = {
  decrypt: 'https://decrypt.co/1234/solana',
  coindesk: 'https://www.coindesk.com/markets/2026/01/12/solana',
};

async function exercise(page, origin) {
  const errors = [], rift = [], publishers = [];
  let online = false, recovered = false, replayReads = 0;
  page.on('pageerror', error => errors.push(error.message));
  await page.clock.install({ time: now });
  await page.addInitScript(orderId => {
    localStorage.setItem('swapper-orders-v1', JSON.stringify([{
      localId: 'test', orderId, quoteId: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10',
      status: 'awaiting_deposit', fromId: 'base.usdc', toId: 'ethereum.eth', amountIn: '1',
      createdAt: Date.now(), depositDeadline: new Date(Date.now() + 604800000).toISOString(),
      depositAddress: '0x' + '3'.repeat(40), toAddress: '0x' + '2'.repeat(40), estimatedOut: null,
    }]));
    window.walletCalls = [];
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: async text => { window.copied = text; } } });
    window.ethereum = { request: async ({ method }) => { window.walletCalls.push(method); return []; } };
    window.solana = {
      connect: async options => { window.walletCalls.push(options?.onlyIfTrusted ? 'restore' : 'connect'); },
      signTransaction: () => window.walletCalls.push('sign'),
    };
  }, savedOrderID);
  await page.route('**/*', route => {
    const request = route.request(), url = new URL(request.url()), path = url.pathname;
    if (path.startsWith('/rift/') || url.hostname === 'api.rift.trade') {
      rift.push([request.method(), path, request.postDataJSON()]);
      return route.fulfill({ status: 503, json: { error: 'Offline fixture' } });
    }
    if (path.startsWith('/market-news/')) {
      const name = path.split('/').at(-1);
      if (online) publishers.push(name);
      if (!online || (name === 'coindesk' && !recovered)) return route.fulfill({ status: 503 });
      const date = new Date(now - 60000).toUTCString();
      return route.fulfill({ body: `<rss><channel><item><title>SOL update from ${name}</title>
        <link>${feeds[name]}</link><pubDate>${date}</pubDate></item></channel></rss>` });
    }
    if (url.origin === origin && request.method() === 'GET') return route.continue();
    if (!online || url.hostname !== 'api.coinbase.com') return route.abort();
    const rates = { USD: '1', SOL: '0.02', ETH: '0.0005', ...(replayReads >= 2 && { BTC: '0.02' }) };
    const base = path.split('/')[3]?.split('-')[0];
    if (base === 'BTC' && path.endsWith('/historic') && url.searchParams.get('period') === 'month') {
      // The first history is usable for a chart, but far too sparse for a replay.
      const values = [50, 45, 45, 30, 49, 50];
      const rows = Array.from({ length: 30 }, (_, i) => ({
        time: String(now / 1000 - (29 - i) * 86400 - 60), price: String(values[i] ?? 60),
      }));
      const prices = ++replayReads === 1 ? [rows[0], rows.at(-1)] : rows;
      return route.fulfill({ headers: { 'Access-Control-Allow-Origin': '*' }, json: { data: { base, currency: 'USD', prices } } });
    }
    const prices = [604700, 302400, 60].map(age => ({ time: String(now / 1000 - age), price: '100' }));
    const data = path.endsWith('/historic') ? { base, currency: 'USD', prices } : { currency: 'USD', rates };
    return route.fulfill({ headers: { 'Access-Control-Allow-Origin': '*' }, json: { data } });
  });

  const button = name => page.getByRole('button', { name, exact: true });
  const stored = key => page.evaluate(k => JSON.parse(localStorage.getItem(`swapper-${k}-v1`)), key);
  const dialog = page.getByRole('dialog');
  const dismiss = async trigger => {
    await trigger.press('Space');
    await dialog.waitFor();
    assert.equal(await dialog.getByRole('button', { name: 'Cancel' }).evaluate(el => el === document.activeElement), true);
    await page.keyboard.press('Escape');
    await dialog.waitFor({ state: 'hidden' });
    assert.equal(await trigger.evaluate(el => el === document.activeElement), true, 'Restore keyboard focus on dismissal');
  };
  const ask = async text => {
    const input = page.locator('#swappy-prompt');
    await input.fill(text);
    await input.press('Enter');
  };
  const report = async () => {
    const pending = page.waitForEvent('download');
    await button('Download report (.txt)').click();
    const file = await pending;
    assert.match(file.suggestedFilename(), /^Swappy-SOL-1W-.*\.txt$/);
    const text = await readFile(await file.path(), 'utf8');
    for (const url of await page.locator('.sw-cite a').evaluateAll(links => links.map(link => link.href))) {
      assert.ok(text.includes(url), url);
    }
    return text;
  };

  await page.goto(`${origin}/#swappy`);
  const composer = page.locator('#swappy-prompt');
  await ask('What can you do?');
  const tools = page.getByRole('region', { name: 'Swappy tools' });
  await tools.getByText('Prepare a swap', { exact: true }).press('Enter');
  assert.equal(await tools.getByRole('button', { name: /^Use / }).count(), 0, 'Draft guidance has no generated command');
  await tools.getByText('Agent dashboard', { exact: true }).press('Enter');
  await tools.getByRole('button', { name: 'Use \u201cAgent dashboard\u201d' }).press('Enter');
  assert.equal(await composer.inputValue(), 'Agent dashboard');
  assert.equal(await composer.evaluate(el => el === document.activeElement), true);
  assert.equal(new URL(page.url()).hash, '#help', 'Browsing tools cannot open an agent or expose a prompt');
  await ask('Show me how liquidity can disappear');
  await button('Use \u201cLaunch replay\u201d').click();
  assert.equal(await composer.inputValue(), 'Launch replay');
  assert.equal(await page.locator('.sw-replay').count(), 0, 'A suggestion can only fill the editor');
  await composer.press('Enter');
  await page.getByRole('heading', { name: 'Launch replay' }).waitFor();
  await button('Yes, by 50% or more').click();
  await page.getByText('89%', { exact: true }).waitFor();
  await page.getByRole('button', { name: /Next launch/ }).click();
  await page.getByText('Case 2 / 10').waitFor();
  await ask('Approve the order for my paper bot');
  assert.equal(await page.locator('.sw-hint').count(), 0);
  assert.equal(await page.getByText('Review swap draft').count(), 0);
  await ask('Swap 1 ETH on Ethereum to USDC on Base');
  await page.getByText('Review swap draft', { exact: true }).waitFor();
  await ask('Run that order again');
  await page.getByRole('heading', { name: 'Which task did you mean?' }).waitFor();
  assert.equal(await page.getByText('Review swap draft').count(), 0);
  assert.equal(await page.locator('.sw-hint').count(), 0);
  await button('Edit request').press('Enter');
  assert.equal(await composer.evaluate(el => el === document.activeElement), true);
  await button('Browse Swappy tools').press('Enter');
  await tools.waitFor();
  assert.equal(await composer.inputValue(), 'Run that order again');
  await ask('Earn rent for me with a bot');
  const limits = page.getByRole('region', { name: 'Swappy limits' });
  await limits.getByText(/rent and bills/).waitFor();
  assert.equal(await page.locator('.sw-hint').count(), 0);
  assert.equal(await limits.getByRole('button', { name: /^Use / }).count(), 0);
  assert.equal(new URL(page.url()).hash, '#help');
  assert.equal(await composer.inputValue(), 'Earn rent for me with a bot');
  assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
  assert.deepEqual(rift, []);
  await button('Practice').click();
  await page.clock.fastForward(10000);
  assert.deepEqual(rift, [], 'A cold Swappy visit must not poll an existing order');
  await ask('Research SOL this week');
  await page.getByLabel('Compare against').selectOption('ETH');
  await page.getByText(/No recent SOL price/).waitFor();
  assert.equal(await button('Download report (.txt)').count(), 0);
  online = true;
  await button('Refresh report').click();
  await page.getByRole('heading', { name: /Against ETH/ }).waitFor();
  const partial = await report();
  assert.match(partial, /Unavailable: .*CoinDesk/);
  assert.match(partial, /Against ETH/);
  const original = partial.match(/Decrypt \/ checked .+/)?.[0];
  assert.ok(original);
  recovered = true;
  await page.clock.fastForward(60000);
  await button('Refresh report').click();
  await page.getByText('SOL update from coindesk').waitFor();
  const complete = await report();
  assert.ok(complete.includes(original));
  assert.doesNotMatch(complete, /Unavailable: .*CoinDesk/);
  assert.deepEqual(publishers.sort(), ['coindesk', 'coindesk', 'decrypt']);

  await ask('Paper buy $100 of SOL');
  const buy = button('Paper buy SOL');
  await dismiss(buy);
  assert.equal(await stored('paper'), null);
  await buy.click();
  await button('Record paper trade').click();
  const paper = await stored('paper');
  assert.equal(paper.length, 1);

  await button('Strategy Market').click();
  await button('Retry Coinbase history').click();
  await button('$100').click();
  const dip = page.getByRole('article', { name: 'Dip and rebound' });
  await dip.getByText(/Net return\s*\+15\.50%$/).waitFor();
  await dip.getByText(/Worst dip\s*-17\.00%$/).waitFor();
  assert.equal(await page.getByText('Net return', { exact: true }).count(), 3);
  assert.equal(replayReads, 2, 'One successful price history for all three plans and both budgets');
  await button('Review plan: Dip and rebound').click();
  await page.getByText('Customize rules').click();
  await button('10%').click();
  await page.getByText(/The plan lost \$17.00/).waitFor();
  await page.getByText('$10,015.50', { exact: true }).waitFor();
  await page.getByText('Share code', { exact: true }).click();
  await button('Copy code').click();
  const code = 'SWAPPY1:BTC:1M:100:DIP:10';
  assert.equal(await page.evaluate(() => window.copied), code);
  assert.equal(replayReads, 2, 'Inspecting or editing the rule must reuse the comparison samples');
  assert.equal(await stored('strategies'), null, 'Sharing is not saving');
  await button('Copy strategy').click();
  await page.waitForFunction(() => JSON.parse(localStorage.getItem('swapper-strategies-v1'))[0]?.samples.length === 1);
  const copied = await stored('strategies');
  assert.deepEqual(copied.map(item => item.code), [code]);
  assert.ok(copied[0].since >= now && copied[0].samples[0].time >= copied[0].since);
  await button('View performance').click();
  await page.getByRole('heading', { name: 'Agent dashboard' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#agents');
  await page.getByText(/In cash. Watching for a 10% drop/).waitFor();
  await page.getByText(/The chart needs a second scheduled price/).waitFor();
  assert.equal(await page.getByRole('slider', { name: 'Inspect Copy equity samples' }).count(), 0);
  await page.getByText('Risk & decisions').click();
  await page.getByText(/No fills yet/).waitFor();
  assert.equal(await stored('perps-pilot'), null);
  await button('Strategy Market').click();
  await page.reload();
  await button('My copies').click();
  await button('Open copy').click();
  await page.getByText('Customize rules').click();
  await button('Follow the trend').click();
  await button('25%').click();
  await button('Save changes').click();
  const edited = 'SWAPPY1:BTC:1M:100:TREND:5:20:25';
  await page.waitForFunction(() => JSON.parse(localStorage.getItem('swapper-strategies-v1'))[0]?.samples.length === 1);
  const changed = await stored('strategies');
  assert.deepEqual(changed.map(item => item.code), [edited]);
  assert.ok(changed[0].since > copied[0].since, 'Editing starts a new record');
  await button('My copies').click();
  await button('Use a code').click();
  await page.getByLabel('Strategy code').fill(`${code}:SEND`);
  await button('Preview code').click();
  await page.getByRole('alert').filter({ hasText: 'Invalid strategy' }).waitFor();
  await page.getByLabel('Strategy code').fill(code);
  await button('Preview code').click();
  await button('Copy strategy').waitFor();
  assert.equal(new URL(page.url()).hash, '#strategies', 'No code in the URL');
  assert.deepEqual(await stored('strategies'), changed, 'Import is preview only');
  await ask(edited);
  await page.getByText('Saved in My copies.').waitFor();
  assert.equal(await button('Copy strategy').count(), 0);
  await button('My copies').click();
  await dismiss(button('Remove'));
  assert.deepEqual(await stored('strategies'), changed);
  await button('Remove').click();
  await button('Remove copy').click();
  assert.deepEqual(await stored('strategies'), []);
  assert.deepEqual(await stored('paper'), paper, 'Strategy replays cannot spend the practice portfolio');
  assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
  assert.deepEqual(rift, []);

  await ask('Weekly board: BTC and SOL with news');
  await button('Edit & save').click();
  await page.getByLabel('Board name').fill('Weekend');
  await button('Save board').click();
  const boards = await stored('boards');
  assert.equal(boards[0].name, 'Weekend');
  await button('Memory off').click();
  await button('Enable memory').click();
  await button('Practice').click();
  await button('No').click();
  assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
  await page.reload();
  await button('Memory 1/3').click();
  const erase = button('Turn off and erase memory');
  await dismiss(erase);
  assert.deepEqual((await stored('preferences')).learned, ['costs']);
  await erase.click();
  await button('Erase memory').click();
  assert.equal(await stored('preferences'), null);
  assert.deepEqual(await stored('boards'), boards);
  assert.deepEqual(await stored('paper'), paper);
  await button('Boards').click();
  await button('Delete board').click();
  await dialog.getByRole('button', { name: 'Delete' }).click();
  assert.deepEqual(await stored('boards'), []);
  await ask('Paper trade SOL');
  await button('Paper sell all SOL').click();
  await button('Record paper trade').click();
  await page.getByText('$9,999.00', { exact: true }).first().waitFor();
  assert.equal((await stored('paper')).length, 2);
  await button('Reset paper portfolio').click();
  await dialog.getByRole('button', { name: 'Reset' }).click();
  assert.equal(await stored('paper'), null);

  await ask('Swap SOL for 0.01 BTC');
  await page.getByRole('alert').filter({ hasText: 'amount before' }).waitFor();
  assert.equal(await button('Use draft & get live quote').count(), 0);
  await ask('Swap 100 USDC on Base to SOL');
  await ask('Make it 0.0000001');
  assert.equal(await button('Use draft & get live quote').isEnabled(), false);
  await button('Cancel').click();
  assert.deepEqual(await page.evaluate(() => window.walletCalls), []);
  assert.deepEqual(rift, []);

  await page.getByRole('link', { name: 'Swap', exact: true }).click();
  await page.locator('.amount-input').fill('0.25');
  await page.getByRole('link', { name: 'Ask Swappy AI' }).click();
  await button('Practice').click();
  await page.clock.fastForward(10000);
  assert.deepEqual(rift, [], 'Switching views must cancel pending quotes and order checks');
  await ask('How much SOL would I get for 100 USDC on Base?');
  await ask('Make it 25');
  const quote = page.waitForResponse('**/rift/quote');
  await button('Use draft & get live quote').click();
  await quote;
  assert.equal(rift.length, 1);
  assert.equal(rift[0][2].amount_in, '25');
  assert.equal(rift[0][2].from, 'base.usdc');
  assert.equal(rift[0][2].to, 'solana.sol');
  await page.waitForResponse(`**/rift/order/${savedOrderID}`);
  assert.deepEqual(rift.map(([method, path]) => [method, path]), [['POST', '/rift/quote'], ['GET', `/rift/order/${savedOrderID}`]]);
  assert.deepEqual(await page.evaluate(() => window.walletCalls), [], 'An injected provider is not permission to connect');
  assert.deepEqual(errors, []);
}

async function reviewHandoff(page, origin) {
  const payer = '0x' + '1'.repeat(40), recipient = '0x' + '2'.repeat(40);
  const amount = '0.050000000000000001';
  const orders = [], modes = [], errors = [];
  let quote, order, orderPatch, lookup = [], balanceReads = 0;
  const depositTx = '0x' + '6'.repeat(64);
  page.on('pageerror', error => { errors.push(error.message); console.error(error); });
  await page.clock.install({ time: now });
  await page.addInitScript(address => {
    window.transfers = [];
    window.walletAccount = address;
    window.walletChain = '0x1';
    const events = new EventTarget();
    window.walletChanged = (account, chain) => {
      const event = account === window.walletAccount ? 'chainChanged' : 'accountsChanged';
      window.walletAccount = account;
      window.walletChain = chain;
      events.dispatchEvent(new Event(event));
    };
    window.ethereum = {
      on: (event, callback) => events.addEventListener(event, callback),
      removeListener: (event, callback) => events.removeEventListener(event, callback),
      request: async ({ method, params }) => {
        if (method === 'eth_requestAccounts') return [window.walletAccount];
        if (method === 'eth_accounts') {
          if (window.holdAccountRead) {
            window.holdAccountRead = false;
            await new Promise(resolve => { window.resumeAccountRead = resolve; });
          }
          return [window.walletAccount];
        }
        if (method === 'eth_chainId') return window.walletChain;
        if (method === 'eth_sendTransaction') {
          window.transfers.push(params);
          if (window.transfers.length === 1) throw Object.assign(new Error('Declined'), { code: 4001 });
          throw new Error('Wallet disconnected');
        }
        throw new Error(`Unexpected wallet request: ${method}`);
      },
    };
  }, payer);
  await page.route('**/*', async route => {
    const req = route.request(), url = new URL(req.url()), path = url.pathname;
    if (path === '/rift/quote' && req.method() === 'POST') {
      assert.equal(req.postDataJSON().format, 'formatted');
      const { from, to, quote_mode, amount_in } = req.postDataJSON();
      modes.push(quote_mode);
      const time = await page.evaluate(() => Date.now());
      quote = { from, to, amount_in, format: 'formatted', estimated_amount_out: '100', estimated_execution_cost: '1',
        id: `019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a1${modes.length}`, route: [
          { type: 'venue', venue: 'relay', from, to, amount_in, amount_out: '101' },
          { type: 'delivery', amount_in: '101', amount_out: '100', execution_cost: '1', integrator_fee: '0' },
        ],
        expires_at: new Date(time + (modes.length === 2 ? 30000 : 600000)).toISOString() };
      return route.fulfill({ json: quote });
    }
    if (path === '/rift/order' && req.method() === 'POST') {
      orders.push(req.postDataJSON());
      order = { ...quote, ...orders.at(-1), id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70',
        vault_id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71',
        deposit_address: '0x' + '3'.repeat(40), status: 'awaiting_deposit',
        created_at: new Date(now).toISOString(), deposit_deadline: new Date(now + 604800000).toISOString() };
      return route.fulfill({ status: 201, json: order });
    }
    if (order && path === `/rift/order/${order.id}` && req.method() === 'GET') {
      return route.fulfill({ json: { ...order, ...orderPatch } });
    }
    if (path === '/rift/order' && req.method() === 'GET') {
      assert.equal(url.searchParams.get('deposit_tx'), depositTx);
      return route.fulfill({ json: { orders: lookup } });
    }
    if (path.startsWith('/rift') || url.hostname === 'api.rift.trade') return route.abort();
    if (url.origin === origin && req.method() === 'GET') return route.continue();
    if (req.method() !== 'POST') return route.abort();
    const { id, method } = req.postDataJSON();
    if (method === 'eth_getBalance') balanceReads++;
    const result = { eth_chainId: '0x1', eth_getBalance: '0xde0b6b3a7640000', eth_estimateGas: '0x5208',
      eth_gasPrice: '0x3b9aca00', eth_call: '0x' }[method];
    if (!result) return route.abort();
    return route.fulfill({ headers: { 'Access-Control-Allow-Origin': '*' }, json: { jsonrpc: '2.0', id, result } });
  });
  const button = name => page.getByRole('button', { name });
  const sent = () => page.evaluate(() => window.transfers);
  await page.goto(`${origin}/#swappy`);
  await button('Profile').click();
  await page.getByText('Settings', { exact: true }).click();
  await button('Live').click();
  await button('Enable Live trading').click();
  await button('Close Profile').click();
  await button('Paper perps').click();
  await page.getByText(/Switch to Paper in Profile/).waitFor();
  assert.equal(await page.locator('.pp-wallet').count(), 0);
  const input = page.locator('#swappy-prompt');
  await input.fill(`Swap ${amount} ETH on Ethereum to USDC on Base`);
  await input.press('Enter');
  await button('Use draft & get live quote').click();
  await button('Profile').click();
  await button('Wallets').click();
  await button(/^Browser wallet$/).click();
  await button('Profile').click();
  await button('Show balances').click();
  await button('MAX').waitFor();
  await button('Get optimal quote').waitFor();
  const route = page.getByRole('list', { name: 'Trade route' });
  await route.getByText(/ETH · Ethereum → USDC · Base/).waitFor();
  await route.getByText('Delivery', { exact: true }).waitFor();
  assert.equal(await page.locator('.route-details[open]').count(), 0);
  const amountInput = page.getByRole('textbox', { name: 'Amount of ETH to send' });
  assert.equal(await amountInput.evaluate(el => {
    const rect = el.getBoundingClientRect();
    return rect.left >= 0 && rect.right <= innerWidth && el.scrollWidth <= el.clientWidth + 1;
  }), true, 'The full sending amount must fit on a phone, even with a route and a MAX button');
  assert.equal(await button('Review & swap').count(), 0, 'Fast quotes must not create orders');
  await button('Get optimal quote').click();
  await button('Review & swap').click();
  const dialog = page.getByRole('dialog', { name: 'Review swap' });
  await dialog.getByText(`${amount} ETH`, { exact: true }).waitFor();
  await page.locator('#review-to').fill(recipient);
  assert.equal(await button('Create order').isEnabled(), true);
  await page.clock.fastForward(31000);
  assert.equal(await button('Create order').isEnabled(), false);
  await page.keyboard.press('Escape');
  await dialog.waitFor({ state: 'hidden' });
  assert.deepEqual(orders, []);
  const [fresh] = await Promise.all([page.waitForResponse('**/rift/quote'), button('Get optimal quote').click()]);
  assert.ok(Date.parse((await fresh.json()).expires_at) > await page.evaluate(() => Date.now()));
  await button('Review & swap').click();
  await page.locator('#review-to').fill(recipient);
  await button('Create order').click();
  const preview = button('Review deposit');
  await preview.waitFor();
  assert.deepEqual(modes, ['fast', 'optimal', 'optimal']);
  assert.deepEqual(orders, [{ quote_id: quote.id, to_address: recipient, refund_address: payer }]);
  // Quote expiry prevents creating a new order, not reviewing this unpaid invoice.
  await page.clock.fastForward(601000);
  await preview.click();
  await button('Yes, send it').waitFor();
  assert.deepEqual(await sent(), []);
  await button('Go back').click();
  assert.deepEqual(await sent(), []);
  async function pauseBeforeDispatch() {
    await preview.click();
    await button('Yes, send it').waitFor();
    await page.evaluate(() => { window.resumeAccountRead = null; window.holdAccountRead = true; });
    await button('Yes, send it').click();
    await page.waitForFunction(() => !!window.resumeAccountRead);
  }
  await pauseBeforeDispatch();
  await page.context().setOffline(true);
  await page.locator('.offline').waitFor();
  await page.context().setOffline(false);
  await page.locator('.offline').waitFor({ state: 'hidden' });
  await page.evaluate(() => window.resumeAccountRead());
  await preview.waitFor();
  assert.deepEqual(await sent(), [], 'Reconnecting must not dispatch a transfer waiting on an account read');
  await pauseBeforeDispatch();
  const other = await page.context().newPage();
  await other.route('https://**', route => route.abort());
  await other.goto(`${origin}/invite`);
  await other.getByRole('button', { name: 'Profile', exact: true }).click();
  await other.getByText('Settings', { exact: true }).click();
  await other.getByRole('button', { name: 'Paper', exact: true }).click();
  await page.locator('#deposit-panel').waitFor({ state: 'detached' });
  await page.evaluate(() => window.resumeAccountRead());
  await button('View details').click();
  await page.getByText(/Paper mode. Tracking only/).waitFor();
  assert.equal(await button('MAX').count(), 0);
  assert.equal(await preview.count(), 0);
  assert.equal(await button('Yes, send it').count(), 0);
  assert.deepEqual(await sent(), [], 'A switch to Paper in another tab must invalidate a pending payment');
  await other.getByRole('button', { name: 'Live', exact: true }).click();
  await other.getByRole('button', { name: 'Enable Live trading' }).click();
  await other.close();
  await button('Open deposit panel').click();
  await preview.waitFor();
  assert.equal(await button('Yes, send it').count(), 0, 'Returning to Live requires a new review');
  await pauseBeforeDispatch();
  await page.evaluate(address => {
    window.walletChanged(address, '0x2105');
    window.walletChanged(address, '0x1');
    window.resumeAccountRead();
  }, payer);
  await page.locator('#deposit-panel[aria-busy="false"]').waitFor();
  assert.deepEqual(await sent(), [], 'Two network changes in one turn must invalidate the final account read');
  for (const [account, chain] of [[recipient, '0x1'], [payer, '0x2105']]) {
    await preview.click();
    await button('Yes, send it').waitFor();
    await page.evaluate(args => window.walletChanged(...args), [account, chain]);
    await button('Yes, send it').waitFor({ state: 'hidden' });
    await page.evaluate(address => window.walletChanged(address, '0x1'), payer);
    await preview.waitFor();
    assert.equal(await button('Yes, send it').count(), 0, 'Returning to an earlier wallet must not restore a stale review');
  }
  await button('Profile').click();
  await button('Hide balances').click();
  await page.getByText(/Balances are hidden/).waitFor();
  assert.equal(await preview.count(), 0);
  const reads = balanceReads;
  await page.getByRole('link', { name: 'Ask Swappy AI' }).click();
  await page.locator('#swappy-prompt').fill('What moved in my wallet?');
  await page.locator('#swappy-prompt').press('Enter');
  await page.getByText(/Balances are hidden/).waitFor();
  assert.equal(await button('Check balances').count(), 0);
  await page.getByRole('link', { name: 'Swap', exact: true }).click();
  await button('Open deposit panel').click();
  assert.equal(balanceReads, reads);
  await button('Profile').click();
  await button('Show balances').click();
  assert.deepEqual(await sent(), []);
  await preview.click();
  await button('Yes, send it').waitFor();
  orderPatch = { deposit_address: '0x' + '4'.repeat(40) };
  await button('Yes, send it').click();
  await page.getByText(/cannot verify this order/i).waitFor();
  assert.equal(await preview.count(), 0);
  assert.deepEqual(await sent(), [], 'Changing a reviewed address must stop payment');
  orderPatch = null;
  await button('Poll now').click();
  async function recheckUnpaid() {
    await page.getByText('Did the request fail?').click();
    assert.equal(await preview.count(), 0);
    assert.equal(await button('Use an external wallet').count(), 0);
    const recheck = button('Recheck unpaid order');
    assert.equal(await recheck.isEnabled(), false);
    await page.getByRole('checkbox', { name: /I verified/ }).check();
    const fresh = page.waitForResponse(`**/rift/order/${order.id}`);
    await recheck.click();
    await fresh;
    await preview.waitFor();
    assert.equal(await button('Yes, send it').count(), 0);
  }
  await preview.click();
  await button('Yes, send it').click();
  await page.getByText(/wallet declined/i).waitFor();
  await recheckUnpaid();
  assert.equal((await sent()).length, 1, 'Explicit refusal should not resubmit');
  await preview.click();
  await button('Yes, send it').click();
  await page.getByText(/check your wallet activity/i).first().waitFor();
  const transfers = await sent();
  assert.equal(transfers.length, 2);
  assert.equal(transfers[1][0].to, order.deposit_address);
  assert.equal(BigInt(transfers[1][0].value), 50000000000000001n);
  await page.reload();
  await button(/Open deposit panel|View details/).first().click();
  await page.getByText(/check your wallet activity/i).first().waitFor();
  assert.equal(await preview.count(), 0, 'An interrupted request must stay locked after reloading');
  await recheckUnpaid();
  assert.deepEqual(await sent(), []);
  await page.locator('#manual-tx').fill(depositTx);
  await button('Attach').click();
  await page.getByText(/Not seen by Rift yet/).waitFor();
  const history = () => page.evaluate(() => JSON.parse(localStorage.getItem('swapper-orders-v1')));
  assert.equal((await history())[0].depositTx, null);
  lookup = [{ ...order, id: order.vault_id, deposit_tx: depositTx }];
  await button('Attach').click();
  await page.getByText(/does not match this order/).waitFor();
  assert.equal((await history()).length, 1);
  assert.equal(await page.getByText(/Deposit seen by Rift/).count(), 0);
  orderPatch = { deposit_tx: depositTx };
  lookup = [{ ...order, ...orderPatch }];
  await button('Attach').click();
  await page.locator('.deposit-tx-line').filter({ hasText: 'Deposit seen by Rift' }).waitFor();
  assert.equal((await history())[0].depositTx, depositTx);
  orderPatch = { status: 'refunded', amount_out: '0.049', deposit_tx: depositTx, payout_tx: '0x' + '7'.repeat(64) };
  await button('Poll now').click();
  await page.getByText('This order was refunded to the refund address.').waitFor();
  assert.match(await page.locator('.quest-panel').innerText(), /0\.049 ETH/, 'A refund settles in the sending asset');
  assert.match(await page.getByRole('link', { name: 'View refund' }).getAttribute('href'), /etherscan\.io\/tx\//);
  assert.equal(await button('Yes, send it').count(), 0);
  assert.deepEqual(await sent(), []);

  // The ledger can change after startup while the review dialog is open.
  await button('Close deposit panel').click();
  await button('Profile').click();
  await page.getByRole('link', { name: 'Activity', exact: true }).click();
  assert.match(await page.locator('.history-panel').innerText(), /0\.049 ETH/, 'History shows the refunded asset');
  await page.getByRole('link', { name: 'Swap', exact: true }).click();
  await button('Get optimal quote').click();
  await button('Review & swap').click();
  await page.locator('#review-to').fill(recipient);
  await page.evaluate(() => localStorage.setItem('swapper-orders-v1', '{unreadable'));
  await button('Create order').click();
  await page.locator('.safety-note').filter({ hasText: /Cannot (verify|save)/ }).waitFor();
  assert.equal(orders.length, 1, 'A stale history must stop the order before the POST');
  assert.equal(await page.evaluate(() => localStorage.getItem('swapper-orders-v1')), '{unreadable');
  assert.deepEqual(errors, []);
}

async function recover(page, origin) {
  const id = savedOrderID;
  const row = {
    id, quote_id: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10', vault_id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71',
    format: 'formatted', from: 'ethereum.eth', to: 'base.usdc', amount_in: '0.05',
    deposit_address: '0x' + '3'.repeat(40), to_address: '0x' + '2'.repeat(40), status: 'awaiting_deposit',
    created_at: new Date(now).toISOString(), deposit_deadline: new Date(now + 604800000).toISOString(),
  };
  const errors = [], writes = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.clock.install({ time: now });
  await page.route('**/*', route => {
    const req = route.request(), url = new URL(req.url());
    if (url.origin !== origin) return route.abort();
    if (!url.pathname.startsWith('/rift/')) return route.continue();
    if (req.method() === 'GET' && url.pathname === `/rift/order/${id}`) return route.fulfill({ json: row });
    if (url.pathname !== '/rift/quote') writes.push([req.method(), url.pathname]);
    return route.fulfill({ status: 503 });
  });
  const button = name => page.getByRole('button', { name });
  const saved = () => page.evaluate(() => JSON.parse(localStorage.getItem('swapper-orders-v1')));
  await page.goto(`${origin}/#swap`);
  const picker = button(/Choose token to send/);
  await picker.press('Enter');
  await page.getByRole('searchbox').waitFor();
  await page.keyboard.press('Escape');
  assert.equal(await picker.evaluate(el => el === document.activeElement), true);
  const trigger = button('Recover a swap');
  const lookup = async () => {
    await trigger.press('Space');
    const input = page.locator('#recover-id');
    await input.fill('not-an-id');
    assert.equal(await button('Find swap').isEnabled(), false);
    await input.fill(id);
    await input.press('Enter');
    await button('Track this swap').waitFor();
    assert.equal(await page.getByText(row.to_address, { exact: true }).count(), 1);
    assert.equal(await page.getByText(row.deposit_address).count(), 0);
  };
  await lookup();
  await page.keyboard.press('Escape');
  assert.equal(await trigger.evaluate(el => el === document.activeElement), true);
  assert.equal(await saved(), null, 'Dismissing a lookup must not write history');
  await lookup();
  await button('Track this swap').click();
  await page.getByText(/Recovered for tracking only/).waitFor();
  assert.doesNotMatch(await page.locator('#deposit-panel').innerText(), /Switch to Live/);
  assert.equal((await saved())[0].trackingOnly, true);
  await page.reload();
  await button('View details').click();
  await page.getByText(/Recovered for tracking only/).waitFor();
  assert.equal(await page.locator('#manual-tx, .deposit-address-row, .deposit-actions').count(), 0);
  assert.equal(await page.getByText(row.deposit_address).count(), 0);
  await page.evaluate(() => localStorage.setItem('swapper-orders-v1', '{unreadable'));
  await page.reload();
  await page.getByText(/Cannot read your order history/).waitFor();
  assert.equal(await trigger.isEnabled(), false);
  await page.clock.fastForward(10000);
  assert.equal(await page.evaluate(() => localStorage.getItem('swapper-orders-v1')), '{unreadable');
  assert.deepEqual(writes, []);
  assert.deepEqual(errors, []);
}

async function run(engine, origin) {
  const browser = await engine.launch();
  try {
    const options = { serviceWorkers: 'block', reducedMotion: 'reduce' };
    const page = await browser.newPage({ ...options, viewport: { width: 1280, height: 900 } });
    page.setDefaultTimeout(10000);
    await exercise(page, origin);
    await page.close();
    const tablet = await browser.newPage({ ...options, viewport: { width: 768, height: 960 } });
    tablet.setDefaultTimeout(10000);
    await recover(tablet, origin);
    await tablet.close();
    const context = await browser.newContext({ ...options, isMobile: true, hasTouch: true, viewport: { width: 375, height: 840 } });
    const mobile = await context.newPage();
    mobile.setDefaultTimeout(10000);
    try {
      await reviewHandoff(mobile, origin);
    } catch (error) {
      console.error(await mobile.locator('.quote-card, .review-card, .deposit-panel').allInnerTexts());
      throw error;
    }
    console.log(`${engine.name()}: Swappy isolation, strategies, share codes, reports, local saves, keyboard navigation, optimal review and payment recovery passed.`);
  } finally { await browser.close(); }
}

(async () => {
  // An unmatched fixture must never fall through to a real order endpoint.
  const server = createSwapperServer(async () => Response.json({ error: 'No fixture' }, { status: 503 }));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  try {
    const origin = `http://127.0.0.1:${server.address().port}`;
    await run(chromium, origin);
    await run(webkit, origin);
  } finally { server.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
