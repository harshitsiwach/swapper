import assert from 'node:assert/strict';
import test from 'node:test';
import { compareRoutes, priceDifference } from './comparison.js';
import { scale } from './market.js';
import { matchesQuote, matchesReview, matchesOrder, paymentBlock, quotedRoute, recoveryReference, recoveredOrders, validOrder } from './orders.js';
import { openOrderHistory } from './store.js';
import { createOrder, createQuote } from './rift.js';

const now = Date.UTC(2026, 0, 12, 10);
const swap = { from: 'ethereum.eth', to: 'base.usdc', amount_in: '0.050000000000000001' };
const bridge = { ...swap, type: 'venue', venue: 'across', to: 'base.eth', amount_out: '0.0499' };
const trade = { type: 'venue', venue: 'kyberswap', from: 'base.eth', to: swap.to, amount_in: '0.04990', amount_out: '101.03' };
const delivery = { type: 'delivery', amount_in: '101.03', execution_cost: '0.03', integrator_fee: '0', amount_out: '101' };
const quote = {
  ...swap, id: '019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10', format: 'formatted', quote_mode: 'optimal',
  expires_at: new Date(now + 600000).toISOString(), estimated_amount_out: '101', estimated_execution_cost: '0.030',
  route: [bridge, trade, delivery],
};
const addresses = { to_address: '0x' + '1'.repeat(40), refund_address: '0x' + '2'.repeat(40) };
const order = {
  ...swap, ...addresses, format: 'formatted', id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70', quote_id: quote.id,
  vault_id: '019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71',
  deposit_address: '0x' + '3'.repeat(40), status: 'awaiting_deposit', created_at: new Date(now).toISOString(),
  deposit_deadline: new Date(now + 604800000).toISOString(),
};
const saved = {
  orderId: order.id, quoteId: quote.id, fromId: swap.from, toId: swap.to, amountIn: swap.amount_in,
  createdAt: now, format: 'formatted', vaultId: order.vault_id,
  toAddress: addresses.to_address, refundAddress: addresses.refund_address, depositAddress: order.deposit_address,
  depositDeadline: order.deposit_deadline, status: order.status,
};

test('quote binding uses exact amounts, format, asset direction and the actual expiration instant', () => {
  assert.ok(matchesQuote(quote, { ...swap, amount_in: '00.0500000000000000010' }, now));
  assert.ok(matchesQuote({ ...quote, route: [bridge, trade, { ...delivery, integrator_fee: '0.00' }] }, swap, now));
  assert.equal(matchesQuote(quote, swap, Date.parse(quote.expires_at)), false);
  for (const patch of [{ amount_in: '0.05' }, { format: 'raw' }, { from: swap.to }, { to: 'ethereum.usdc' },
    { id: '' }, { estimated_amount_out: 'NaN' }, { estimated_execution_cost: '-1' }, { expires_at: 'not a time' },
    { expires_at: '2026-02-31T09:00:00Z' }, { route: [{ type: 'delivery' }, { type: 'delivery' }] },
    { route: [{ type: 'delivery', execution_cost: '-1' }] }, { route: [{ type: 'delivery', integrator_fee: '1' }] }]) {
    assert.equal(matchesQuote({ ...quote, ...patch }, swap, now), false);
  }
});

test('a route must carry the exact input across every hop and reconcile delivery with the net quote', () => {
  for (const route of [
    [delivery], [bridge, trade, { type: 'delivery' }],
    [{ ...bridge, amount_in: '0.05' }, trade, delivery],
    [bridge, { ...trade, from: 'ethereum.eth' }, delivery],
    [bridge, { ...trade, to: 'base.usdt' }, delivery],
    [bridge, { ...trade, amount_in: '0.04991' }, delivery],
    [bridge, trade, { ...delivery, amount_out: '100' }],
    [bridge, trade, { ...delivery, execution_cost: '0.02' }],
    [bridge, trade, { ...delivery, integrator_fee: '0.001' }],
    [bridge, { ...trade, amount_out: '101.030001' }, { ...delivery, amount_in: '101.030001' }],
  ]) assert.equal(matchesQuote({ ...quote, route }, swap, now), false, JSON.stringify(route));
});

