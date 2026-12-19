package com.swapper.android

import android.os.SystemClock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.IOException
import java.math.RoundingMode
import java.net.URL
import java.time.Instant
import javax.net.ssl.HttpsURLConnection

enum class Asset(val id: String, val network: String, val decimals: Int, val icon: Int, val badge: Int) {
    Ether("ethereum.eth", "Ethereum", 18, R.drawable.tokeneth, R.drawable.networkethereum),
    BaseUSD("base.usdc", "Base", 6, R.drawable.tokenusdc, R.drawable.networkbase),
    Bitcoin("bitcoin.btc", "Bitcoin", 8, R.drawable.tokenbtc, R.drawable.networkbitcoin),
    Sol("solana.sol", "Solana", 9, R.drawable.tokensol, R.drawable.networksolana),
    SolUSD("solana.usdc", "Solana", 6, R.drawable.tokenusdc, R.drawable.networksolana),
    SolTether("solana.usdt", "Solana", 6, R.drawable.tokenusdt, R.drawable.networksolana),
    EthUSD("ethereum.usdc", "Ethereum", 6, R.drawable.tokenusdc, R.drawable.networkethereum),
    EthTether("ethereum.usdt", "Ethereum", 6, R.drawable.tokenusdt, R.drawable.networkethereum),
    BaseEther("base.eth", "Base", 18, R.drawable.tokeneth, R.drawable.networkbase),
    ArbEther("arbitrum.eth", "Arbitrum", 18, R.drawable.tokeneth, R.drawable.networkarbitrumone),
    ArbUSD("arbitrum.usdc", "Arbitrum", 6, R.drawable.tokenusdc, R.drawable.networkarbitrumone),
    Bnb("bsc.bnb", "BNB Chain", 18, R.drawable.tokenbnb, R.drawable.tokenbnb);

    val ticker = id.substringAfter('.').uppercase()
    val presets get() = when (ticker) {
        "BTC" -> listOf("0.001", "0.005", "0.01")
        "SOL" -> listOf("1", "5", "10")
        "USDC", "USDT" -> listOf("50", "100", "500")
        else -> listOf("0.01", "0.05", "0.1")
    }
}

data class SwapPair(val from: Asset, val to: Asset) {
    init { require(from != to) }
    val key get() = "${from.id}/${to.id}"

    companion object {
        fun restore(key: String): SwapPair? {
            val from = Asset.entries.find { it.id == key.substringBefore('/') } ?: return null
            val to = Asset.entries.find { it.id == key.substringAfter('/') } ?: return null
            return if (from != to) SwapPair(from, to) else null
        }
    }
}

data class SwapDraft(val pair: SwapPair, val amount: String)

private val number = Regex("""(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)""")
private val assetName = Regex("""[\w-]+\.[\w.-]+""")

private fun sameAsset(left: String, right: String): Boolean {
    if (!left.equals(right, ignoreCase = true)) return false
    // Registered symbols ignore case, but changing a Base58 mint changes the token.
    return !left.startsWith("solana.", ignoreCase = true) || left.substringAfter('.').length < 32 ||
        left.substringAfter('.') == right.substringAfter('.')
}

internal fun JSONObject.hasNoIntegratorFee() = isNull("integrator_fee_bps") && isNull("integrator_fee_recipient") &&
    isNull("integrator_fee_tx") && isNull("integrator_fee")

fun exactAmount(raw: String, decimals: Int): String? {
    if (raw.length !in 1..100 || !number.matches(raw)) return null
    val value = raw.toBigDecimal()
    if (value.scale() > decimals || value.signum() <= 0) return null
    return value.stripTrailingZeros().toPlainString()
}

// Display only. Review and validation always use the untouched quote output.
fun shortEstimate(value: String): String {
    if (value.substringAfter('.', "").length <= 8) return value
    val shortened = value.toBigDecimal().setScale(8, RoundingMode.DOWN)
    return if (shortened.signum() == 0) "<0.00000001" else "~${shortened.stripTrailingZeros().toPlainString()}"
}

data class Hop(val venue: String, val from: String, val to: String, val output: String)
data class Quote(
    val pair: SwapPair, val amount: String, val output: String, val cost: String,
    val hops: List<Hop>, val expires: Instant, val optimal: Boolean,
    val alternatives: List<RouteEstimate> = emptyList(), val id: String
)

class QuoteError(message: String) : IOException(message)

// All keyless traffic, including status updates and recovery, shares one queue.
internal object Rift : OrderGateway {
    private val queue = Mutex()
    private var nextRequest = 0L

