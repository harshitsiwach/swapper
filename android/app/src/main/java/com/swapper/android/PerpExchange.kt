package com.swapper.android

import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.*
import java.util.UUID

internal interface PerpSigner {
    val user: String
    fun current(): Boolean
    suspend fun chain(): String
    suspend fun sign(chain: String, action: HyperAction, valid: () -> Boolean): String
}

internal enum class PerpAction { Open, Close, Isolate }
internal class PerpReview(
    val account: PerpAccount, val market: PerpMarket, val leverage: Int, val quote: PerpQuote?,
    val expires: Long, val chain: String, val previous: String?
)

private const val interrupted = "Submission uncertain. Check the original action before another review. Do not resend."
private const val expired = "Account, market or session changed, or the review expired. Review again."
private const val locked = "Live trading is locked on this build."

// Hyperliquid orderStatus: unknown statuses must not unlock a second order.
private val terminalOrderStatuses = setOf(
    "filled", "canceled", "rejected", "scheduledCancel", "internalCancel", "marginCanceled",
    "vaultWithdrawalCanceled", "openInterestCapCanceled", "selfTradeCanceled", "reduceOnlyCanceled",
    "siblingFilledCanceled", "delistedCanceled", "liquidatedCanceled", "outcomeSettledCanceled",
    "tickRejected", "minTradeNtlRejected", "perpMarginRejected", "reduceOnlyRejected", "badAloPxRejected",
    "iocCancelRejected", "badTriggerPxRejected", "marketOrderNoLiquidityRejected",
    "positionIncreaseAtOpenInterestCapRejected", "positionFlipAtOpenInterestCapRejected",
    "tooAggressiveAtOpenInterestCapRejected", "openInterestIncreaseRejected", "insufficientSpotBalanceRejected",
    "oracleRejected", "perpMaxPositionRejected", "tooManyOpenOrdersRejected"
)

// Persist public matching terms only. A signature or encoded action must never enter this record.
internal data class PerpRecord(
    val user: String, val net: PerpNet, val coin: String, val id: String, val leverage: Int, val expires: Long,
    val price: String, val size: String, val buy: Boolean, val closing: Boolean,
    val pending: Boolean = true, val message: String = interrupted
) {
    val setting get() = size.isEmpty()
    init {
        require(AddressQR.evm(user) && coin in walletPerps && id.matches(Regex("0x[0-9a-f]{32}")) &&
            expires > 0 && leverage in 1..100 && message.length in 1..400)
        if (setting) require(price.isEmpty() && !closing && !buy && leverage <= 3)
        else require(size.perpAmount().signum() > 0 && price.perpAmount().signum() > 0)
    }
    fun encode() = buildJsonObject {
        put("user", user); put("net", net.name); put("coin", coin); put("id", id); put("leverage", leverage)
        put("expires", expires); put("price", price); put("size", size); put("buy", buy); put("closing", closing)
        put("pending", pending); put("message", message)
    }.toString()

    fun receipt(reply: JsonObject): String {
        if (reply.text("status") == "err") {
            require(reply.text("response").isNotBlank())
            return "Hyperliquid rejected this action. Refresh the account before a new review."
        }
        require(reply.text("status") == "ok")
        val response = reply.obj("response")
        if (setting) {
            require(response.text("type") == "default")
            return "Requested ${leverage}x isolated for $coin. Verify before reviewing a separate order."
        }
        require(response.text("type") == "order")
        val item = response.obj("data").array("statuses").single().jsonObject
        require(item.size == 1)
        if ("error" in item) {
            require(item.text("error").isNotBlank())
            return "Rejected or unfilled. Refresh the account before reviewing again."
        }
        val fill = item.obj("filled")
        require("cloid" !in fill || fill.text("cloid") == id)
        val qty = fill.positive("totalSz")
        val average = fill.positive("avgPx")
        val number = fill.long("oid")
        require(number >= 0 && qty <= size.perpAmount() && if (buy) average <= price.perpAmount() else average >= price.perpAmount())
        val title = if (qty < size.perpAmount()) "Partial fill" else "Filled"
        return "$title: ${qty.wire()} $coin at ${average.price()}. Order $number. Check your position."
    }

    companion object {
        fun decode(raw: String, user: String, net: PerpNet): PerpRecord = try {
            val data = perpDocument(raw)
            require(data.text("user") == user && data.text("net") == net.name)
            data.run {
                PerpRecord(user, net, text("coin"), text("id"), int("leverage"), long("expires"), text("price"), text("size"),
                    value("buy").boolean, value("closing").boolean, value("pending").boolean, text("message"))
            }
        } catch (_: Exception) { throw PerpError(invalidHistory) }
    }
}