test('an explicit fast response cannot be relabelled as the requested optimal quote', async t => {
  t.mock.method(Date, 'now', () => now);
  t.mock.method(globalThis, 'fetch', async () => Response.json({ ...quote, quote_mode: 'fast' }));
  await assert.rejects(createQuote({ ...swap, quote_mode: 'optimal' }), { status: 502 });
});

test('costed routes are ranked independently of order authority, raw venue answers and failed attempts', async t => {
  t.mock.method(Date, 'now', () => now);
  // Live nested quotes inherit the response format and can share the parent's ID.
  const alternative = { ...quote, route: [{ ...bridge, venue: 'other' }, trade, delivery] };
  delete alternative.format;
  const direct = {
    ...alternative, id: order.id, estimated_amount_out: '101.000001', estimated_execution_cost: '0.029999',
    expires_at: new Date(now + 30000).toISOString(),
    route: [{ ...bridge, venue: 'direct', to: swap.to, amount_out: '101.03' },
      { ...delivery, amount_out: '101.000001', execution_cost: '0.029999' }],
  };
  const item = q => ({ status: 'quoted', best: false, quote: q });
  const audit = {
    single_hop: { candidates: [item(direct), { ...item(direct), status: 'failed' }, { status: 'timed_out' }] },
    multi_hop: { routes: [item(quote), item(alternative), item(alternative), null, item({}), { status: 'quoted' },
      ...[{ format: 'raw' }, { to: 'base.eth' }, { from: 'base.eth' }, { amount_in: '0.05' }, { estimated_amount_out: '999' },
        { expires_at: new Date(now).toISOString() }, { integrator_fee_bps: 2 }].map(patch =>
        item({ ...alternative, route: [{ ...bridge, venue: 'ignore' }, trade, delivery], ...patch }))] },
  };
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    assert.equal(url, '/rift/quote');
    assert.equal(JSON.parse(init.body).include_candidates, true);
    return Response.json({ ...quote, quote_candidates: audit });
  });
  const result = await createQuote({ ...swap, quote_mode: 'optimal' });
  assert.equal(result.id, quote.id);
  assert.equal(result.estimated_amount_out, '101');
  assert.equal(result.quote_candidates, undefined);
  const { rows, gap } = compareRoutes(result, now);
  assert.deepEqual(rows.map(r => [r.venues.join('/'), r.selected]), [['direct', false], ['across/kyberswap', true], ['other/kyberswap', false]]);
  assert.deepEqual(rows[2].via, ['base.eth']);
  assert.equal(gap, '0.000001');
  assert.ok(rows.every(row => !('id' in row) && !('quote' in row)));
  await assert.rejects(createOrder(rows[0], quote.id, addresses), { status: 400 });
  assert.equal(compareRoutes(result, now + 30000).gap, '0');
  assert.deepEqual(compareRoutes(result, Date.parse(quote.expires_at)).rows, []);
});

test('price comparison uses the net route output and only fresh, recognized reference prices', () => {
  const rates = { checked: now, values: { ETH: 2000n * scale, USDC: scale } };
  assert.equal(priceDifference(quote, rates, now), '+1.00%');
  assert.equal(priceDifference({ ...quote, estimated_amount_out: '100' }, rates, now), '-<0.01%');
  assert.equal(priceDifference({ ...quote, to: 'base.unknown' }, rates, now), null);
  assert.equal(priceDifference(quote, { checked: now, values: {} }, now), null);
  assert.equal(priceDifference(quote, rates, now - 1), null);
  assert.equal(priceDifference(quote, rates, now + 90000), null);
  const expiry = Date.parse(quote.expires_at);
  assert.equal(priceDifference(quote, { ...rates, checked: expiry }, expiry), null);
});

