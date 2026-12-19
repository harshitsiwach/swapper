package com.swapper.android

import org.json.JSONObject
import java.time.Instant

internal val Asset.chain get() = FeeChain.entries.single { it.token.network == network }

private val uuid = Regex("[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}")
private val hash = Regex("[0-9a-fA-F]{64}")

internal fun orderID(value: String): String? = value.takeIf {
    uuid.matches(it) && it.any { c -> c != '-' && c != '0' }
}?.lowercase()

internal class OrderReference private constructor(val value: String, val kind: Kind) {
    enum class Kind { Order, Evm, Bitcoin, Solana }

    fun matches(order: RiftOrder): Boolean = when (kind) {
        Kind.Order -> order.id == value
        else -> value == order.depositTx && forAsset(value, order.pair.from) == value
    }

    companion object {
        fun parse(raw: String): OrderReference? {
            val text = raw.trim()
            orderID(text)?.let { return OrderReference(it, Kind.Order) }
            if (text.startsWith("0x", ignoreCase = true) && hash.matches(text.drop(2)) && text.drop(2).any { it != '0' })
                return OrderReference(text.lowercase(), Kind.Evm)
            if (hash.matches(text) && text.any { it != '0' }) return OrderReference(text.lowercase(), Kind.Bitcoin)
            if (text.length !in 64..88) return null
            val bytes = AddressQR.base58(text) ?: return null
            if (bytes.size != 64 || bytes.all { it == 0.toByte() }) return null
            return OrderReference(text, Kind.Solana)
        }

        fun forAsset(tx: String, asset: Asset): String? {
            val expected = when (asset.chain) {
                FeeChain.Bitcoin -> Kind.Bitcoin
                FeeChain.Solana -> Kind.Solana
                else -> Kind.Evm
            }
            return parse(tx)?.takeIf { it.kind == expected && tx == tx.trim() }?.value
        }
    }
}

private fun Asset.address(text: String): String {
    require(AddressQR.parse(text, this) == text)
    return when {
        chain.chainId != null -> text.lowercase()
        chain == FeeChain.Bitcoin && text.startsWith("bc1", ignoreCase = true) -> text.lowercase()
        else -> text
    }
}

internal data class OrderReview(val quote: Quote, val recipient: String, val refund: String?) {
    init {
        require(quote.optimal && orderID(quote.id) == quote.id)
        require(exactAmount(quote.amount, quote.pair.from.decimals) == quote.amount)
        require(exactAmount(quote.output, quote.pair.to.decimals) == quote.output)
        quote.pair.to.address(recipient)
        refund?.let { quote.pair.from.address(it) }
    }

    fun body(now: Instant): JSONObject {
        if (quote.expires <= now) throw QuoteError("Quote expired. Review a fresh quote before creating an order.")
        return JSONObject().put("quote_id", quote.id).put("to_address", recipient).apply {
            if (refund != null) put("refund_address", refund)
        }
    }

    fun matches(order: RiftOrder) = order.quoteId == quote.id && order.pair == quote.pair && order.amount == quote.amount &&
        order.recipient == quote.pair.to.address(recipient) && order.refund == refund?.let { quote.pair.from.address(it) } &&
        AddressQR.parse(order.deposit, quote.pair.from) == order.deposit &&
        order.deposit != order.refund && order.deposit != order.recipient
}

internal enum class OrderStatus(val wire: String, val label: String, val guidance: String, val terminal: Boolean = false) {
    Awaiting("awaiting_deposit", "Awaiting deposit", "Send only once, on the source network. The final rate can change."),
    Funded("funded", "Deposit detected", "Rift has seen the deposit. Don't send more."),
    Executing("executing", "Swap in progress", "Rift is executing the route. No further payment is needed."),
    Delivered("delivered", "Delivered", "Check the receiving wallet on the destination network.", true),
    Refunded("refunded", "Refunded", "Check your refund on the original sending network.", true),
    Expired("expired", "Expired", "The deposit window closed. Don't send. If you already paid, contact Rift.", true),
    Frozen("frozen", "On hold", "Rift support needs to review this order. Don't send another deposit.", true),
    Underfunded("underfunded", "Underfunded", "The deposit was too small. Don't top up. Contact Rift about a refund.", true)
}

