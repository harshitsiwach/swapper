import assert from 'node:assert/strict';
import { once } from 'node:events';
import { chromium, webkit } from 'playwright';
import { createSwapperServer } from '../server.js';
import { slide } from './trade-gestures.mjs';

// Run the production shell with a synthetic venue. Never forward an API call.
const server = createSwapperServer(async () => new Response(null, { status: 503 }));
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;

function venue() {
  for (const [type, session] of [['privy', 'ethereum'], ['evm', 'injected'], ['solana', 'solana']]) {
    localStorage.setItem(`swapper-${type}-connection-v1`, JSON.stringify(session));
  }
  window.unexpected = [];
  for (const key of ['ethereum', 'solana', 'phantom', 'solflare', 'backpack']) {
    Object.defineProperty(window, key, { get() { unexpected.push(key); } });
  }
  window.addEventListener('eip6963:requestProvider', () => unexpected.push('wallet discovery'));
  window.WebSocket = class { constructor() { unexpected.push('socket'); } };
  window.feed = { ask: '0.55', size: '100', geo: { blocked: true }, checks: 0 };
  const contracts = new Map();
  const date = n => new Date(n).toISOString();
  function market(index, question, topic, tag, minutes = 0) {
    const length = minutes * 60000;
    const start = length ? Math.floor(Date.now() / length) * length : 0;
    const slug = minutes ? `round-${minutes}-${start}` : `event-${index}`;
    const id = `0x${(start + index).toString(16).padStart(64, '0')}`;
    const assets = [`933333333333333333${start + index}1`, `933333333333333333${start + index}2`];
    const names = minutes ? ['Up', 'Down'] : ['Yes', 'No'];
    const row = {
      conditionId: id, question, version: 'v2', slug, outcomes: JSON.stringify(names),
      positionIds: assets, clobTokenIds: '["1","2"]', active: true, closed: false, archived: false,
      restricted: true, acceptingOrders: true, enableOrderBook: true, tradingEligible: true,
      endDate: date(minutes ? start + length : Date.UTC(2027, 0, 1)), outcomePrices: '["0.48","0.52"]',
      tags: [{ id: tag, slug: topic }], volume24hr: 1000000 - index, liquidity: '5321.87',
      feesEnabled: true, feeSchedule: { rate: 0.05, exponent: 1 }, description: 'A test of the official result.',
    };
    if (minutes) {
      row.tags.push({ id: '9', slug: 'up-or-down' });
      row.eventStartTime = date(start);
      row.events = [{ startTime: date(start) }];
    } else if (topic === 'sports') {
      row.events = [{ live: true, ended: false }];
      row.endDate = date(Date.UTC(2025, 0, 1));
    }
    contracts.set(id, row);
    return row;
  }
  const local = window.fetch.bind(window);
  window.fetch = async (input, options) => {
    const url = new URL(input.url ?? input, location.href);
    if (url.origin === location.origin) return local(input, options);
    const { hostname, pathname, searchParams: params } = url;
    const token = params.get('token_id');
    const request = new Request(input, options);
    if (request.method !== 'GET' || request.credentials !== 'omit' || request.referrerPolicy !== 'no-referrer' ||
        request.redirect !== 'error' || request.cache !== 'no-store' || request.headers.has('authorization')) {
      unexpected.push(`${request.method} ${pathname}`);
    }
    if (hostname === 'gamma-api.polymarket.com' && pathname === '/markets') {
      if (feed.limited) return new Response(null, { status: 429 });
      if (params.has('condition_ids')) {
        const original = contracts.get(params.get('condition_ids'));
        if (!original) return Response.json([]);
        if (feed.ended) return Response.json([{ ...original, events: [{ live: true, ended: true }] }]);
        if (feed.newFee) return Response.json([{ ...original, feeSchedule: { rate: 0.01, exponent: 1 } }]);
        return Response.json([original]);
      }
      if (params.has('end_date_max')) {
        const rounds = [market(3, 'Sample Bitcoin direction?', 'crypto', '21', 5)];
        if (feed.one) rounds.push(market(4, 'One-minute Ether direction?', 'crypto', '21', 1));
        return Response.json(rounds);
      }
      const all = [market(1, 'Will it snow in June?', 'weather', '84'), market(2, 'Will the Tigers win?', 'sports', '1')];
      return Response.json(all.filter(row => !params.has('tag_id') || row.tags[0].id === params.get('tag_id')));
    }
    if (hostname === 'polymarket.com' && pathname === '/api/geoblock') {
      feed.checks++;
      return Response.json(feed.geo);
    }
    const marketForToken = [...contracts.values()].find(m => m.positionIds.includes(token));
    if (hostname === 'data-api.polymarket.com' && pathname === '/v2/prices-history' && marketForToken) {
      feed.chart = [token, params.get('interval'), params.get('bucket_seconds')];
      const t = Math.floor(Date.now() / 1000);
      return Response.json({ data: [{ timestamp: t - 60, price: 0.4 }, { timestamp: t, price: 0.5 }] });
    }
    if (hostname === 'clob.polymarket.com') {
      if (pathname === '/time') return new Response(String(Math.floor(Date.now() / 1000)));
      if (pathname === '/book' && marketForToken) {
        if (feed.hold) {
          feed.hold = false;
          await new Promise(resolve => { feed.resume = resolve; });
        }
        return Response.json({
          asset_id: token, market: marketForToken.conditionId, timestamp: String(Date.now() - (feed.stale ? 16000 : 0)),
          asks: feed.ask == null ? [] : [{ price: feed.ask, size: feed.size }], bids: [{ price: '0.45', size: '100' }],
          min_order_size: '5', tick_size: '0.01',
        });
      }
      const row = contracts.get(pathname.slice('/markets/'.length));
      if (pathname.startsWith('/markets/') && row) return Response.json({
        condition_id: row.conditionId, market_slug: row.slug, question: row.question, version: row.version,
        active: true, archived: false, enable_order_book: true, closed: !!feed.closed, accepting_orders: !feed.closed,
        tokens: row.positionIds.map((id, i) => ({
          token_id: id, outcome: JSON.parse(row.outcomes)[i], price: i ? 0.51 : 0.49, winner: !!feed.closed && i === 1,
        })).reverse(),
      });
    }
    unexpected.push(url.href);
    return new Response(null, { status: 503 });
  };
}

