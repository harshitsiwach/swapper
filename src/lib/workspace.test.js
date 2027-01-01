import assert from 'node:assert/strict';
import test from 'node:test';
import { addressFromCode } from './addresses.js';
import { alertList, checkAlerts, targetRule, watchlist } from './alerts.js';
import { getAssetById, searchAssets } from './assets.js';
import { scale } from './market.js';
import { realizedDay } from './perps/account.js';
import { mainnetSnapshot, paperSnapshot, portfolioSnapshot } from './portfolio.js';
import { contacts, favoriteIds, savedPairs } from './shortcuts.js';
import { interpret } from './swappy.js';

const address = '0x' + '2'.repeat(40);
const bitcoin = '1BoatSLRHtKNngkdXEeobR76b53LETtpyT';
const solana = '1'.repeat(31) + '2';
const now = Date.UTC(2026, 0, 12, 10);

test('address-only QR codes match their network and never copy payment instructions', () => {
  assert.equal(addressFromCode('base', `ethereum:pay-${address}@8453`), address);
  assert.equal(addressFromCode('ethereum', `ethereum:${address}`), address);
  assert.equal(addressFromCode('base', address), address);
  assert.equal(addressFromCode('bitcoin', `bitcoin:${bitcoin}`), bitcoin);
  assert.equal(addressFromCode('solana', `solana:${solana}`), solana);
  for (const raw of [`ethereum:${address}`, `ethereum:${address}@1`, `ethereum:${address}@8453?value=1`,
    `ethereum:${address}@8453/transfer`, `https://example.com/${address}`, getAssetById('base.usdc').address]) {
    assert.equal(addressFromCode('base', raw), null);
  }
  assert.equal(addressFromCode('bitcoin', `bitcoin:${bitcoin}?amount=4`), null);
  assert.equal(addressFromCode('solana', `solana:${getAssetById('solana.usdc').address}`), null);
});

test('contacts, favorite tokens, market watchlist and pair shortcuts save only their own fields', () => {
  const contact = { name: 'Main', chain: 'base', address };
  assert.deepEqual(contacts([{ ...contact, amount: '2' }, { ...contact, chain: 'ethereum' }]),
    [contact, { ...contact, chain: 'ethereum' }]);
  assert.throws(() => contacts([contact, { ...contact, name: 'main', address: '0x' + '1'.repeat(40) }]));
  assert.throws(() => contacts([{ ...contact, chain: 'solana' }]));
  assert.throws(() => contacts([{ ...contact, address: getAssetById('base.usdc').address }]));
  const pair = { from: 'ethereum.eth', to: 'base.usdc' };
  assert.deepEqual(savedPairs([{ ...pair, amount: '1', address, quote: 'stale' }]), [pair]);
  assert.throws(() => savedPairs([pair, { ...pair, from: 'ETHEREUM.ETH' }]));
  assert.throws(() => savedPairs([{ ...pair, to: 'base.unknown' }]));
  assert.deepEqual(favoriteIds(['base.eth', 'ethereum.eth', 'BASE.ETH']), ['base.eth', 'ethereum.eth']);
  assert.throws(() => watchlist(['BTC', 'BTC']));
  assert.throws(() => watchlist([]));
  assert.deepEqual(searchAssets('SOL USDC').map(a => a.id), ['solana.usdc']);
  assert.deepEqual(searchAssets(getAssetById('solana.usdc').address.toLowerCase()), []);
});

test('price alerts compare unrounded cross rates and never trigger on missing, stale or pre-save prices', () => {
  const rule = { kind: 'price', symbol: 'SOL', currency: 'ETH', direction: 'above', target: '0.333333333333333334', created: now };
  const sample = { checked: now, values: { SOL: scale, ETH: 3n * scale } };
  const [saved] = alertList([{ ...rule, prompt: 'private' }]);
  assert.equal(saved.prompt, undefined);
  assert.equal(checkAlerts([saved], { prices: sample }, now)[0].hit, null);
  const met = { ...saved, direction: 'below' };
  for (const prices of [null, { ...sample, values: { SOL: scale } }, { ...sample, checked: now - 1 },
    { ...sample, checked: now + 1 }]) assert.equal(checkAlerts([met], { prices }, now)[0].hit, null);
  assert.equal(checkAlerts([met], { prices: sample }, now + 90001)[0].hit, null);
  const [hit] = checkAlerts([met], { prices: sample }, now);
  assert.equal(hit.hit, now);
  assert.equal(checkAlerts([hit], { prices: { ...sample, checked: now + 2 } }, now + 2)[0].hit, now);
  assert.throws(() => alertList([rule, rule]));
  assert.throws(() => targetRule({ ...rule, currency: 'SOL' }));
});

