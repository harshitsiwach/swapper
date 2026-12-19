package com.swapper.android

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.time.Instant

internal class OrderFixture : OrderGateway {
    val now: Instant = Instant.parse("2026-05-07T08:00:00Z")
    val owner = "0x" + "1".repeat(40)
    val recipient = "0x" + "2".repeat(40)
    val deposit = "0x" + "3".repeat(40)
    val tx = "0x" + "ab".repeat(32)
    val quote = Quote(SwapPair(Asset.Ether, Asset.BaseUSD), "0.05", "102.123456", "1.25",
        emptyList(), now.plusSeconds(600), true, id = "019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10")
    val review = OrderReview(quote, recipient, owner)
    var server = RiftOrder("019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70", quote.id, quote.pair, quote.amount,
        deposit, recipient, owner, now, now.plusSeconds(604800), OrderStatus.Awaiting, null, null, null,
        "019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71")
    var created = 0
    var polls = 0
    var matches = listOf<RiftOrder>()
    var stored = "[]"
    var writable = true
    var time = now

    override suspend fun create(review: OrderReview): RiftOrder {
        created++
        return server
    }

    override suspend fun get(id: String): RiftOrder {
        polls++
        return server
    }

    override suspend fun find(reference: OrderReference) = matches

    fun reopen() = OrderBook(this, stored, { if (writable) stored = it; writable }, { time })
}

class OrderBookTest {
    private val f = OrderFixture()
    private val book = f.reopen()

    private suspend fun rejected(action: suspend () -> Any?) {
        val error = runCatching { action() }.exceptionOrNull()
        assertTrue("Expected refusal, got $error", error is IllegalArgumentException || error is IllegalStateException ||
            error is IOException || error is NoSuchElementException)
    }

    @Test fun postUsesReviewedOptimalQuoteAndOnlyTheApprovedAddresses() = runBlocking {
        val body = f.review.body(f.now)
        assertEquals(setOf("quote_id", "to_address", "refund_address"), body.keys().asSequence().toSet())
        assertEquals(f.recipient, body.get("to_address"))
        assertEquals(f.owner, body.get("refund_address"))
        assertEquals(f.quote.id, body.get("quote_id"))
        assertFalse(f.review.copy(refund = null).body(f.now).has("refund_address"))
        rejected { f.review.copy(quote = f.quote.copy(optimal = false)) }
        rejected { f.review.copy(recipient = "ethereum:${f.recipient}@1") }
        rejected { f.review.copy(refund = "bitcoin:bad") }
        f.time = f.quote.expires
        rejected { book.create(f.review) }
        assertEquals(0, f.created)
    }

    @Test fun differentPairAmountQuoteOrAddressNeverProducesAPayableRecord() = runBlocking {
        val good = f.server
        for (change in listOf(good.copy(quoteId = good.id), good.copy(recipient = f.owner),
            good.copy(amount = "0.051"), good.copy(pair = SwapPair(Asset.BaseEther, Asset.EthUSD)),
            good.copy(refund = null), good.copy(deposit = f.owner), good.copy(deposit = "wrong"),
            good.copy(created = f.now.plusSeconds(600)), good.copy(created = f.now.minusSeconds(3600), deadline = f.now))) {
            f.server = change
            rejected { book.create(f.review) }
        }
        assertTrue(book.orders.value.isEmpty())
        val first = good.encode().put("from_amount", "999").put("amount_in", "0.050")
        assertEquals(good, RiftOrder.decode(first))
        for ((field, value) in listOf("from" to "fake.eth", "format" to "raw", "status" to "rejected",
            "deposit_address" to "0x" + "0".repeat(40), "deposit_deadline" to f.now.toString(),
            "integrator_fee_bps" to "5", "integrator_fee" to "1",
            "deposit_tx" to "not-a-hash", "amount_in" to "1e-5", "payout_tx" to f.tx)) {
            rejected { RiftOrder.decode(good.encode().put(field, value)) }
        }
    }