async function exercise(browser) {
  const context = await browser.newContext({ serviceWorkers: 'block', hasTouch: true, reducedMotion: 'reduce' });
  const errors = [];
  await context.route('**/*', route => {
    const request = route.request(), url = new URL(request.url());
    if (url.origin === origin && request.method() === 'GET' && !/privysession|walletconnect|\/rift\//i.test(url.pathname)) {
      return route.continue();
    }
    errors.push(`${request.method()} ${url.pathname}`);
    return route.abort();
  });
  const page = await context.newPage();
  page.on('pageerror', error => errors.push(error.message));
  page.setDefaultTimeout(8500);
  await page.clock.install({ time: Date.UTC(2026, 0, 1, 12, 0, 10) });
  await page.addInitScript(venue);
  const button = name => page.getByRole('button', { name, exact: true });
  const dialog = page.getByRole('dialog');
  const chart = page.getByRole('slider', { name: 'Inspect odds' });
  const stored = () => page.evaluate(() => JSON.parse(localStorage.getItem('swapper-predictions-v1')) ?? []);
  const configure = values => page.evaluate(fields => { Object.assign(feed, fields); }, values);
  const escape = async () => {
    await page.keyboard.press('Escape');
    await dialog.waitFor({ state: 'hidden' });
  };
  const openReview = async () => {
    await button('Review paper prediction').click();
    await dialog.getByText('Buy 10 Down shares').waitFor();
    await dialog.getByText('$5.62375', { exact: true }).waitFor();
  };
  const layouts = async () => {
    for (const width of [1280, 768, 320, 375]) {
      await page.setViewportSize({ width, height: 812 });
      await page.emulateMedia({ colorScheme: width > 375 ? 'light' : 'dark' });
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
      assert.ok(overflow <= 1, `Overflow of ${overflow}px at ${width}px`);
    }
  };
  await page.goto(origin + '/predictions');
  const nav = page.getByRole('navigation', { name: 'Main' });
  assert.equal(await nav.getByRole('link', { name: 'Predictions' }).getAttribute('aria-current'), 'page');
  assert.equal(await nav.getByRole('link', { name: 'Activity' }).count(), 0);
  await page.getByRole('heading', { name: 'Trending' }).waitFor();
  await page.getByRole('heading', { name: 'Live now' }).waitFor();
  await page.getByRole('button', { name: /Tigers.*In play/ }).waitFor();
  await page.getByRole('button', { name: /Sample Bitcoin/ }).waitFor();
  assert.equal(await button('1 min').count(), 0, 'A chart bucket is not a contract');
  await page.evaluate(() => document.fonts.ready);
  assert.ok(await button('Weather').evaluate(el => el.getBoundingClientRect().right <= el.parentElement.getBoundingClientRect().right),
    'The desktop category row must not hide its last filter');
  await layouts();
  const search = page.getByRole('searchbox', { name: 'Search' });
  await search.fill('missing');
  await page.getByText(/Nothing matches/).waitFor();
  await button('Show all markets').click();
  await button('Weather').click();
  await page.getByRole('button', { name: /snow in June/ }).waitFor();
  assert.equal(await page.getByRole('button', { name: /Tigers/ }).count(), 0);
  await configure({ limited: true });
  await button('Tech').click();
  await button('Retry').waitFor();
  await configure({ limited: false, one: true });
  await button('Live').click();
  await page.getByRole('button', { name: /Tigers/ }).click();
  await button('Review paper prediction').click();
  await dialog.getByText('Buy 10 Yes shares').waitFor();
  await configure({ ended: true });
  await slide(page, 'buy');
  await page.getByText(/Market terms changed/).waitFor();
  await configure({ ended: false });
  await page.getByRole('button', { name: /Markets$/ }).click();
  await button('1 min').click();
  await page.getByRole('button', { name: /One-minute Ether/ }).waitFor();
  await configure({ one: false });
  await page.clock.fastForward(61000);
  await button('Check 5 min markets').click();
  await configure({ ask: null });
  await page.getByRole('button', { name: /Sample Bitcoin/ }).click();
  await page.getByText(/No sellers for this outcome/).waitFor();
  assert.ok(await button('Review paper prediction').isDisabled());
  assert.equal(await button('Round').getAttribute('aria-pressed'), 'true');
  await page.getByText(/No ask. There is no entry price/).waitFor();
  await configure({ ask: '0.55' });
  await page.getByRole('button', { name: /^Down / }).click();
  await page.getByText(/Book midpoint/).waitFor();
  await page.getByText(/Break-even after fees/).waitFor();
  await page.getByText('Test your probability').click();
  await page.getByRole('slider', { name: /Your chance of Down/ }).press('End');
  await page.getByText(/Expected net P&L at 100%/).waitFor();
  await page.getByText('Test your probability').click();
  await button('1D').click();
  await chart.waitFor();
  await page.getByText('Bid 45c').waitFor();
  await page.getByText('Ask 55c').waitFor();
  await page.getByText(/1D odds as of/).waitFor();
  const [token, interval, seconds] = await page.evaluate(() => feed.chart);
  assert.ok(token.endsWith('32') && interval === '1d' && seconds === '300');
  await chart.press('Home');
  assert.match(await chart.getAttribute('aria-valuetext'), /40%/);
  const shares = page.getByRole('slider', { name: 'shares' });
  await shares.press('End');
  assert.equal(await shares.getAttribute('aria-valuetext'), '100');
  await button('Decrease shares').click();
  await shares.press('Home');
  await shares.press('ArrowRight');
  await layouts();
  const external = page.getByRole('button', { name: /^Open on Polymarket/ });
  const next = dialog.getByRole('link', { name: /^Continue to Polymarket/ });
  assert.equal(await page.evaluate(() => feed.checks), 0);
  assert.equal(await external.count(), 0);
  async function switchTrading(live) {
    await button('Profile').click();
    await page.getByText('Settings', { exact: true }).click();
    await page.getByRole('group', { name: 'Trading mode' }).getByRole('button', { name: live ? 'Live' : 'Paper' }).click();
    if (live) await button('Enable Live trading').click();
    await button('Close Profile').click();
    await button('5 min').click();
    await page.getByRole('button', { name: /Sample Bitcoin/ }).click();
    await page.getByRole('button', { name: /^Down / }).click();
  }
  await switchTrading(true);
  assert.equal(await button('Review paper prediction').count(), 0);
  await external.click();
  await dialog.getByText(/unavailable in your region/).waitFor();
  assert.equal(await next.count(), 0);
  await escape();
  await configure({ geo: {} });
  await external.click();
  await dialog.getByText(/Could not check the market/).waitFor();
  assert.equal(await next.count(), 0);
  await configure({ geo: { blocked: false } });
  await button('Check availability again').click();
  assert.match(await next.getAttribute('href'), /^https:\/\/polymarket\.com\/market\/round-5-\d+$/);
  await escape();
  await switchTrading(false);
  await openReview();
  await slide(page, 'buy', .47);
  assert.ok(await button('Slide to buy').isEnabled());
  await configure({ ask: '0.56' });
  await slide(page, 'buy');
  await page.getByText(/price changed/i).waitFor();
  await configure({ ask: '0.55' });
  await openReview();
  await configure({ newFee: true });
  await slide(page, 'buy');
  await page.getByText(/Market terms changed/).waitFor();
  await configure({ newFee: false });
  await button('Refresh').click();
  await openReview();
  await configure({ size: '8' });
  await button('Confirm without sliding').click();
  await button('Confirm paper buy').click();
  await page.getByRole('alert').getByText(/Not enough shares/).waitFor();
  await configure({ size: '100' });
  await button('Refresh').click();
  await openReview();
  await configure({ hold: true });
  await slide(page, 'buy');
  await page.waitForFunction(() => !!feed.resume);
  await page.evaluate(() => { window.dispatchEvent(new Event('blur')); feed.resume(); });
  await dialog.waitFor({ state: 'hidden' });
  await openReview();
  await page.clock.fastForward(16000);
  assert.ok(await button('Slide to buy').isDisabled());
  await escape();
  assert.deepEqual(await stored(), []);
  await openReview();
  await slide(page, 'buy');
  await button('Paper exit').waitFor();
  const [held] = await stored();
  assert.equal(held.cost, '5623750');
  assert.equal(held.market.assets[held.side], token);
  await page.getByText(/Entry 55c per share.*\$0\.12375 fee/).waitFor();
  await button('Check result').click();
  await page.getByText(/No confirmed winner/).waitFor();
  await context.setOffline(true);
  await page.locator('.offline').waitFor();
  assert.ok(await button('Paper exit').isDisabled());
  await context.setOffline(false);
  await button('Paper exit').click();
  await button('Review paper sale').click();
  await dialog.getByText('$4.37625', { exact: true }).waitFor();
  await slide(page, 'sell');
  await page.getByText(/Sold on paper/).waitFor();
  assert.equal((await stored())[0].returned, '4376250');
  await page.getByRole('button', { name: /Markets$/ }).click();
  await page.getByRole('button', { name: /Sample Bitcoin/ }).click();
  await page.getByRole('button', { name: /^Down / }).click();
  const remaining = await page.evaluate(() => 300000 - (Date.now() % 300000));
  await page.clock.fastForward(remaining - 7000);
  await openReview();
  await page.clock.fastForward(8000);
  assert.ok(await button('Slide to buy').isDisabled(), 'A fresh review cannot survive a round change');
  await escape();
  await page.getByText(/This window has ended/).waitFor();
  await page.getByRole('button', { name: /Markets$/ }).click();
  await page.getByRole('button', { name: /Sample Bitcoin/ }).click();
  await page.getByRole('button', { name: /^Down / }).click();
  await openReview();
  await button('Confirm without sliding').click();
  await button('Confirm paper buy').click();
  await button('Paper exit').waitFor();
  assert.notEqual((await stored())[0].market.id, held.market.id);
  await configure({ closed: true });
  await button('Check result').click();
  await page.getByText(/Returned \$10 /).waitFor();
  assert.equal((await stored())[0].result, 'Won');
  assert.deepEqual(await page.evaluate(() => unexpected), []);
  assert.deepEqual(await page.evaluate(() => ['swapper-orders-v1', 'swapper-perps-paper-v1', 'swapper-radar-v1:paper']
    .map(key => localStorage.getItem(key))), [null, null, null]);
  assert.deepEqual(errors, []);
  await context.close();
}

try {
  for (const engine of [chromium, webkit]) {
    const browser = await engine.launch();
    try {
      await exercise(browser);
      console.log(`${engine.name()}: prediction filters, history, handoff checks, expiry, rollover, buy, sale, result and wallet isolation passed.`);
    } finally { await browser.close(); }
  }
} finally { server.close(); }