test('only the reviewed optimal ID can dispatch, even when a quote expires in the shared queue', async t => {
  let clock = now;
  t.mock.method(Date, 'now', () => clock);
  const requests = [];
  t.mock.method(globalThis, 'fetch', async (url, init) => {
    requests.push([url, JSON.parse(init.body)]);
    return Response.json(order, { status: 201 });
  });
  await assert.rejects(createOrder({ ...quote, quote_mode: 'fast' }, quote.id, addresses));
  await assert.rejects(createOrder(quote, 'different-id', addresses));
  const created = createOrder(quote, quote.id, addresses);
  await created;
  const expired = createOrder(quote, quote.id, addresses);
  clock = Date.parse(quote.expires_at);
  await assert.rejects(expired, { status: 410 });
  assert.deepEqual(requests, [['/rift/order', { quote_id: quote.id, ...addresses }]]);
});

test('the response must match the review and later checks cannot silently change deposit details', () => {
  assert.ok(matchesReview(order, quote, addresses, now));
  assert.equal(matchesReview(order, quote, addresses, Date.parse(order.deposit_deadline)), false);
  assert.equal(matchesReview(order, quote, addresses, now - 120000), false);
  assert.ok(matchesOrder(saved, { ...order, status: 'funded' }));
  for (const patch of [{ quote_id: order.id }, { amount_in: '0.05' }, { from: 'base.eth' },
    { to_address: addresses.refund_address }, { refund_address: null }, { deposit_address: addresses.to_address },
    { deposit_address: 'not an address' }, { deposit_deadline: null }, { status: 'other' },
    { payout_tx: '0x' + 'a'.repeat(64) }, { created_at: order.deposit_deadline }]) {
    assert.equal(matchesReview({ ...order, ...patch }, quote, addresses, now), false);
    assert.equal(matchesOrder(saved, { ...order, ...patch }), false);
  }
  assert.equal(matchesOrder(saved, { ...order, deposit_address: '0x' + '4'.repeat(40) }), false);
  assert.equal(matchesOrder(saved, { ...order, vault_id: order.id }), false);
  assert.equal(matchesOrder(saved, { ...order, created_at: new Date(now + 1000).toISOString() }), false);
  assert.equal(matchesOrder({ ...saved, depositTx: '0x' + 'a'.repeat(64) }, order), false);
  assert.equal(matchesOrder({ ...saved, status: 'funded' }, order), false);
});

test('recovered, paid, closed or nearly expired orders never offer another payment', () => {
  assert.equal(paymentBlock(saved, now), null);
  for (const patch of [{ trackingOnly: true }, { depositTx: 'pending' }, { status: 'executing' },
    { status: 'funded' }, { status: 'underfunded' }, { depositDeadline: 'invalid' }, { checkFailed: true },
    { refundAddress: 'invalid' }, { payoutTx: '0x' + 'b'.repeat(64) }, { amountOut: '1' }, { depositAddress: saved.toAddress }]) {
    assert.ok(paymentBlock({ ...saved, ...patch }, now));
  }
  assert.ok(paymentBlock(saved, Date.parse(order.deposit_deadline) - 1000));
  assert.equal(paymentBlock(saved, Date.parse(quote.expires_at)), null, 'The deposit deadline applies after order creation');
});

test('an unreadable ledger or a duplicate local, Rift or quote ID never becomes an empty history', () => {
  const first = { ...saved, localId: 'first', trackingOnly: false, estimatedOut: '101' };
  const second = { ...first, localId: 'second', orderId: saved.vaultId, quoteId: saved.orderId };
  const bad = [{ ...second, localId: first.localId }, { ...second, orderId: first.orderId.toUpperCase() },
    { ...second, quoteId: first.quoteId.toUpperCase() }, { ...second, fromId: {} }, { ...second, amountOut: '3' },
    { ...second, submittedTx: 'unknown' }, { ...second, trackingOnly: 0 }, null];
  for (const raw of ['', '{', '{}', 'null', ...bad.map(row => JSON.stringify([first, row]))]) {
    assert.equal(openOrderHistory({ getItem: () => raw, setItem: () => assert.fail('Replaced the ledger') }), null);
  }
  const history = openOrderHistory({ getItem: () => JSON.stringify([first, second]) });
  assert.equal(history.orders.length, 2);
  assert.ok(history.orders.every(row => row.checkFailed && paymentBlock(row, now)));
});