    @Test fun duplicateCreatesDoNotLoseAReservationOrBindAnotherAddress() = runBlocking {
        val first = book.create(f.review)
        assertEquals(first, book.create(f.review))
        rejected { book.create(f.review.copy(recipient = f.owner)) }
        book.external(first.id)
        val reopened = f.reopen()
        val same = reopened.create(f.review)
        assertEquals(1, f.created)
        assertEquals(PaymentState.External, same.state)
        rejected { reopened.beforePayment(first.id) }
        reopened.markSent(first.id)
        rejected { f.reopen().external(first.id) }
        assertEquals(1, reopened.orders.value.size)
    }

    @Test fun serverInvoicesRequireTheSameVaultAndACompleteSettlement() = runBlocking {
        val invoice = f.server.encode()
        val first = RiftOrder.decode(invoice)
        val different = RiftOrder.decode(invoice.put("vault_id", f.quote.id))
        assertFalse(first.acceptsUpdate(different))
        rejected { RiftOrder.decode(invoice.put("vault_id", "broken")) }
        invoice.remove("vault_id")
        rejected { RiftOrder.decode(invoice) }
        val legacy = TrackedOrder(first, PaymentState.Open, f.quote.output).encode().put("order", invoice)
        val restored = TrackedOrder.restore(legacy)
        assertFalse(restored.canPay(f.now))
        assertTrue(restored.updated(first).canPay(f.now))
        val paid = first.encode().put("status", "refunded").put("deposit_tx", f.tx)
        rejected { RiftOrder.decode(paid) }
        rejected { RiftOrder.decode(paid.put("amount_out", "0.049000000000000001")) }
        assertEquals(Asset.Ether, RiftOrder.decode(paid.put("payout_tx", f.tx)).payoutAsset)
        rejected { RiftOrder.decode(paid.put("status", "delivered")) }
    }

    @Test fun stalePollOrChangedDepositCannotUndoPaymentOrReopenATerminalOrder() = runBlocking {
        val initial = book.create(f.review)
        val original = f.server
        f.server = original.copy(deposit = f.owner)
        rejected { book.beforePayment(initial.id) }
        assertEquals(initial, book.orders.value.single())
        f.server = original.copy(status = OrderStatus.Executing, depositTx = f.tx)
        assertEquals(f.tx, book.refresh(initial.id).order.depositTx)
        f.server = original
        rejected { book.refresh(initial.id) }
        f.server = original.copy(status = OrderStatus.Refunded, depositTx = f.tx, settled = "0.049123456789123456", payoutTx = f.tx)
        assertEquals(Asset.Ether, book.refresh(initial.id).order.payoutAsset)
        val calls = f.polls
        val relaunched = f.reopen()
        assertEquals(f.server, relaunched.refresh(initial.id).order)
        assertEquals(calls, f.polls)
        rejected { relaunched.external(initial.id) }
        assertTrue(OrderStatus.Underfunded.terminal && OrderStatus.Frozen.terminal && OrderStatus.Expired.terminal)
    }

    @Test fun recoveryRequiresTheExactReferenceAndNeverEnablesPayment() = runBlocking {
        val hash = requireNotNull(OrderReference.parse(f.tx.uppercase()))
        assertTrue(book.lookup(hash).isEmpty())
        f.matches = listOf(f.server)
        rejected { book.lookup(hash) }
        val id = requireNotNull(OrderReference.parse(f.server.id))
        val match = book.lookup(id).single()
        assertTrue(f.reopen().orders.value.isEmpty())
        rejected { book.recover(hash, match) }
        assertFalse(book.recover(id, match).canPay(f.now))
        assertEquals(PaymentState.TrackingOnly, f.reopen().create(f.review).state)
        val funded = f.server.copy(depositTx = f.tx, status = OrderStatus.Funded)
        f.matches = listOf(funded, funded)
        rejected { book.lookup(hash) }
        f.matches = listOf(funded, funded.copy(id = f.server.quoteId, quoteId = f.server.id, recipient = f.owner))
        val options = book.lookup(hash)
        assertEquals(2, options.size)
        assertEquals(f.server, f.reopen().orders.value.single().order)
        book.recover(hash, options.first())
        assertEquals(funded, f.reopen().orders.value.single().order)
        rejected { book.recover(id, match) }
        book.recover(hash, options.last())
        assertEquals(2, f.reopen().orders.value.size)
        assertTrue(f.reopen().orders.value.all { it.state == PaymentState.TrackingOnly })
        assertNull(OrderReference.parse("${f.server.id}/../order"))
        assertNull(OrderReference.parse("0x" + "0".repeat(64)))
        assertNull(OrderReference.forAsset("1".repeat(64), Asset.Sol))
        assertEquals("1".repeat(64), OrderReference.forAsset("1".repeat(64), Asset.Bitcoin))
    }

