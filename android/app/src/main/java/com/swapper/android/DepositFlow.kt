package com.swapper.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant

internal sealed class DepositStage(val id: String) {
    class Checking(id: String) : DepositStage(id)
    class Ready(val review: DepositReview) : DepositStage(review.item.id)
    class Waiting(id: String) : DepositStage(id)
    class Notice(id: String, val message: String, val warning: Boolean = false) : DepositStage(id)
}

// Only the current, one-use preview can initiate a wallet request. The preview
// is in memory; only OrderBook's payment reservation survives a restart.
internal class DepositFlow(
    private val book: OrderBook,
    val payer: (FeeChain) -> PaymentAccount?,
    private val reads: (FeeChain) -> ChainRead = { it::rpc },
    private val now: () -> Instant = Instant::now
) {
    var stage by mutableStateOf<DepositStage?>(null)
        private set

    private fun latest(id: String) = book.orders.value.singleOrNull { it.id == id }

    fun dismiss(id: String) {
        if (stage?.id == id && stage !is DepositStage.Waiting) stage = null
    }

    suspend fun confirmation(item: TrackedOrder): WalletConfirmation {
        require(latest(item.id) == item)
        return item.checkSubmission(reads(item.from.chain))
    }

    suspend fun check(item: TrackedOrder) {
        if (stage != null && stage !is DepositStage.Notice) return
        val chain = item.from.chain
        val account = payer(chain) ?: return
        val checking = DepositStage.Checking(item.id)
        stage = checking
        try {
            val review = withTimeoutOrNull(45_000) {
                val verified = book.beforePayment(item.id)
                require(verified == item)
                if (payer(chain) != account) throw DepositError("Wallet changed. Choose the sending account again.")
                withContext(Dispatchers.Default) { DepositReview.prepare(verified, account, reads(chain), now) }
            } ?: throw DepositError("Deposit check timed out. Check your connection and retry.")
            if (stage === checking) {
                stage = if (review.valid(payer(chain), now()) && latest(item.id) == item) DepositStage.Ready(review)
                else DepositStage.Notice(item.id, "The order or wallet changed. Check the deposit again.", true)
            }
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            val message = when (e) {
                is QuoteError, is DepositError -> e.message.orEmpty()
                else -> "Couldn't verify the network, balance or simulation. No wallet request was made. Check the sending account and retry."
            }
            if (stage === checking) stage = DepositStage.Notice(item.id, message, true)
        } finally {
            if (stage === checking) stage = null
        }
    }

    suspend fun approve(
        review: DepositReview,
        foreground: () -> Boolean,
        request: suspend (Transfer, () -> Boolean) -> WalletOutcome
    ) {
        if ((stage as? DepositStage.Ready)?.review !== review) return
        val id = review.item.id
        fun valid() = review.valid(payer(review.account.chain), now())
        if (!foreground() || !valid() || latest(id) != review.item) {
            stage = DepositStage.Notice(id, "The preview is no longer current. Check the deposit again.", true)
            return
        }
        val waiting = DepositStage.Waiting(id)
        stage = waiting
        try {
            val result = book.requestWallet(review.item, { foreground() && valid() }) {
                withTimeoutOrNull(90_000) {
                    request(review.transfer) {
                        val saved = latest(id)
                        valid() && saved?.state == PaymentState.WalletPending && saved.order == review.item.order
                    }
                } ?: WalletOutcome.Uncertain
            }
            stage = when (result) {
                is WalletOutcome.Submitted -> DepositStage.Notice(id, "Wallet submitted a transaction. Rift still needs to confirm the deposit.")
                WalletOutcome.Declined -> DepositStage.Notice(id, "Wallet declined the request. Check your wallet history before trying again.")
                WalletOutcome.NotSent -> DepositStage.Notice(id, "No transfer requested. Check the wallet, account and network, then repeat the deposit check.", true)
                WalletOutcome.Uncertain -> unknown(id)
            }
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            stage = if (latest(id)?.state == PaymentState.WalletPending) unknown(id)
                else DepositStage.Notice(id, e.orderMessage(), true)
        } finally {
            if (stage === waiting) stage = unknown(id)
        }
    }

    private fun unknown(id: String) = DepositStage.Notice(id,
        "Wallet request interrupted or timed out. A transaction may have been sent. Check your wallet and don't pay again.", true)
}
