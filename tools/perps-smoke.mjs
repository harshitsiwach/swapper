import assert from 'node:assert/strict';
import { once } from 'node:events';
import { chromium, webkit } from 'playwright';
import { createSwapperServer } from '../server.js';

// Production shell, simulated depth and clock. Block every outgoing request
// even if some future code accidentally bypasses the public feed fixture.
const server = createSwapperServer(async () => new Response(null, { status: 503 }));
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;

async function exercise(browser) {
  const context = await browser.newContext({ serviceWorkers: 'block', reducedMotion: 'reduce' });
  const errors = [];
  const page = await context.newPage();
  page.on('pageerror', e => errors.push(e.message));
  page.setDefaultTimeout(9000);
  await page.clock.install({ time: Date.UTC(2026, 0, 1, 11, 59, 30) });
  await context.route('**/*', route => {
    const request = route.request(), url = new URL(request.url());
    if (url.origin === origin && request.method() === 'GET' && !/PrivySession|walletconnect|\/rift\//i.test(url.pathname)) {
      return route.continue();
    }
    errors.push(`${request.method()} ${url.pathname}`);
    return route.abort();
  });
  await page.addInitScript(() => {
    localStorage.setItem('swapper-privy-connection-v1', '"ethereum"');
    localStorage.setItem('swapper-evm-connection-v1', '"injected"');
    localStorage.setItem('swapper-solana-connection-v1', '"solana"');
    window.attempts = [];
    for (const key of ['ethereum', 'phantom', 'solana', 'backpack', 'solflare']) {
      Object.defineProperty(window, key, { get() { window.attempts.push(key); } });
    }
    window.addEventListener('eip6963:requestProvider', () => window.attempts.push('EIP-6963'));
    window.WebSocket = class { constructor() { window.attempts.push('socket'); } };
    window.mark = 100;
    const coins = ['BTC', 'ETH', 'SOL', 'HYPE', 'LINK', 'kPEPE', 'NEWCOIN'];
    const original = window.fetch.bind(window);
    window.fetch = async (url, init) => {
      if (url !== 'https://api.hyperliquid.xyz/info') return original(url, init);
      const data = JSON.parse(init.body);
      if (data.user || data.signature || data.action) window.attempts.push(data);
      if (data.type === 'metaAndAssetCtxs') {
        if (window.holdMetadata) await new Promise(resolve => { window.releaseMetadata = resolve; });
        const universe = coins.map(name => ({ name, maxLeverage: 20, szDecimals: 2, marginTableId: 20 }));
        return Response.json([{ universe, collateralToken: 0 }, coins.map(() => ({
          funding: '0.001', markPx: `${mark}`, oraclePx: `${mark}`, midPx: `${mark}`,
          openInterest: '100000', prevDayPx: '105.02', dayNtlVlm: '3000000',
        }))]);
      }
      if (data.type === 'l2Book') {
        const level = px => [{ px: `${px}`, sz: '500' }];
        return Response.json({ time: Date.now() - (window.stale ? 60000 : 0), coin: data.coin,
          levels: [level(mark - .01), level(mark + .01)] });
      }
      if (data.type === 'candleSnapshot') {
        const { coin, interval, endTime } = data.req;
        const step = interval === '1h' ? 3600000 : 900000;
        const count = Math.floor((endTime - data.req.startTime) / step);
        return Response.json(Array.from({ length: count }, (_, i) => ({
          t: endTime - (count - i) * step, s: coin, i: interval, l: '90', h: '110', o: '100', c: `${i % 2 ? 99 : 101}`, v: '42',
        })));
      }
      window.attempts.push(data);
      throw new Error('Disallowed request');
    };
  });
  const button = name => page.getByRole('button', { name, exact: true });
  const text = name => page.getByText(name, { exact: true });
  const stored = key => page.evaluate(k => JSON.parse(localStorage.getItem(`swapper-perps-${k}-v1`)), key);
  async function fit() {
    await page.evaluate(() => document.fonts.ready);
    for (const width of [320, 375, 768, 990, 1150, 1280]) {
      await page.setViewportSize({ width, height: 860 });
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      assert.equal(await page.locator('.topbar').evaluate(el => el.getAnimations({ subtree: true }).length), 0,
        'Reduced motion should not animate header breakpoints');
      const overflow = await page.evaluate(() => [...document.querySelectorAll('.topbar,.main-tabs,.pp-box,.pp-instruments,.pp-modes')]
        .filter(e => e.scrollWidth > e.clientWidth + 1 || e.getBoundingClientRect().right > innerWidth + 1)
        .map(e => [e.className, e.scrollWidth, e.clientWidth]));
      assert.deepEqual(overflow, [], `${width}px overflow: ${JSON.stringify(overflow)}`);
    }
  }
  await page.goto(origin + '/perps');
  await page.locator('.pp-candles').waitFor();
  await fit();
  await page.setViewportSize({ width: 320, height: 700 });
  await button('All markets').click();
  const markets = page.getByRole('dialog');
  const badge = name => markets.getByRole('button', { name }).locator('.pp-coin');
  assert.ok(await badge(/NEWCOIN/).isVisible(), 'A new contract still has a badge on a small phone');
  assert.equal(await badge(/NEWCOIN/).locator('span').count(), 0, 'No borrowed logo for an unknown contract');
  const imagePosition = icon => icon.locator('span').evaluate(el => getComputedStyle(el).backgroundPosition);
  const pepe = await imagePosition(badge(/kPEPE/));
  assert.notEqual(pepe, await imagePosition(badge(/LINK/)));
  await markets.getByRole('searchbox').fill('pepe');
  await markets.getByRole('button', { name: /kPEPE/ }).click();
  await page.getByRole('heading', { name: 'kPEPE-PERP' }).waitFor();
  assert.equal(await imagePosition(page.locator('.pp-pair .pp-coin')), pepe);
  assert.equal(await imagePosition(page.locator('.pp-ticket .pp-coin')), pepe);
  await button('Review paper long').click();
  await page.getByRole('heading', { name: /Open kPEPE long/ }).waitFor();
  assert.equal(await imagePosition(page.getByRole('dialog').locator('.pp-coin')), pepe);
  await page.keyboard.press('Escape');
  await page.setViewportSize({ width: 1280, height: 860 });
  await button('All markets').click();
  await page.getByRole('searchbox').fill('link');
  await page.getByRole('dialog').getByRole('button', { name: /LINK/ }).click();
  await page.getByRole('heading', { name: /LINK-PERP/ }).waitFor();
  await button('Select SOL perpetual').click();
  await button('3x').click();
  await button('Review paper long').click();
  await page.keyboard.press('Escape');
  assert.equal(await stored('paper'), null);
  await button('Review paper long').click();
  await button('Place paper trade').click();
  await button('Review paper close').waitFor();
  const [position] = (await stored('paper')).positions;
  assert.equal(position.coin, 'SOL');
  assert.equal(position.leverage, 3);
  for (let i = 0; i < 3; i++) {
    await page.clock.fastForward(10100);
    await page.waitForFunction(t => JSON.parse(localStorage.getItem('swapper-perps-paper-v1')).positions[0].last >= t,
      await page.evaluate(() => Date.now() - 1500));
  }
  assert.match((await stored('paper')).positions[0].funding, /^-/);
  await button('Review paper close').click();
  await button('Close paper position').click();
  await button('Long').waitFor();
  assert.equal((await stored('paper')).positions.length, 0);
  await button('Short').click();
  await button('5x').click();
  await button('Review paper short').click();
  await button('Place paper trade').click();
  await button('Review paper close').waitFor();
  await page.evaluate(() => { window.mark = 116; });
  await page.clock.fastForward(10200);
  await text('Near liquidation').waitFor();
  await page.evaluate(() => { window.mark = 122; });
  await page.clock.fastForward(10200);
  await page.getByText(/SOL short liquidated/).waitFor();
  const manual = await stored('paper');
  assert.equal(manual.positions.length, 0);
  await page.evaluate(() => { window.mark = 100; window.holdMetadata = true; });
  await page.getByRole('link', { name: 'Autopilot', exact: true }).click();
  const proposal = text('Write a plan or paste a code');
  await proposal.click();
  await page.waitForFunction(() => !!window.releaseMetadata);
  assert.ok(await button('Fill in settings').isDisabled(), 'A fast chart is not proof the market list has arrived');
  await page.evaluate(() => { window.holdMetadata = false; window.releaseMetadata(); });
  const prompt = page.getByRole('textbox', { name: 'Paper plan or SWAPPY1 code' });
  const example = await prompt.inputValue();
  await prompt.fill(example.replace('SOL', 'MISSING'));
  await button('Fill in settings').click();
  await page.getByText(/No supported MISSING/).waitFor();
  assert.ok(await prompt.isVisible(), 'Keep the proposal editable on error');
  await prompt.fill(example);
  await button('Fill in settings').click();
  await page.getByRole('heading', { name: /SOL-PERP/ }).waitFor();
  await button('Backtest 1 day').click();
  await text('Worst drawdown').waitFor();
  await button('3x').click();
  await proposal.click();
  const code = 'SWAPPY1:SOL:1W:100:DIP:5';
  await prompt.fill(`${code}:LIVE`);
  await button('Fill in settings').click();
  await page.getByText(/Invalid strategy/).waitFor();
  await prompt.fill(code);
  await button('Fill in settings').click();
  assert.equal(await button('1x').getAttribute('aria-pressed'), 'true');
  await button('Backtest 1 week').click();
  await page.locator('.pp-backtest').getByText('$100.00', { exact: true }).waitFor();
  await fit();
  assert.equal(await stored('pilot'), null);
  await button('Review paper run').click();
  await button('Start paper Autopilot').click();
  await button('Pause Autopilot').click();
  assert.equal((await stored('pilot')).status, 'paused');
  await button('Resume Autopilot').click();
  await button('Resume paper run').click();
  await page.evaluate(() => { window.mark = 93; });
  await page.clock.fastForward(10300);
  await page.waitForFunction(() => JSON.parse(localStorage.getItem('swapper-perps-pilot-v1')).pending === 'enter');
  assert.equal((await stored('pilot')).book.positions.length, 0);
  await page.clock.fastForward(10400);
  await text('Autopilot position').waitFor();
  await context.setOffline(true);
  await page.locator('.offline').waitFor();
  const paused = await stored('pilot');
  await context.setOffline(false);
  await button('Resume Autopilot').waitFor();
  await page.clock.fastForward(11000);
  assert.equal((await stored('pilot')).count, paused.count, 'Do not automatically resume');
  assert.deepEqual(await stored('paper'), manual);
  assert.deepEqual(await page.evaluate(() => window.attempts), []);
  await page.getByRole('link', { name: /Agent dashboard/ }).click();
  await page.getByRole('heading', { name: 'Agent dashboard' }).waitFor();
  await text('Paused here').waitFor();
  await text('No exits').waitFor();
  await text('Decision journal').click();
  await page.locator('.sw-agent-pilot details').getByText(/Entry signal/).waitFor();
  assert.deepEqual(await stored('pilot'), paused, 'Dashboard reads do not advance or reset a paused run');
  await page.getByRole('link', { name: /Open Autopilot/ }).click();
  await page.reload();
  await button('Resume Autopilot').waitFor();
  await button('Stop and close paper position').click();
  await button('End paper run').click();
  await text('Finished').waitFor();
  assert.equal((await stored('pilot')).book.positions.length, 0);
  assert.equal((await stored('pilot')).score.closed, 1);
  await page.getByRole('link', { name: 'Paper', exact: true }).click();
  await page.evaluate(() => { window.stale = true; });
  await page.clock.fastForward(10500);
  await button('Refresh prices').waitFor();
  assert.ok(await button('Review paper long').isDisabled());
  await page.evaluate(() => { window.stale = false; });
  await button('Refresh prices').click();
  await button('Review paper long').click();
  await page.evaluate(() => localStorage.setItem('swapper-perps-paper-v1', '{"changed":true}'));
  await button('Place paper trade').click();
  await page.getByText(/Reload before saving/).waitFor();
  assert.deepEqual(await stored('paper'), { changed: true });
  assert.deepEqual(await page.evaluate(() => window.attempts), []);
  assert.deepEqual(errors, []);
  await context.close();
}

try {
  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch();
    try {
      await exercise(browser);
      console.log(`${engine.name()}: perps fills, funding, liquidation, Autopilot, reconnect, stale prices, conflicts and wallet isolation passed.`);
    } finally { await browser.close(); }
  }
} finally { server.close(); }
