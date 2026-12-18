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

    suspend fun recover(reference: OrderReference): List<TrackedOrder> = lock.withLock {
        check(readable)
        val recovered = api.find(reference).map { result ->
            require(reference.matches(result))
            val old = records.value.firstOrNull { it.id == result.id }
            old?.updated(result) ?: TrackedOrder(result, PaymentState.TrackingOnly)
        }
        if (recovered.isNotEmpty()) save(recovered)
        recovered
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

    suspend fun requestWallet(
        reviewed: TrackedOrder,
        valid: () -> Boolean,
        send: suspend () -> WalletOutcome
    ): WalletOutcome {
        lock.withLock {
            val current = reload(reviewed.id)
            requireOpen(current)
            require(current == reviewed)
            if (!valid()) throw QuoteError("Wallet, account or simulation changed. Review the deposit again.")
            save(listOf(current.copy(state = PaymentState.WalletPending)))
        }
        // Never hold the ledger lock across a trip to a wallet. Rift may see
        // the payment before the wallet returns, or the app may not return at all.
        currentCoroutineContext().ensureActive()
        val result = if (valid() && reviewed.canPay(now())) send() else WalletOutcome.NotSent
        if (result == WalletOutcome.Uncertain) return result
        val transaction = if (result is WalletOutcome.Submitted) {
            OrderReference.forAsset(result.transaction, reviewed.from) ?: return WalletOutcome.Uncertain
        } else null
        lock.withLock {
            val current = existing(reviewed.id)
            check(current.state == PaymentState.WalletPending)
            val state = if (transaction == null) PaymentState.Open else PaymentState.Submitted
            save(listOf(current.copy(state = state, submittedTx = transaction)))
        }
        return result
    }

    companion object {
        @SuppressLint("UseKtx") // The KTX edit helper discards commit's success flag.
        fun onDevice(context: Context): OrderBook {
            val storage = context.getSharedPreferences("swapper.orders.v1", Context.MODE_PRIVATE)
            return OrderBook(Rift, storage.getString("ledger", "[]").orEmpty(), persist = { contents ->
                // apply() can return before the anti-duplicate lock reaches disk.
                storage.edit().putString("ledger", contents).commit()
            })
        }
    }
}