internal data class RiftOrder(
    val id: String, val quoteId: String, val pair: SwapPair, val amount: String, val deposit: String,
    val recipient: String, val refund: String?, val created: Instant, val deadline: Instant, val status: OrderStatus,
    val depositTx: String?, val payoutTx: String?, val settled: String?, val vaultId: String?
) {
    val payoutAsset get() = if (status == OrderStatus.Refunded) pair.from else pair.to

    fun acceptsUpdate(next: RiftOrder): Boolean {
        if (next.vaultId == null || (vaultId != null && next.vaultId != vaultId)) return false
        if (id != next.id || quoteId != next.quoteId || pair != next.pair || amount != next.amount ||
            deposit != next.deposit || recipient != next.recipient || created != next.created || deadline != next.deadline) return false
        if (refund != next.refund && (refund != null || next.status == OrderStatus.Awaiting)) return false
        // A manual lookup can see a support resolution after automatic polling stopped.
        val resolved = (status == OrderStatus.Underfunded || status == OrderStatus.Frozen) &&
            (next.status == OrderStatus.Refunded || next.status == OrderStatus.Delivered)
        if (status.terminal && status != next.status && !resolved) return false
        if (status != OrderStatus.Awaiting && next.status == OrderStatus.Awaiting) return false
        if (status == OrderStatus.Executing && next.status == OrderStatus.Funded) return false
        // Bitcoin RBF may replace the funding transaction before confirmation.
        if (depositTx != null && (next.depositTx == null || (pair.from != Asset.Bitcoin && next.depositTx != depositTx))) return false
        return (payoutTx == null || payoutTx == next.payoutTx) && (settled == null || settled == next.settled)
    }

    fun encode(): JSONObject = JSONObject().put("format", "formatted").put("id", id).put("quote_id", quoteId).put("vault_id", vaultId)
        .put("from", pair.from.id).put("to", pair.to.id).put("amount_in", amount).put("deposit_address", deposit)
        .put("to_address", recipient).put("refund_address", refund).put("status", status.wire)
        .put("created_at", created.toString()).put("deposit_deadline", deadline.toString())
        .put("deposit_tx", depositTx).put("payout_tx", payoutTx).put("amount_out", settled)

    companion object {
        fun decode(data: JSONObject, stored: Boolean = false): RiftOrder {
            fun text(key: String) = data.get(key) as String
            fun optional(key: String) = if (data.isNull(key)) null else text(key)
            fun token(key: String) = Asset.entries.single { it.id == text(key).lowercase() }
            fun tx(key: String, asset: Asset) = optional(key)?.let { requireNotNull(OrderReference.forAsset(it, asset)) }
            require(text("format") == "formatted" && data.hasNoIntegratorFee())
            val pair = SwapPair(token("from"), token("to"))
            val id = requireNotNull(orderID(text("id")))
            val quoteId = requireNotNull(orderID(text("quote_id")))
            // Older local rows acquire their vault ID on the first matching server refresh.
            val legacy = stored && !data.has("vault_id")
            val vault = if (legacy) null else requireNotNull(orderID(requireNotNull(data.opt("vault_id") as? String)))
            val amount = requireNotNull(exactAmount(text("amount_in"), pair.from.decimals))
            val deposit = pair.from.address(text("deposit_address"))
            val recipient = pair.to.address(text("to_address"))
            val refund = optional("refund_address")?.let { pair.from.address(it) }
            require(deposit != recipient && deposit != refund)
            val created = Instant.parse(text("created_at"))
            val deadline = Instant.parse(text("deposit_deadline"))
            require(deadline > created)
            val status = OrderStatus.entries.single { it.wire == text("status") }
            val payout = if (status == OrderStatus.Refunded) pair.from else pair.to
            val out = optional("amount_out")?.let { if (it == "0") it else requireNotNull(exactAmount(it, payout.decimals)) }
            val payoutTx = tx("payout_tx", payout)
            if (status == OrderStatus.Delivered || status == OrderStatus.Refunded) {
                require(legacy || (out != null && payoutTx != null))
            } else require(out == null && payoutTx == null)
            return RiftOrder(id, quoteId, pair, amount, deposit, recipient, refund, created, deadline, status,
                tx("deposit_tx", pair.from), payoutTx, out, vault)
        }
    }
}