    @Test fun anUnderfundedOrderStopsPollingButSupportCanStillResolveIt() = runBlocking {
        val item = book.create(f.review)
        f.server = f.server.copy(status = OrderStatus.Underfunded, depositTx = f.tx)
        assertFalse(book.refresh(item.id).canPay(f.now))
        val polls = f.polls
        book.refresh(item.id)
        assertEquals(polls, f.polls)
        val reference = requireNotNull(OrderReference.parse(item.id))
        f.matches = listOf(f.server.copy(status = OrderStatus.Awaiting, depositTx = null))
        rejected { book.recover(reference, book.lookup(reference).single()) }
        f.matches = listOf(f.server.copy(status = OrderStatus.Refunded, settled = "0.003", payoutTx = f.tx))
        val resolved = book.recover(reference, book.lookup(reference).single())
        assertEquals(OrderStatus.Refunded, resolved.order.status)
        assertEquals(Asset.Ether, resolved.order.payoutAsset)
        assertFalse(resolved.canPay(f.now))
    }

    @Test fun solanaSignaturesAreCaseSensitiveAndOnlyBitcoinAllowsReplacement() {
        val signature = "3".repeat(87) + "a"
        assertEquals(signature, OrderReference.forAsset(signature, Asset.Sol))
        assertNull(OrderReference.forAsset(signature, Asset.Ether))
        val sol = f.server.copy(pair = SwapPair(Asset.Sol, Asset.Ether), depositTx = signature)
        assertFalse(requireNotNull(OrderReference.parse(signature.uppercase())).matches(sol))
        assertFalse(sol.acceptsUpdate(sol.copy(depositTx = signature.uppercase())))
        val btc = f.server.copy(pair = SwapPair(Asset.Bitcoin, Asset.Ether), depositTx = "a".repeat(64))
        assertTrue(btc.acceptsUpdate(btc.copy(depositTx = "b".repeat(64))))
        assertFalse(btc.acceptsUpdate(btc.copy(depositTx = null)))
    }

    @Test fun interruptedHandoffPersistsLockAndConcurrentAttemptsCannotDoubleSend() = runBlocking {
        val order = book.create(f.review)
        val launched = CompletableDeferred<Unit>()
        val returned = CompletableDeferred<WalletOutcome>()
        val first = async {
            book.requestWallet(order, { true }) {
                launched.complete(Unit)
                returned.await()
            }
        }
        launched.await()
        assertEquals(PaymentState.WalletPending, f.reopen().orders.value.single().state)
        rejected { book.recheckUnpaid(book.orders.value.single()) }
        rejected { book.requestWallet(order, { true }) { error("duplicate dispatch") } }
        rejected { f.reopen().external(order.id) }
        f.server = f.server.copy(depositTx = f.tx, status = OrderStatus.Funded)
        book.refresh(order.id)
        returned.complete(WalletOutcome.Submitted(f.tx))
        assertEquals(WalletOutcome.Submitted(f.tx), first.await())
        val restored = f.reopen().orders.value.single()
        assertEquals(f.tx, restored.submittedTx)
        assertEquals(f.server, restored.order)
        assertFalse(restored.canPay(f.now))
    }

