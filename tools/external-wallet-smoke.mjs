import assert from 'node:assert/strict';

// Give the production bundle a mobile HTTPS origin without navigating to a real wallet.
export async function externalWallets(browser, server) {
  const origin = 'https://swapper.test';
  const page = await browser.newPage({ viewport: { width: 375, height: 812 }, hasTouch: true, isMobile: true,
    serviceWorkers: 'block', reducedMotion: 'reduce' });
  const errors = [];
  page.setDefaultTimeout(8000);
  page.on('pageerror', error => errors.push(error.message));
  await page.route('**/*', async route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin !== origin || request.method() !== 'GET' || url.pathname.startsWith('/rift')) {
      if (url.pathname === '/rift/order' || url.origin !== origin) errors.push(url.pathname);
      return route.fulfill({ status: 503, json: {} });
    }
    return route.fulfill({ response: await page.request.get(server + url.pathname) });
  });
  await page.clock.install();
  await page.addInitScript(() => {
    window.calls = [];
    window.providers = ['First', 'Second'].map((name, index) => {
      const address = '0x' + String(index + 1).repeat(40);
      return { info: { name, rdns: `test.${name.toLowerCase()}`, uuid: crypto.randomUUID() },
        provider: { async request({ method }) {
          window.calls.push(`${name}:${method}`);
          if (method === 'eth_requestAccounts') {
            if (window.hold) await new Promise(resolve => { window.release = resolve; });
            if (window.refuse) throw Object.assign(new Error('Declined'), { code: 4001 });
            return [address];
          }
          if (method === 'eth_chainId') return '0x1';
          if (method === 'eth_accounts') return [window.changed || address];
          throw new Error('Unexpected wallet request');
        } } };
    });
    window.addEventListener('eip6963:requestProvider', () => {
      window.calls.push('discover');
      if (sessionStorage.installed) {
        for (const detail of window.providers) window.dispatchEvent(new CustomEvent('eip6963:announceProvider', { detail }));
      }
    });
  });
  const sheet = page.getByRole('dialog', { name: 'Wallets' });
  const button = name => page.getByRole('button', { name, exact: true });
  const calls = () => page.evaluate(() => window.calls);
  const selectSecond = async () => {
    await button('Browser wallet').click();
    await button('Second').click();
  };
  try {
    await page.goto(`${origin}/wallets?private=not-shared#wallets`);
    await sheet.waitFor();
    assert.deepEqual(await calls(), []);
    await button('Browser wallet').click();
    await sheet.getByText(/No EVM wallet found/).waitFor();
    await button('Solana browser wallet').click();
    await sheet.getByText(/No Solana wallet found/).waitFor();
    const path = `${encodeURIComponent(origin + '/wallets')}?ref=${encodeURIComponent(origin)}`;
    const links = await sheet.getByRole('link').evaluateAll(nodes => nodes.map(a => a.href));
    assert.deepEqual(links, ['https://link.metamask.io/dapp/swapper.test/wallets', `https://phantom.com/ul/browse/${path}`,
      `https://solflare.com/ul/v1/browse/${path}`, `https://backpack.app/ul/v1/browse/${path}`]);
    assert.ok(await sheet.evaluate(el => el.scrollWidth <= el.clientWidth));
    assert.deepEqual(await calls(), ['discover']);
    await page.keyboard.press('Escape');
    await sheet.waitFor({ state: 'hidden' });

    await page.evaluate(() => { sessionStorage.installed = 'yes'; });
    await page.goto(`${origin}/wallets`);
    await button('Browser wallet').click();
    await button('First').waitFor();
    assert.deepEqual(await calls(), ['discover'], 'No account request before selecting a provider');
    await page.evaluate(() => { window.hold = true; });
    await button('Second').click();
    await button('Stop waiting').waitFor();
    await page.keyboard.press('Escape');
    await sheet.getByText(/Connection cancelled/).waitFor();
    await page.evaluate(() => window.release());
    await selectSecond();
    await button('Stop waiting').click();
    await sheet.getByText(/Connection cancelled/).waitFor();
    await page.evaluate(() => window.release());
    await selectSecond();
    await button('Stop waiting').waitFor();
    await page.clock.fastForward(121000);
    await sheet.getByText(/Connection timed out/).waitFor();
    await page.evaluate(() => { window.release(); window.hold = false; window.refuse = true; });
    await selectSecond();
    await sheet.getByText(/Connection cancelled/).waitFor();
    assert.ok((await calls()).slice(1).every(call => call === 'Second:eth_requestAccounts'));
    await page.evaluate(() => { window.refuse = false; window.changed = '0x' + '3'.repeat(40); });
    await selectSecond();
    await sheet.getByText(/Could not verify/).waitFor();
    assert.equal(await page.evaluate(() => localStorage.getItem('swapper-evm-connection-v1')), null);
    await page.evaluate(() => { window.changed = null; });
    await selectSecond();
    await page.locator('.profile-button[data-connected=true]').waitFor();
    assert.ok((await calls()).slice(1).every(call => /^Second:eth_(requestAccounts|accounts|chainId)$/.test(call)));
    await page.reload();
    await page.locator('.profile-button[data-connected=true]').waitFor();
    assert.deepEqual(await calls(), ['discover', 'Second:eth_accounts', 'Second:eth_chainId']);
    await button('Profile').click();
    await button('Wallets').click();
    await sheet.getByText('Second / Chain 1').waitFor();
    await button('Disconnect').click();
    await page.locator('.profile-button[data-connected=false]').waitFor();
    await page.reload();
    await button('Profile').click();
    await button('Wallets').click();
    await button('Browser wallet').waitFor();
    assert.deepEqual(await calls(), []);
    assert.deepEqual(errors, []);
  } finally { await page.close(); }
}