// A recovered ID never confers permission to pay. A wallet may broadcast even if
// Android kills the app before its callback, so pending is a durable lock too.
internal enum class PaymentState { Open, TrackingOnly, External, WalletPending, Submitted }

internal data class TrackedOrder(
    val order: RiftOrder, val state: PaymentState, val estimate: String? = null, val submittedTx: String? = null
) {
    val id get() = order.id
    val from get() = order.pair.from
    val to get() = order.pair.to

    fun awaiting(now: Instant) = order.status == OrderStatus.Awaiting && order.depositTx == null &&
        order.deadline > now.plusSeconds(60) && order.created <= now.plusSeconds(60)

    fun canPay(now: Instant) = awaiting(now) && order.vaultId != null && state == PaymentState.Open && submittedTx == null && estimate != null

    fun canRecheck(now: Instant) = (state == PaymentState.WalletPending || state == PaymentState.Submitted) &&
        submittedTx == null && estimate != null && order.vaultId != null && awaiting(now)

    fun progress(now: Instant): Pair<String, String> = when {
        order.status != OrderStatus.Awaiting -> order.status.label to order.status.guidance
        order.depositTx != null -> "Payment detected" to "Rift has seen a transaction. Wait for confirmation and don't send again."
        state == PaymentState.WalletPending -> "Check your wallet" to
            "A wallet request may have gone through. Check activity and pending approvals. Don't pay again, even after a timeout."
        state == PaymentState.Submitted -> "Waiting for Rift" to
            "The deposit hasn't been confirmed by Rift. Check wallet activity. Don't send another payment."
        !awaiting(now) -> "Deposit window closed" to
            "There isn't enough time to deposit safely. Don't send. If you've already paid, contact Rift."
        state == PaymentState.TrackingOnly -> "Tracking only" to
            "No deposit detected yet. Check your original wallet history. Never send twice."
        state == PaymentState.External -> "Manual payment" to
            "Check your sending wallet first. If you've already paid, wait for Rift to see the transaction."
        else -> order.status.label to order.status.guidance
    }

    fun updated(next: RiftOrder): TrackedOrder {
        if (!order.acceptsUpdate(next)) throw QuoteError("Order details changed. Do not send funds. Contact Rift support.")
        return copy(order = next)
    }

    fun encode(): JSONObject = JSONObject().put("order", order.encode()).put("state", state.name)
        .put("estimate", estimate).put("submitted", submittedTx)

    companion object {
        fun restore(data: JSONObject): TrackedOrder {
            val order = RiftOrder.decode(data.getJSONObject("order"), stored = true)
            val state = PaymentState.valueOf(data.get("state") as String)
            val estimate = if (data.isNull("estimate")) null
                else requireNotNull(exactAmount(data.get("estimate") as String, order.pair.to.decimals))
            require((state == PaymentState.TrackingOnly) == (estimate == null))
            val tx = if (data.isNull("submitted")) null
                else requireNotNull(OrderReference.forAsset(data.get("submitted") as String, order.pair.from))
            require(tx == null || state == PaymentState.Submitted)
            return TrackedOrder(order, state, estimate, tx)
        }
    }
}

internal interface OrderGateway {
    suspend fun create(review: OrderReview): RiftOrder
    suspend fun get(id: String): RiftOrder
    suspend fun find(reference: OrderReference): List<RiftOrder>
}

internal sealed interface WalletOutcome {
    data class Submitted(val transaction: String) : WalletOutcome
    data object Declined : WalletOutcome
    data object NotSent : WalletOutcome
    data object Uncertain : WalletOutcome
}
