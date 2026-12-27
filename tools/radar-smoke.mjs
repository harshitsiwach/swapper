import assert from 'node:assert/strict';
import { once } from 'node:events';
import { chromium, webkit } from 'playwright';
import { createSwapperServer } from '../server.js';
import { getAssetById } from '../src/lib/assets.js';

const usd = getAssetById('solana.usdc').address;
const mint = '8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR';
const other = 'CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8';
const server = createSwapperServer(() => { throw new Error('Unexpected relay'); });
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;

async function run(engine) {
  const browser = await engine.launch();
  try {
    const page = await browser.newPage({ viewport: { width: 375, height: 740 }, colorScheme: 'dark',
      reducedMotion: 'reduce', serviceWorkers: 'block' });
    page.setDefaultTimeout(10000);
    const button = name => page.getByRole('button', { name, exact: typeof name === 'string' });
    const problems = [], calls = [], checks = [];
    page.on('pageerror', error => problems.push(error.message));
    await page.addInitScript(() => {
      window.walletReads = [];
      for (const key of ['ethereum', 'solana', 'phantom']) {
        Object.defineProperty(window, key, { get() { window.walletReads.push(key); } });
      }
    });
    await page.route('**/*', route => {
      const url = new URL(route.request().url());
      if (url.origin === origin && url.pathname.startsWith('/mint-check/')) {
        checks.push([url.pathname + url.search, route.request().method()]);
        if (checks.length === 1) return route.fulfill({ status: 503 });
        return route.fulfill({ json: { mint, program: 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb',
          decimals: 6, supply: '18446744073709551615', slot: 441, at: Date.now(), canMint: checks.length === 2, canFreeze: true,
          extensions: ['transferHook', 'tokenMetadata'] } });
      }
      if (url.origin === origin && !url.pathname.startsWith('/rift/')) return route.continue();
      if (url.origin !== 'https://api.jup.ag' || route.request().method() !== 'GET') {
        problems.push(url.origin + url.pathname);
        return route.abort();
      }
      calls.push(url);
      const headers = { 'access-control-allow-origin': '*' };
      if (url.pathname.startsWith('/tokens/v2/')) {
        const row = { id: mint, name: 'Test token', symbol: 'BEAN', decimals: 6, launchpad: 'pump.fun',
          tokenProgram: 'TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb', liquidity: 12345.67, usdPrice: 1.6e-7,
          updatedAt: new Date().toISOString(), firstPool: { id: other, createdAt: new Date(Date.now() - 600000).toISOString() },
          stats1h: { priceChange: 12.83, numBuys: 23, numSells: 15, buyVolume: 300, sellVolume: 440 },
          audit: { mintAuthorityDisabled: true, freezeAuthorityDisabled: false, topHoldersPercentage: 27.5,
            devBalancePercentage: 2.5 } };
        if (url.pathname === '/tokens/v2/toptraded/24h') {
          return route.fulfill({ headers, json: [
            { ...row, graduatedPool: other, graduatedAt: new Date(Date.now() - 300000).toISOString() },
            { ...row, id: other, launchpad: 'another', firstPool: { createdAt: new Date(Date.now() - 31 * 86400000).toISOString() } },
          ] });
        }
        return route.fulfill({ headers, json: [row, { ...row, id: other, updatedAt: null, audit: { isSus: true } }] });
      }
      if (url.pathname !== '/swap/v2/order') { problems.push(url.pathname); return route.abort(); }
      const { inputMint, outputMint, amount } = Object.fromEntries(url.searchParams);
      return route.fulfill({ headers, json: { inputMint, outputMint, inAmount: amount, transaction: null, router: 'metis',
        mode: 'ultra', swapMode: 'ExactIn', outAmount: inputMint === usd ? '9007199254740993' : '24123456' } });
    });
    await page.goto(origin + '/help');
    const editor = page.locator('#swappy-prompt');
    const unfinished = 'Research SOL this week';
    await editor.fill(unfinished);
    await button('Meme Radar').click();
    const inspect = button(/^Inspect BEAN, 8qbHb/);
    await inspect.waitFor();
    const input = page.getByRole('searchbox', { name: 'Ticker or full Solana mint' });
    await input.fill(`${mint}&taker=x`);
    await button('Search').click();
    await page.getByText(/Enter one ticker/).waitFor();
    assert.equal(await input.evaluate(node => node === document.activeElement), true);
    await input.fill('');
    async function fit() {
      for (const width of [320, 375, 768, 1024, 1280, 1440]) {
        await page.setViewportSize({ width, height: 780 });
        await page.emulateMedia({ colorScheme: width >= 1024 ? 'light' : 'dark' });
        assert.deepEqual(await page.evaluate(() => [
          document.documentElement.scrollWidth <= innerWidth,
          [...document.querySelectorAll('.radar :is(button,input)')].every(node =>
            node.getBoundingClientRect().width >= 44 && node.getBoundingClientRect().height >= 44),
        ]), [true, true], `${width}px: width and touch targets`);
      }
      await page.setViewportSize({ width: 375, height: 740 });
    }
    await fit();
    await inspect.press('Enter');
    await page.getByText('2.50%', { exact: true }).waitFor();
    const pool = page.getByRole('link', { name: `First pool on Explorer: ${other}` });
    assert.equal(await pool.getAttribute('href'), `https://explorer.solana.com/address/${other}`);
    await button('Save mint').click();
    await button('Unsave mint').waitFor();
    await fit();
    assert.equal(calls.length, 1);
    assert.deepEqual(checks, []);
    const shield = page.getByRole('region', { name: 'Swappy Shield' });
    await button('Check on Solana').press('Enter');
    await shield.getByText(/Solana controls unknown/).waitFor();
    await button('Check on Solana').press('Space');
    await shield.getByText(/Finalized slot 441/).waitFor();
    await shield.getByText('18446744073709.551615 BEAN', { exact: true }).waitFor();
    await shield.getByText('Token-2022 / 6 decimals / Metadata on mint').waitFor();
    await shield.getByText(/Sources disagree/).waitFor();
    await shield.getByText(/transfer hook/).waitFor();
    assert.equal(await editor.inputValue(), unfinished);
    assert.deepEqual(checks, Array(2).fill([`/mint-check/${mint}`, 'GET']));
    assert.ok(await button('Check round trip').isDisabled());
    await fit();
    await button('Recheck on Solana').click();
    await shield.getByText(/Finalized slot 441/).waitFor();
    assert.equal(await shield.getByText(/Sources disagree/).count(), 0);
    await button('Check round trip').click();
    await page.getByText('24.123456 USDC', { exact: true }).waitFor();
    assert.deepEqual(calls.slice(1).map(url => Object.fromEntries(url.searchParams)), [
      { inputMint: usd, outputMint: mint, amount: '25000000' },
      { inputMint: mint, outputMint: usd, amount: '9007199254740993' },
    ]);
    await button('Track on paper').press('Enter');
    await page.getByText(/Tracked on paper/).waitFor();
    assert.equal(calls.length, 3);
    await button('100 USDC').press('Space');
    assert.equal(await page.getByText('24.123456 USDC', { exact: true }).count(), 0);
    // A second writer can finish just before this tab receives its storage event.
    await page.evaluate(id => localStorage.setItem('swapper-radar-v1', JSON.stringify([id])), other);
    await button('Unsave mint').click();
    await page.getByText(/record changed/).waitFor();
    assert.deepEqual(await page.evaluate(() => JSON.parse(localStorage.getItem('swapper-radar-v1'))), [other]);
    await page.evaluate(id => localStorage.setItem('swapper-radar-v1', JSON.stringify([id])), mint);
    await button(/Back to results/).click();
    assert.equal(await inspect.evaluate(node => node === document.activeElement), true);
    await button(/, stale, flagged$/).click();
    assert.ok(await button('Check round trip').isDisabled());
    assert.ok(await button('Check on Solana').isDisabled());
    assert.equal(await shield.getByText(/Finalized slot/).count(), 0);
    await button(/Back to results/).click();
    await button('Graduated').press('Enter');
    await inspect.waitFor();
    assert.equal(await button(/^Inspect/).count(), 1);
    await button('30d+ pools').press('Space');
    await button(/^Inspect BEAN, CktRu/).waitFor();
    const count = calls.length;
    await button('Pump.fun only').click();
    await page.getByText(/No Pump.fun matches/).waitFor();
    assert.equal(calls.length, count);
    await input.fill('name:Test token');
    await input.press('Enter');
    await inspect.waitFor();
    assert.equal(calls.at(-1).search, '?query=Test%20token');
    const before = calls.length;
    await button('Paper (1)').press('Enter');
    await button('Check paper exit').waitFor();
    await fit();
    assert.equal(calls.length, before);
    await button('Check paper exit').press('Enter');
    await page.getByText('From entry: -0.876544 USDC (-3.51%)', { exact: true }).waitFor();
    assert.deepEqual(calls.slice(before).map(url => url.pathname + url.search), [
      `/tokens/v2/search?query=${mint}`,
      `/swap/v2/order?inputMint=${mint}&outputMint=${usd}&amount=9007199254740993`,
    ]);
    assert.deepEqual(checks.at(-1), [`/mint-check/${mint}`, 'GET']);
    await button('Saved (1)').click();
    await inspect.waitFor();
    assert.equal(await page.getByRole('button', { name: /^Inspect/ }).count(), 1);
    assert.equal(calls.at(-1).searchParams.get('query'), mint);
    assert.deepEqual(await page.evaluate(() => JSON.parse(localStorage.getItem('swapper-radar-v1'))), [mint]);
    await page.context().setOffline(true);
    await page.getByText(/Offline\. Saved mints/).waitFor();
    await button(/^Remove /).click();
    await button('Saved (0)').waitFor();
    await button('Paper (1)').click();
    assert.ok(await button('Check paper exit').isDisabled());
    await button('Remove').click();
    await page.keyboard.press('Escape');
    await button('Remove').click();
    await button('Remove position').click();
    await button('Paper (0)').waitFor();
    assert.equal(await editor.inputValue(), unfinished);
    await editor.fill('Swappy Shield');
    await editor.press('Enter');
    await page.getByRole('heading', { name: 'Meme Radar' }).waitFor();
    assert.equal(await editor.inputValue(), 'Swappy Shield');
    assert.deepEqual(await page.evaluate(() => window.walletReads), []);
    assert.equal(checks.length, 4);
    assert.deepEqual(problems, []);
    console.log(`${engine.name()}: read-only radar, precise exit, saved mints, offline and responsive layout passed.`);
  } finally { await browser.close(); }
}

try { await Promise.all([run(chromium), run(webkit)]); }
finally { server.close(); }
