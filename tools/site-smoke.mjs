import assert from 'node:assert/strict';

export async function website(browser, origin) {
  const context = await browser.newContext({ hasTouch: true, viewport: { width: 1280, height: 800 } });
  try {
    await context.route('https://**', route => route.abort());
    const page = await context.newPage();
    page.setDefaultTimeout(10000);
    const errors = [], requests = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('request', request => {
      const url = new URL(request.url());
      if (url.origin !== origin || request.method() !== 'GET' || /^\/(rift|perps-release|market-news)/.test(url.pathname)) {
        requests.push(url.pathname);
      }
    });
    await page.addInitScript(() => {
      localStorage.setItem('swapper-evm-connection-v1', '"injected"');
      localStorage.setItem('swapper-solana-connection-v1', '"solana"');
      window.probes = [];
      for (const name of ['ethereum', 'solana', 'phantom', 'solflare', 'backpack']) {
        Object.defineProperty(window, name, { get() { window.probes.push(name); } });
      }
      window.addEventListener('eip6963:requestProvider', () => window.probes.push('discovery'));
    });
    const button = name => page.getByRole('button', { name, exact: true });
    const link = name => page.getByRole('link', { name, exact: true });
    await page.goto(origin + '/home?utm_source=launch#preview');
    await page.waitForFunction(() => !!navigator.serviceWorker.controller);
    const appearance = page.getByRole('combobox', { name: 'Appearance' });
    const theme = value => page.waitForFunction(color => document.documentElement.dataset.theme === color, value);
    await page.emulateMedia({ colorScheme: 'dark' });
    await theme('dark');
    assert.equal(await appearance.inputValue(), 'system');
    await appearance.selectOption('light');
    await theme('light');
    await page.emulateMedia({ colorScheme: 'light' });
    await appearance.selectOption('dark');
    await theme('dark');
    await button('Watch demo').press('Enter');
    await button('Pause demo').press('Enter');
    await page.waitForFunction(() => !document.querySelector('dialog').getAnimations({ subtree: true })
      .some(animation => animation.playState === 'running'));
    await page.keyboard.press('ArrowRight');
    await page.getByRole('heading', { name: 'Compare the routes.' }).waitFor();
    await page.keyboard.press('Escape');
    assert.ok(await button('Watch demo').evaluate(node => node === document.activeElement));
    await button('Pause motion').click();
    await button('Play motion').waitFor();
    await button('What if SOL drops 10%?').click();
    await page.getByText(/down \$11\.40/).waitFor();
    assert.deepEqual(await page.evaluate(() => window.probes), []);

    await context.setOffline(true);
    await page.emulateMedia({ reducedMotion: 'reduce' });
    const home = await page.goto(origin + '/home/');
    assert.ok(home.fromServiceWorker(), 'The public tour must work offline');
    await button('Watch demo').waitFor();
    assert.equal(await appearance.inputValue(), 'dark');
    assert.equal(await page.evaluate(() => getComputedStyle(document.documentElement).colorScheme), 'dark');
    await page.evaluate(() => document.fonts.ready);
    for (const width of [1280, 768, 320, 375]) {
      await page.setViewportSize({ width, height: 812 });
      const fits = await page.evaluate(() => [...document.querySelectorAll('header, h1 span, button, summary')].every(el => {
        const box = el.getBoundingClientRect();
        return box.left >= 0 && box.right <= innerWidth;
      }));
      assert.ok(fits, `Website content must fit at ${width}px`);
    }
    await button('Open menu').tap();
    await button('How it works').tap();
    await button('Next step').tap();
    assert.equal(await page.evaluate(() => document.getAnimations().length), 0);
    await button('Close demo').tap();
    await button('Open menu').tap();
    await link('Features').tap();
    await button('Paper Perps').tap();
    await link('Try paper trading').waitFor();
    await button('Strategy Market').tap();
    assert.deepEqual(await page.evaluate(() => window.probes), []);
    assert.deepEqual(requests, [], 'The site must not request quotes, orders, market data or wallet services');
    assert.equal(await page.evaluate(() => localStorage.getItem('swapper-guide-seen-v1')), null);
    await link('Explore strategies').tap();
    await page.getByText('Reconnect to check Coinbase history.').waitFor();
    await button('Profile').tap();
    await page.getByText('Settings', { exact: true }).tap();
    assert.equal(await appearance.inputValue(), 'dark');
    await appearance.selectOption('system');
    await theme('light');
    assert.deepEqual(errors, []);
    console.log(`${browser.browserType().name()}: website, demo, reduced motion, wallet isolation and offline handoff passed.`);
  } finally { await context.close(); }
}
