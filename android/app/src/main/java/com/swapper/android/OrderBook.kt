package com.swapper.android

import android.annotation.SuppressLint
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.IOException
import java.time.Instant

internal fun Exception.orderMessage(): String = when (this) {
    is QuoteError -> message.orEmpty()
    is IOException -> "Couldn't reach Rift. Check your connection before you retry."
    else -> "Couldn't verify these order details. Don't send funds. Check the reference or contact Rift."
}

internal class OrderBook(
    private val api: OrderGateway,
    stored: String,
    private val persist: (String) -> Boolean,
    private val now: () -> Instant = Instant::now
) {
    private val lock = Mutex()
    private val inFlight = mutableSetOf<String>()
    private val restored = runCatching {
        val rows = JSONArray(stored)
        val loaded = List(rows.length()) { TrackedOrder.restore(rows.getJSONObject(it)) }
        require(loaded.distinctBy { it.id }.size == loaded.size && loaded.distinctBy { it.order.quoteId }.size == loaded.size)
        loaded
    }
    val readable = restored.isSuccess
    private val records = MutableStateFlow(restored.getOrDefault(emptyList()))
    val orders = records.asStateFlow()

    private fun existing(id: String): TrackedOrder = records.value.single { it.id == id }

    private suspend fun save(updates: List<TrackedOrder>) {
        val changes = updates.associateBy { it.id }
        val merged = (records.value.associateBy { it.id } + changes).values.sortedByDescending { it.order.created }
        require(changes.size == updates.size && merged.distinctBy { it.order.quoteId }.size == merged.size)
        if (merged == records.value) return
        // Commit and publish together, even if a wallet switch stops the activity.
        withContext(NonCancellable) {
            val saved = withContext(Dispatchers.IO) {
                val json = JSONArray().apply { merged.forEach { put(it.encode()) } }
                persist(json.toString())
            }
            if (!saved) throw QuoteError("Couldn't save order ${updates.first().id}. Don't send funds. Free up space and check Orders.")
            records.value = merged
        }
    }

    suspend fun create(review: OrderReview): TrackedOrder = lock.withLock {
        check(readable)
        val local = records.value.firstOrNull { it.order.quoteId == review.quote.id }
        if (local != null) {
            if (!review.matches(local.order)) throw QuoteError("This quote is already bound. Check Orders.")
            return@withLock local
        }
        review.body(now())
        val order = api.create(review)
        val received = now()
        if (!review.matches(order) || records.value.any { it.id == order.id } ||
            order.created > received.plusSeconds(60) || order.deadline <= order.created ||
            (order.status == OrderStatus.Awaiting && order.deadline <= received)) {
            throw QuoteError("Rift returned different order details. Don't deposit. Contact support with ID ${order.id}.")
        }
        val record = TrackedOrder(order, PaymentState.Open, review.quote.output)
        save(listOf(record))
        record
    }

    // One transaction can fund several orders, including someone else's.
    suspend fun lookup(reference: OrderReference): List<RiftOrder> {
        check(readable)
        val matches = api.find(reference)
        require(matches.all(reference::matches) && matches.distinctBy { it.id }.size == matches.size &&
            matches.distinctBy { it.quoteId }.size == matches.size)
        return matches
    }

    suspend fun recover(reference: OrderReference, selected: RiftOrder): TrackedOrder = lock.withLock {
        check(readable)
        require(reference.matches(selected))
        // A poll or payment reservation may have changed the record during review.
        val current = records.value.firstOrNull { it.id == selected.id }
        val item = current?.updated(selected) ?: TrackedOrder(selected, PaymentState.TrackingOnly)
        save(listOf(item))
        item
    }

    private suspend fun reload(id: String): TrackedOrder {
        val current = existing(id)
        if (current.order.status.terminal) return current
        val updated = current.updated(api.get(id))
        if (updated != current) save(listOf(updated))
        return updated
    }

    suspend fun refresh(id: String) = lock.withLock { reload(id) }

    private fun requireOpen(record: TrackedOrder) {
        if (!record.canPay(now())) throw QuoteError("This order is no longer open for a deposit. Check its status.")
    }

    suspend fun beforePayment(id: String) = lock.withLock { reload(id).also(::requireOpen) }

    suspend fun external(id: String): TrackedOrder = lock.withLock {
        val current = reload(id)
        if (current.state == PaymentState.External && current.awaiting(now())) return@withLock current
        requireOpen(current)
        val external = current.copy(state = PaymentState.External)
        save(listOf(external))
        external
    }

    suspend fun markSent(id: String) = lock.withLock {
        val current = existing(id)
        require(current.state == PaymentState.External)
        save(listOf(current.copy(state = PaymentState.Submitted)))
    }

    // Called only after the user has checked wallet history and outstanding approvals.
    suspend fun recheckUnpaid(pending: TrackedOrder) = lock.withLock {
        val id = pending.id
        // A later attempt on the same invoice may have an identical-looking pending state.
        require(id !in inFlight && existing(id) === pending && pending.canRecheck(now()))
        val fresh = reload(id)
        if (fresh != pending || !fresh.canRecheck(now())) throw QuoteError("The order changed. Don't pay again.")
        val state = if (pending.state == PaymentState.WalletPending) PaymentState.Open else PaymentState.External
        save(listOf(fresh.copy(state = state)))
    }

    suspend fun requestWallet(
        reviewed: TrackedOrder,
        valid: () -> Boolean,
        send: suspend () -> WalletOutcome
    ): WalletOutcome {
        lock.withLock {
            val current = reload(reviewed.id)
            requireOpen(current)
            require(current == reviewed && current.id !in inFlight)
            if (!valid()) throw QuoteError("Wallet, account or simulation changed. Review the deposit again.")
            save(listOf(current.copy(state = PaymentState.WalletPending)))
            inFlight.add(current.id)
        }
        // Never hold the ledger lock across a trip to a wallet. Rift may see
        // the payment before the wallet returns, or the app may not return at all.
        try {
            currentCoroutineContext().ensureActive()
            val result = if (valid() && reviewed.canPay(now())) send() else WalletOutcome.NotSent
            val transaction = when (result) {
                WalletOutcome.Declined, WalletOutcome.Uncertain -> return result
                WalletOutcome.NotSent -> null
                is WalletOutcome.Submitted ->
                    OrderReference.forAsset(result.transaction, reviewed.from) ?: return WalletOutcome.Uncertain
            }
            lock.withLock {
                val current = existing(reviewed.id)
                check(current.state == PaymentState.WalletPending)
                val state = if (transaction == null) PaymentState.Open else PaymentState.Submitted
                save(listOf(current.copy(state = state, submittedTx = transaction)))
            }
            return result
        } finally {
            withContext(NonCancellable) { lock.withLock { inFlight.remove(reviewed.id) } }
        }
    }

    companion object {
        @SuppressLint("UseKtx") // The KTX edit helper discards commit's success flag.
        fun onDevice(context: Context): OrderBook {
            val storage = context.getSharedPreferences("swapper.orders.v1", Context.MODE_PRIVATE)
            val stored = storage.all.getOrDefault("ledger", "[]") as? String
            return OrderBook(Rift, stored.orEmpty(), persist = { contents ->
                // apply() can return before the anti-duplicate lock reaches disk.
                storage.edit().putString("ledger", contents).commit() && storage.getString("ledger", null) == contents
            })
        }
    }
}