test('the selected quote path survives restart but never grants permission to pay', () => {
  const route = quotedRoute(quote.route, swap.from, swap.to);
  assert.deepEqual(route, [
    { type: 'venue', venue: 'across', from: swap.from, to: 'base.eth' },
    { type: 'venue', venue: 'kyberswap', from: 'base.eth', to: swap.to },
    { type: 'delivery' },
  ]);
  const entry = { ...saved, localId: 'new', estimatedOut: '101', trackingOnly: false, quotedRoute: route };
  const reopen = patch => openOrderHistory({ getItem: () => JSON.stringify([{ ...entry, ...patch }]) }).orders[0];
  assert.deepEqual(reopen({}).quotedRoute, route);
  assert.ok(paymentBlock(reopen({}), now));
  assert.equal(reopen({ trackingOnly: true }).quotedRoute, null);
  for (const invalid of [false, [null, delivery], [bridge, delivery], [bridge, { ...trade, from: 'base.usdc' }, delivery]]) {
    const restored = reopen({ quotedRoute: invalid });
    assert.equal(restored.orderId, order.id);
    assert.equal(restored.quotedRoute, null);
    assert.ok(paymentBlock(restored, now));
  }
});

test('history preserves old trackers and refuses failed writes or a newer snapshot from another tab', () => {
  const legacy = { ...saved, localId: 'first', format: undefined, vaultId: undefined, estimatedOut: null };
  let data = JSON.stringify([legacy]);
  const storage = { getItem: () => data, setItem: (_, next) => { data = next; } };
  const book = openOrderHistory(storage);
  assert.equal(book.orders[0].trackingOnly, true);
  assert.ok(book.save(book.orders));
  assert.equal(openOrderHistory(storage).orders[0].trackingOnly, true);
  data = 'not the previously checked snapshot';
  assert.equal(book.save([]), false);
  assert.equal(data, 'not the previously checked snapshot');
  const blocked = openOrderHistory({ getItem: () => null, setItem: () => { throw new Error('full'); } });
  assert.equal(blocked.save([legacy]), false);
});

test('refund precision and payout references belong to the sending network, never the destination', () => {
  const btc = '1BoatSLRHtKNngkdXEeobR76b53LETtpyT';
  const refund = { ...order, to: 'bitcoin.btc', to_address: btc, status: 'refunded',
    amount_out: '0.049000000000000001', payout_tx: '0x' + 'a'.repeat(64) };
  assert.ok(validOrder(refund));
  assert.ok(!validOrder({ ...refund, payout_tx: null }));
  assert.ok(!validOrder({ ...refund, amount_out: null }));
  assert.ok(!validOrder({ ...refund, payout_tx: 'a'.repeat(64) }));
  assert.ok(!validOrder({ ...refund, status: 'delivered', payout_tx: 'a'.repeat(64) }));
  assert.ok(!validOrder({ ...refund, amount_out: '0.0000000000000000001' }));
  assert.ok(!validOrder({ ...order, integrator_fee: '1' }));
  assert.ok(!validOrder({ ...order, from: 'ethereum.usdc' }));
});

test('recovery verifies the submitted reference and keeps unrelated lookups out of the order list', () => {
  const evm = '0x' + 'a'.repeat(64);
  const reference = recoveryReference(evm.toUpperCase());
  const funded = { ...order, status: 'funded', deposit_tx: evm };
  assert.deepEqual(recoveredOrders(reference, []), []);
  assert.deepEqual(recoveredOrders(reference, [funded]), [funded]);
  assert.deepEqual(recoveredOrders(recoveryReference(order.id.toUpperCase()), [order]), [order]);
  assert.throws(() => recoveredOrders(recoveryReference(quote.id), [order]));
  assert.throws(() => recoveredOrders(reference, [order]));
  assert.throws(() => recoveredOrders(reference, [{ ...funded, from: 'bitcoin.btc' }]));
  assert.throws(() => recoveredOrders(reference, [funded, funded]));
  assert.equal(recoveryReference('b'.repeat(64)).value, 'b'.repeat(64));
  assert.equal(recoveryReference('1'.repeat(63) + 'Z').value, '1'.repeat(63) + 'Z');
  for (const bad of ['test', '0x' + '0'.repeat(64), '0'.repeat(64), '1'.repeat(88), order.id + '/order']) {
    assert.equal(recoveryReference(bad), null);
  }
});