internal class PerpExchange(
    private val net: PerpNet, private val signer: PerpSigner, private val storage: DeskStorage,
    private val foreground: () -> Boolean,
    private val feed: PerpFeed = Hyperliquid,
    private val released: suspend (PerpNet) -> Boolean = Hyperliquid::released,
    private val send: suspend (PerpNet, JsonObject) -> JsonObject = Hyperliquid::exchange,
    private val now: () -> Long = System::currentTimeMillis,
    private val newId: () -> String = { "0x" + UUID.randomUUID().toString().replace("-", "") }
) {
    private companion object { val dispatch = Mutex() }
    private val user = signer.user
    private val key = "${net.name.lowercase()}-$user-v1"
    private var review: PerpReview? = null

    private fun current() = foreground() && signer.current() && user == signer.user
    private suspend fun checkSession() {
        currentCoroutineContext().ensureActive()
        perpCheck(current(), expired)
    }
    private suspend fun exclusive(work: suspend () -> String): String {
        perpCheck(dispatch.tryLock(), "Another wallet action is in progress.")
        return try { work() } finally { dispatch.unlock() }
    }

    fun invalidate() { review = null }
    suspend fun record() = storage.read(key)?.let { PerpRecord.decode(it, user, net) }
    suspend fun account(coin: String): PerpAccount {
        checkSession()
        perpCheck(released(net), locked)
        checkSession()
        return feed.account(net, user, coin, now).also { checkSession() }
    }
    private suspend fun snapshot(coin: String) = coroutineScope {
        val account = async { feed.account(net, user, coin, now) }
        val market = feed.snapshot(net, coin, now)
        val balance = account.await()
        balance.checkMarket(market, now())
        balance to market
    }

    suspend fun prepare(coin: String, action: PerpAction, input: PerpInput): PerpReview {
        invalidate()
        checkSession()
        perpCheck(released(net), locked)
        val last = storage.read(key)
        if (last != null) perpCheck(!PerpRecord.decode(last, user, net).pending, interrupted)
        val chain = withTimeout(5000) { signer.chain() }
        checkSession()
        val (account, s) = snapshot(coin)
        val ticket = when (action) {
            PerpAction.Isolate -> {
                account.checkEntry(s.row, input.leverage)
                perpCheck(account.setting != PerpSetting("isolated", input.leverage), "Already set. Refresh the account.")
                null
            }
            PerpAction.Open -> s.ticket(input, now(), rate = account.rate)
            PerpAction.Close -> {
                val position = account.position ?: throw PerpError("Position no longer open.")
                s.ticket(PerpInput(position.side, leverage = position.setting.leverage), now(), position.size, account.rate)
            }
        }
        if (ticket != null) account.checkOrder(ticket)
        perpCheck(storage.read(key) == last, invalidHistory)
        checkSession()
        val expires = minOf(s.row.checked, s.depth.time, account.checked, account.time) + depthAge
        return PerpReview(account, s.row, ticket?.leverage ?: input.leverage, ticket, expires, chain, last).also { review = it }
    }

    suspend fun submit(r: PerpReview, sending: () -> Unit = {}): String {
        perpCheck(review === r, expired)
        invalidate()
        return exclusive {
            checkSession()
            perpCheck(released(net), locked)
            perpCheck(storage.read(key) == r.previous, invalidHistory)
            val nonce = now()
            perpCheck(nonce < r.expires && nonce >= r.account.checked, expired)
            val id = newId()
            val q = r.quote
            val coin = r.market.coin
            val action = HyperAction(net, r.market.id, r.leverage, q, id, nonce)
            fun valid() = current() && now() in nonce until (action.expires - 1000)
            checkSession()
            val body = try {
                val signature = withTimeout(42_000) { signer.sign(r.chain, action, ::valid) }
                withContext(Dispatchers.Default) { action.verifiedBody(signature, user) }
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                throw PerpError("Privy declined, expired or could not verify the signature. Nothing was submitted.")
            }
            perpCheck(valid(), expired)
            val (account, s) = snapshot(coin)
            perpCheck(released(net), locked)
            perpCheck(withTimeout(5000) { signer.chain() } == r.chain && account.setting == r.account.setting &&
                s.row.id == r.market.id && s.row.decimals == r.market.decimals && s.row.max == r.market.max &&
                s.row.nextTier == r.market.nextTier, expired)
            account.checkMarket(s, now())
            if (q == null) account.checkEntry(s.row, r.leverage)
            else {
                account.checkOrder(q.reprice(s, now(), action.expires))
                if (q.closing) perpCheck(account.position?.entry == r.account.position?.entry, expired)
            }
            val record = PerpRecord(user, net, coin, id, r.leverage, action.expires, q?.limit?.wire().orEmpty(),
                q?.size?.wire().orEmpty(), q?.buy ?: false, q?.closing ?: false)
            val pending = record.encode()
            checkSession()
            perpCheck(valid(), expired)
            storage.write(key, r.previous, pending)
            // From here even cancellation may mean the process stopped during transport.
            // Never retry; reconciliation reads the original id (or leverage setting).
            try {
                checkSession()
                perpCheck(valid(), expired)
                account.checkMarket(s, now())
                sending()
                val message = record.receipt(send(net, body))
                storage.write(key, pending, record.copy(pending = false, message = message).encode())
                message
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                throw PerpError(interrupted)
            }
        }
    }

    suspend fun reconcile(record: PerpRecord): String = exclusive {
        checkSession()
        val expected = record.encode()
        perpCheck(record.user == user && record.net == net && storage.read(key) == expected, invalidHistory)
        val message = if (record.setting) {
            val account = feed.account(net, user, record.coin, now)
            perpCheck(account.setting == PerpSetting("isolated", record.leverage), "Isolated leverage not yet verified.")
            "Verified ${account.setting.label} on ${record.coin}. No order included."
        } else {
            val reply = feed.info(net, perpRequest("orderStatus") { put("user", user); put("oid", record.id) }).jsonObject
            perpCheck(reply.text("status") == "order", interrupted)
            val state = reply.obj("order")
            val status = state.text("status")
            val order = state.obj("order")
            perpCheck(order.text("cloid") == record.id && order.text("coin") == record.coin &&
                order.text("side") == (if (record.buy) "B" else "A") && order.value("reduceOnly").boolean == record.closing &&
                order.text("tif") == "Ioc" && order.positive("origSz") == record.size.perpAmount() &&
                order.positive("limitPx") == record.price.perpAmount() && status in terminalOrderStatuses, interrupted)
            "${record.coin} order: $status. Check your position for partial fills."
        }
        checkSession()
        storage.write(key, expected, record.copy(pending = false, message = message).encode())
        message
    }
}