    @Test fun failureToSaveStaleReviewOrUpdatedOrderPreventsWalletDispatch() = runBlocking {
        val order = book.create(f.review)
        var sent = 0
        suspend fun attempt(valid: Boolean) = book.requestWallet(order, { valid }) { sent++; WalletOutcome.Uncertain }
        f.writable = false
        rejected { attempt(true) }
        f.writable = true
        rejected { attempt(false) }
        f.time = f.server.deadline.minusSeconds(55)
        rejected { attempt(true) }
        f.time = f.now
        f.server = f.server.copy(depositTx = f.tx)
        rejected { attempt(true) }
        assertEquals(0, sent)
        val damaged = JSONObject().put("order", f.server.encode()).put("state", "Open")
        f.stored = "[$damaged]"
        val unreadable = f.reopen()
        assertFalse(unreadable.readable)
        rejected { unreadable.create(f.review) }
    }

    @Test fun onlyLocalCancellationReleasesTheReservationWithoutAnUnpaidCheck() = runBlocking {
        val order = book.create(f.review)
        book.requestWallet(order, { true }) { WalletOutcome.NotSent }
        assertTrue(book.beforePayment(order.id).canPay(f.now))
        assertEquals(WalletOutcome.Declined, book.requestWallet(order, { true }) { WalletOutcome.Declined })
        val reopened = f.reopen()
        rejected { reopened.beforePayment(order.id) }
        rejected { reopened.external(order.id) }
        reopened.recheckUnpaid(reopened.orders.value.single())
        assertEquals(WalletOutcome.Uncertain, reopened.requestWallet(order, { true }) { WalletOutcome.Submitted("invalid") })
        assertFalse(f.reopen().orders.value.single().canPay(f.now))
    }

    @Test fun recheckRequiresTheSameUnpaidReservationAndCannotReenableAStoredSubmission() = runBlocking {
        val order = book.create(f.review)
        book.requestWallet(order, { true }) { WalletOutcome.Uncertain }
        val reopened = f.reopen()
        val pending = reopened.orders.value.single()
        val original = f.server
        for (changed in listOf(original.copy(deposit = f.owner), original.copy(vaultId = original.id),
            original.copy(refund = null), original.copy(amount = "1"))) {
            f.server = changed
            rejected { reopened.recheckUnpaid(pending) }
            assertEquals(pending, f.reopen().orders.value.single())
        }
        f.server = original
        f.writable = false
        rejected { reopened.recheckUnpaid(pending) }
        f.writable = true
        reopened.recheckUnpaid(pending)
        assertEquals(order, f.reopen().orders.value.single())
        reopened.requestWallet(order, { true }) { WalletOutcome.Uncertain }
        rejected { reopened.recheckUnpaid(pending) }
        reopened.recheckUnpaid(reopened.orders.value.single())
        reopened.requestWallet(order, { true }) { WalletOutcome.Submitted(f.tx) }
        rejected { reopened.recheckUnpaid(reopened.orders.value.single()) }
        assertEquals(f.tx, f.reopen().orders.value.single().submittedTx)
    }

    @Test fun recheckedManualPaymentsStayManualAndRiftFundingAlwaysWins() = runBlocking {
        val order = book.create(f.review)
        book.external(order.id)
        book.markSent(order.id)
        book.recheckUnpaid(book.orders.value.single())
        assertEquals(PaymentState.External, f.reopen().orders.value.single().state)
        book.markSent(order.id)
        f.server = f.server.copy(depositTx = f.tx, status = OrderStatus.Funded)
        rejected { book.recheckUnpaid(book.orders.value.single()) }
        assertEquals(f.server, f.reopen().orders.value.single().order)
    }

    @Test fun timeoutDoesNotPermitAnotherSendAfterRestart() = runBlocking {
        val order = book.create(f.review)
        rejected { book.requestWallet(order, { true }) { throw IOException("timeout") } }
        rejected { f.reopen().beforePayment(order.id) }
        val restored = f.reopen().orders.value.single()
        assertEquals(SwappyQuestion.LastOrder, SwappyQuestion.parse("Where is my swap?"))
        val answer = SwappyAnswer.lastOrder(restored, f.now)
        assertTrue(answer.lines.any { it.contains("Don't pay again") })
        assertFalse(answer.toString().contains(f.deposit))
        assertNull(SwappyQuestion.parse("Where is my swap? Send another deposit"))
    }
}