test('gas thresholds are inclusive, in network units, and only Solana accepts zero', () => {
  const gas = { kind: 'gas', chain: 'base', direction: 'below', target: '0.000000001', created: now };
  const zero = { ...gas, chain: 'solana', target: '0' };
  const rules = alertList([gas, zero]);
  const sampled = { base: { checked: now, value: 1000000000n }, solana: { checked: now, value: 0n } };
  assert.deepEqual(checkAlerts(rules, sampled, now).map(a => a.hit), [now, now]);
  for (const patch of [{ direction: 'above' }, { target: '0' }, { target: '0.0000000001' },
    { chain: 'bitcoin', target: '1.5' }, { chain: 'hyperliquid' }]) {
    assert.throws(() => targetRule({ ...gas, ...patch }));
  }
});

test('paper equity reconciles with fees, funding and open P&L without freshening a stale or testnet mark', () => {
  const now = 1800000000000;
  const p = { coin: 'BTC', entry: '100', margin: '100', funding: '-0.05', fees: '0.10', size: '2', side: 'short' };
  const book = { cash: '9899.90', positions: [p] };
  const row = { checked: now, mark: 95n * scale, network: 'mainnet' };
  const marks = new Map([[p.coin, row]]);
  const view = paperSnapshot(book, marks, now);
  assert.equal(view.realized, -15n);
  assert.equal(view.unrealized, 1000n);
  assert.equal(view.total, 1000000n + view.realized + view.unrealized);
  assert.equal(paperSnapshot(book, marks, now + 15000).total, null);
  assert.equal(paperSnapshot(book, marks, now - 1).total, null);
  row.network = 'testnet';
  assert.equal(paperSnapshot(book, marks, now).unrealized, null);
  assert.equal(paperSnapshot(book, marks, now).positions[0].cents, null);
});

test('live performance nets actual cash flows, rejects incomplete history and never displays test funds', () => {
  const time = 1800000000000;
  const fill = { time, coin: 'ETH', closedPnl: '12', feeToken: 'USDC', fee: '0.75' };
  const funding = [{ time, delta: { coin: 'BTC', type: 'funding', usdc: '-0.5' } }];
  const realized = realizedDay([fill], funding, time);
  const account = { time, checked: time, network: 'mainnet', positions: [{ pnl: -scale }], equity: 60n * scale, realized };
  assert.deepEqual(mainnetSnapshot(account, time), { equity: 6000n, realized: 1075n, unrealized: -100n });
  assert.equal(mainnetSnapshot({ ...account, network: 'testnet' }, time), null);
  assert.equal(mainnetSnapshot(account, time + 15000), null);
  assert.equal(realizedDay(Array(500).fill(fill), [], time), null);
  assert.equal(realizedDay([{ ...fill, coin: '@123' }], [], time), null);
  assert.equal(realizedDay([fill], funding, time - 1), null);
});

test('portfolio totals use exact units, round only the total and do not value incomplete holdings at zero', () => {
  const holding = (id, amount) => ({ asset: getAssetById(id), amount });
  const rates = { checked: now, values: { ETH: 2000n * scale, SOL: 100n * scale } };
  const rows = [holding('ethereum.eth', '0.000002'), holding('solana.sol', '0.00004'), holding('ethereum.weth', '0')];
  const result = portfolioSnapshot(rows, rates, now);
  assert.equal(result.total, 1n);
  assert.deepEqual(result.rows.map(r => r.cents), [0n, 0n, 0n]);
  assert.equal(portfolioSnapshot(rows, rates, now + 90000).total, null);
  for (const extra of [holding('ethereum.weth', '1'), holding('solana.sol', null), holding('solana.sol', '1.0000000001')]) {
    assert.equal(portfolioSnapshot([...rows, extra], rates, now).total, null);
  }
  const day = { checked: now, rows: [{ symbol: 'ETH', first: { value: 1900n * scale } }] };
  const compared = portfolioSnapshot([holding('solana.sol', '1'), holding('base.eth', '0.25')], rates, now, day);
  assert.deepEqual(compared.breakdown, [{ chain: 'base', cents: 50000n }, { chain: 'solana', cents: 10000n }]);
  assert.deepEqual(compared.rows.map(row => row.effect), [null, 2500n]);
  assert.deepEqual(portfolioSnapshot([holding('base.eth', null)], rates, now, day).breakdown, []);
});

test('wallet questions and alert requests navigate to a preview and never become a swap', () => {
  assert.deepEqual(interpret('How much Ethereum do I own?'), { page: 'portfolio', symbol: 'ETH' });
  assert.deepEqual(interpret('Show my stablecoins'), { page: 'portfolio', scope: 'stable' });
  assert.deepEqual(interpret('Largest network'), { page: 'portfolio', scope: 'networks' });
  assert.deepEqual(interpret('Alert me when ETH falls below $2,000'),
    { page: 'alerts', symbol: 'ETH', direction: 'below', target: '2000' });
  assert.deepEqual(interpret('Base gas below 1 gwei'), { page: 'alerts', chain: 'base', target: '1' });
  assert.throws(() => interpret('Alert me below $10'));
  assert.throws(() => interpret('Alert me when BTC falls below $10 and buy SOL'));
});
