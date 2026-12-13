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
    val alternatives: List<RouteEstimate> = emptyList()
)

class QuoteError(message: String) : IOException(message)

// One queue for all quotes, including optimal reviews and retries. A cancelled
// request may finish reading on IO, but it can never publish a result.
object Rift {
    private val queue = Mutex()
    private var nextRequest = 0L

    suspend fun quote(pair: SwapPair, amount: String, optimal: Boolean): Quote = withContext(Dispatchers.IO) {
        require(exactAmount(amount, pair.from.decimals) == amount)
        queue.withLock {
            delay(nextRequest - SystemClock.elapsedRealtime())
            ensureActive()
            val request = JSONObject().put("from", pair.from.id).put("to", pair.to.id)
                .put("amount_in", amount).put("format", "formatted").put("integrator_id", "swapper")
                .put("quote_mode", if (optimal) "optimal" else "fast")
            if (optimal) request.put("include_candidates", true)
            val connection = URL("https://api.rift.trade/quote").openConnection() as HttpsURLConnection
            try {
                connection.requestMethod = "POST"
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 8_000
                connection.readTimeout = if (optimal) 30_000 else 15_000
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                nextRequest = SystemClock.elapsedRealtime() + 1_050
                connection.outputStream.use { it.write(request.toString().toByteArray()) }
                when (val code = connection.responseCode) {
                    200 -> decode(connection.inputStream.bufferedReader().use { it.readText() }, pair, amount, optimal)
                    400, 422 -> throw QuoteError("No route at this amount. Try a different amount or pair.")
                    410 -> throw QuoteError("Quote expired. Refresh to see a new estimate.")
                    429 -> throw QuoteError("Rift is rate-limiting quotes. Try again shortly.")
                    else -> throw QuoteError("Rift couldn't quote this pair ($code). Please retry.")
                }
            } finally {
                connection.disconnect()
            }
        }
    }

    fun decode(body: String, pair: SwapPair, amount: String, optimal: Boolean, now: Instant = Instant.now()): Quote {
        val data = JSONObject(body)
        require(data.getString("format") == "formatted" && data.getString("id").isNotBlank())
        require(data.getString("from").equals(pair.from.id, true) && data.getString("to").equals(pair.to.id, true))
        require(exactAmount(data.getString("amount_in"), pair.from.decimals) == amount)
        val output = requireNotNull(exactAmount(data.getString("estimated_amount_out"), pair.to.decimals))
        val expiry = Instant.parse(data.getString("expires_at"))
        require(expiry > now)
        val route = data.getJSONArray("route")
        val hops = mutableListOf<Hop>()
        var cost = data.getString("estimated_execution_cost")
        for (i in 0 until route.length()) {
            val step = route.getJSONObject(i)
            when (step.getString("type")) {
                "venue" -> hops.add(Hop(step.getString("venue"), step.getString("from"),
                    step.getString("to"), step.getString("amount_out")))
                "delivery" -> cost = step.optString("execution_cost", cost)
            }
        }
        require(cost.length in 1..100 && number.matches(cost))
        val alternatives = if (optimal) routeEstimates(data.optJSONObject("quote_candidates"), pair, amount) else emptyList()
        return Quote(pair, amount, output, cost, hops, expiry, optimal, alternatives)
    }
}