    private suspend fun request(
        path: String, timeout: Int = 15_000, body: (() -> JSONObject)? = null
    ): String = withContext(Dispatchers.IO) {
        queue.withLock {
            delay(nextRequest - SystemClock.elapsedRealtime())
            ensureActive()
            val payload = body?.invoke()
            val connection = URL("https://api.rift.trade/$path").openConnection() as HttpsURLConnection
            try {
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = 8_000
                connection.readTimeout = timeout
                nextRequest = SystemClock.elapsedRealtime() + 1_050
                if (payload != null) {
                    connection.requestMethod = "POST"
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json")
                    val bytes = payload.toString().toByteArray()
                    connection.setFixedLengthStreamingMode(bytes.size)
                    connection.outputStream.use { it.write(bytes) }
                }
                when (val code = connection.responseCode) {
                    200, 201 -> connection.inputStream.bufferedReader().use { it.readText() }
                    400, 422 -> throw QuoteError(if (path == "quote") "No route at this amount. Try a different amount or pair."
                        else "Rift couldn't use these details. Check the addresses, reference and quote.")
                    403 -> throw QuoteError("Rift declined the order after address screening.")
                    404 -> throw QuoteError("No order found. Check the order ID.")
                    409 -> throw QuoteError("This quote is already bound. Check Orders before starting again.")
                    410 -> throw QuoteError("Quote expired. Refresh to see a new estimate.")
                    429 -> {
                        val wait = connection.getHeaderField("Retry-After")?.toLongOrNull()?.coerceIn(1, 300) ?: 3
                        nextRequest = SystemClock.elapsedRealtime() + wait * 1000
                        throw QuoteError("Rift is busy. Try again in $wait seconds.")
                    }
                    503 -> throw QuoteError("Rift is temporarily unavailable. Retry shortly.")
                    else -> throw QuoteError("Rift couldn't complete the request ($code). Please retry.")
                }
            } finally {
                connection.disconnect()
            }
        }
    }

    suspend fun quote(pair: SwapPair, amount: String, optimal: Boolean): Quote {
        require(exactAmount(amount, pair.from.decimals) == amount)
        val response = request("quote", if (optimal) 30_000 else 15_000) {
            JSONObject().put("from", pair.from.id).put("to", pair.to.id)
                .put("amount_in", amount).put("format", "formatted").put("integrator_id", "swapper")
                .put("quote_mode", if (optimal) "optimal" else "fast")
                .apply { if (optimal) put("include_candidates", true) }
        }
        return withContext(Dispatchers.Default) { decode(response, pair, amount, optimal) }
    }

    override suspend fun create(review: OrderReview): RiftOrder {
        val response = request("order") { review.body(Instant.now()) }
        return RiftOrder.decode(JSONObject(response))
    }

    override suspend fun get(id: String): RiftOrder {
        require(id == orderID(id))
        return RiftOrder.decode(JSONObject(request("order/$id"))).also { require(it.id == id) }
    }

    override suspend fun find(reference: OrderReference): List<RiftOrder> {
        if (reference.kind == OrderReference.Kind.Order) return listOf(get(reference.value))
        val data = JSONObject(request("order?deposit_tx=${reference.value}")).getJSONArray("orders")
        return List(data.length()) { RiftOrder.decode(data.getJSONObject(it)) }
    }

    fun decode(body: String, pair: SwapPair, amount: String, optimal: Boolean, now: Instant = Instant.now()): Quote {
        val data = JSONObject(body)
        require(data.getString("format") == "formatted" && data.hasNoIntegratorFee())
        require(data.isNull("quote_mode") || data.get("quote_mode") == (if (optimal) "optimal" else "fast"))
        val id = requireNotNull(orderID(data.get("id") as String))
        require(data.getString("from").equals(pair.from.id, true) && data.getString("to").equals(pair.to.id, true))
        require(exactAmount(data.get("amount_in") as String, pair.from.decimals) == amount)
        val output = requireNotNull(exactAmount(data.get("estimated_amount_out") as String, pair.to.decimals))
        val expiry = Instant.parse(data.getString("expires_at"))
        require(expiry > now)
        val route = data.getJSONArray("route")
        val hops = mutableListOf<Hop>()
        fun JSONObject.text(field: String) = requireNotNull(opt(field) as? String)
        fun JSONObject.quantity(field: String) = text(field).also {
            require(it.length in 1..100 && number.matches(it))
        }.toBigDecimal()
        val estimate = data.quantity("estimated_execution_cost")
        require(route.length() >= 2)
        var asset = pair.from.id
        var input = amount.toBigDecimal()
        for (i in 0 until route.length() - 1) {
            val step = route.getJSONObject(i)
            val target = step.text("to")
            require(step.text("type") == "venue" && step.text("venue").isNotBlank())
            require(sameAsset(step.text("from"), asset) && target.length <= 128 && assetName.matches(target))
            require(step.quantity("amount_in").compareTo(input) == 0)
            val result = step.quantity("amount_out")
            val decimals = Asset.entries.find { sameAsset(it.id, target) }?.decimals
            require(result.signum() > 0 && (decimals == null || result.stripTrailingZeros().scale() <= decimals))
            hops.add(Hop(step.text("venue"), step.text("from"), target, step.text("amount_out")))
            asset = target
            input = result
        }
        val delivery = route.getJSONObject(route.length() - 1)
        val net = output.toBigDecimal()
        require(delivery.text("type") == "delivery" && sameAsset(asset, pair.to.id))
        require(delivery.quantity("amount_in").compareTo(input) == 0 && delivery.quantity("amount_out").compareTo(net) == 0)
        require(delivery.quantity("integrator_fee").signum() == 0 && delivery.quantity("execution_cost").compareTo(estimate) == 0)
        require(input.compareTo(net + estimate) == 0)
        val alternatives = if (optimal) routeEstimates(data.optJSONObject("quote_candidates"), pair, amount) else emptyList()
        return Quote(pair, amount, output, delivery.text("execution_cost"), hops, expiry, optimal, alternatives, id)
    }
}
