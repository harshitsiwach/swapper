package com.swapper.android

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okio.BufferedSink
import java.io.IOException
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal enum class PerpNet(val host: String) {
    Mainnet("api.hyperliquid.xyz"), Testnet("api.hyperliquid-testnet.xyz")
}

internal class PerpError(message: String) : Exception(message)
internal fun perpCheck(ok: Boolean, message: String = "Incomplete Hyperliquid data. Refresh and try again.") {
    if (!ok) throw PerpError(message)
}
internal fun Throwable.perpMessage() = if (this is PerpError) message!! else "Could not verify prices or account. Refresh and try again."

internal const val depthAge = 15_000L
internal val perpLeverage = listOf(1, 2, 3, 5)
internal val featuredPerps = listOf("BTC", "ETH", "SOL", "HYPE")
internal val perpName = Regex("[A-Za-z0-9]{1,16}")
internal val paperRate = BigDecimal("0.00045")
private val decimalPattern = Regex("-?[0-9]{1,24}(?:\\.[0-9]{1,18})?")
internal fun String.perpAmount(): BigDecimal {
    perpCheck(matches(decimalPattern))
    return toBigDecimal().stripTrailingZeros()
}

internal fun BigDecimal.wire() = stripTrailingZeros().toPlainString()
internal fun BigDecimal.usd() = labMoney(movePointRight(2).setScale(0, RoundingMode.HALF_UP).toBigIntegerExact())
internal fun BigDecimal.price(): String {
    if (signum() <= 0 || this >= 1000.toBigDecimal()) return usd()
    val price = round(MathContext(6, RoundingMode.HALF_UP)).stripTrailingZeros()
    return if (price.scale() <= 2) price.usd() else "$" + price.toPlainString()
}
internal fun BigDecimal.up() = setScale(18, RoundingMode.CEILING).stripTrailingZeros()
internal fun BigDecimal.down() = setScale(18, RoundingMode.DOWN).stripTrailingZeros()
internal fun BigDecimal.ratio(total: BigDecimal) = movePointRight(2).divide(total, 2, RoundingMode.HALF_UP).toPlainString() + "%"
internal fun freshPerp(time: Long, now: Long) = time > now - depthAge && time <= now + 1500
internal fun JsonElement.strictText() = jsonPrimitive.also { require(it.isString) }.content
internal fun JsonObject.text(key: String) = getValue(key).strictText()
internal fun JsonObject.num(key: String) = text(key).perpAmount()
internal fun JsonObject.positive(key: String) = num(key).also { require(it.signum() > 0) }
internal fun JsonObject.array(key: String) = getValue(key).jsonArray
internal fun JsonObject.obj(key: String) = getValue(key).jsonObject
internal fun JsonObject.value(key: String) = getValue(key).jsonPrimitive.also { require(!it.isString) }
internal fun JsonObject.int(key: String) = value(key).int
internal fun JsonObject.long(key: String) = value(key).long

internal fun interface PerpFeed {
    suspend fun info(net: PerpNet, request: JsonObject): JsonElement
}

internal fun perpRequest(type: String, fields: JsonObjectBuilder.() -> Unit = {}) =
    buildJsonObject { put("type", type); fields() }

// Never pass a signed action to an automatically retrying client, redirect or cache.
internal object Hyperliquid : PerpFeed {
    private val client = OkHttpClient.Builder().retryOnConnectionFailure(false)
        .followRedirects(false).followSslRedirects(false).callTimeout(9, TimeUnit.SECONDS).build()

    private suspend fun fetch(url: String, body: JsonObject? = null): JsonElement = suspendCancellableCoroutine { result ->
        val request = Request.Builder().url(url).header("Cache-Control", "no-store")
        if (body != null) request.post(object : RequestBody() {
            private val bytes = body.toString().toByteArray()
            override fun contentType() = "application/json".toMediaType()
            override fun contentLength() = bytes.size.toLong()
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) { sink.write(bytes) }
        })
        val call = client.newCall(request.build())
        result.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = result.resumeWithException(e)
            override fun onResponse(call: Call, response: Response) {
                try {
                    val data = response.use {
                        perpCheck(it.code != 429, "Hyperliquid is busy. Wait a minute before retrying.")
                        val source = it.body.source()
                        perpCheck(it.code == 200 && !source.request(2_000_001))
                        Json.parseToJsonElement(source.readUtf8())
                    }
                    result.resume(data)
                } catch (e: Exception) { result.resumeWithException(e) }
            }
        })
    }

    override suspend fun info(net: PerpNet, request: JsonObject) = fetch("https://${net.host}/info", request)
    suspend fun exchange(net: PerpNet, action: JsonObject) = fetch("https://${net.host}/exchange", action).jsonObject
    suspend fun released(net: PerpNet): Boolean {
        if (net == PerpNet.Testnet) return true
        if (BuildConfig.PERPS_LIVE_HOST.isEmpty()) return false
        val origin = "https://${BuildConfig.PERPS_LIVE_HOST}"
        return fetch("$origin/perps-release").jsonObject["origin"] == JsonPrimitive(origin)
    }
}

internal data class PerpMarket(
    val net: PerpNet, val coin: String, val id: Int, val decimals: Int, val max: Int, val nextTier: BigDecimal?,
    val checked: Long, val mark: BigDecimal, val oracle: BigDecimal, val previous: BigDecimal,
    val funding: BigDecimal, val volume: BigDecimal, val interest: BigDecimal
) {
    // Round inward to the venue tick. Whole-dollar prices are always legal.
    fun limit(buy: Boolean): BigDecimal {
        val cap = mark * (if (buy) BigDecimal("1.005") else BigDecimal("0.995"))
        val places = (5 - cap.precision() + cap.scale()).coerceIn(0, 6 - decimals)
        return cap.setScale(places, if (buy) RoundingMode.DOWN else RoundingMode.UP).stripTrailingZeros()
    }
    val change get() = (mark - previous).ratio(previous)
    val fundingLabel get() = funding.movePointRight(2).wire() + "%"
}

internal fun perpMarkets(net: PerpNet, data: JsonArray, checked: Long): Map<String, PerpMarket> {
    val meta = data[0].jsonObject
    val universe = meta.array("universe")
    val contexts = data[1].jsonArray
    perpCheck(meta.int("collateralToken") == 0 && universe.size == contexts.size && universe.size in 1..2000)
    val tables = meta["marginTables"]?.jsonArray.orEmpty().associate {
        it.jsonArray[0].jsonPrimitive.int to it.jsonArray[1].jsonObject.array("marginTiers")
    }
    val seen = mutableSetOf<String>()
    val markets = mutableMapOf<String, PerpMarket>()
    // Index the unfiltered, network-specific USDC universe, including delisted rows.
    universe.forEachIndexed { id, item ->
        val asset = item.jsonObject
        val coin = asset.text("name")
        if ((asset["isDelisted"] ?: JsonPrimitive(false)) != JsonPrimitive(false) || !perpName.matches(coin)) return@forEachIndexed
        perpCheck(seen.add(coin))
        try {
            val ctx = contexts[id].jsonObject
            val max = asset.int("maxLeverage")
            val decimals = asset.int("szDecimals")
            val table = asset.int("marginTableId")
            val tiers = tables[table]
            if (tiers == null) require(table == max)
            else require(tiers.first().jsonObject.run { int("maxLeverage") == max && num("lowerBound").signum() == 0 })
            require(decimals in 0..6 && max in 1..100 && ctx.positive("midPx").signum() > 0)
            val row = PerpMarket(net, coin, id, decimals, max, tiers?.getOrNull(1)?.jsonObject?.positive("lowerBound"),
                checked, ctx.positive("markPx"), ctx.positive("oraclePx"), ctx.positive("prevDayPx"),
                ctx.num("funding"), ctx.num("dayNtlVlm"), ctx.num("openInterest"))
            if (row.funding.abs() <= BigDecimal.ONE && row.volume.signum() >= 0 && row.interest.signum() >= 0) markets[coin] = row
        } catch (_: Exception) { /* A partial instrument cannot be quoted. */ }
    }
    perpCheck(markets.isNotEmpty())
    return markets
}

internal data class PerpLevel(val price: BigDecimal, val size: BigDecimal)
internal data class PerpDepth(val net: PerpNet, val coin: String, val time: Long, val bids: List<PerpLevel>, val asks: List<PerpLevel>) {
    val bid get() = bids.first().price
    val ask get() = asks.first().price

    fun check(row: PerpMarket, now: Long) {
        perpCheck(row.net == net && row.coin == coin && freshPerp(time, now) && freshPerp(row.checked, now),
            "Prices expired. Refresh the market.")
        perpCheck((row.mark - row.oracle).abs() <= row.oracle * BigDecimal("0.03"), "Mark and oracle differ by more than 3%.")
        perpCheck(bid >= row.mark * BigDecimal("0.995") && ask <= row.mark * BigDecimal("1.005"), "Wait for a tighter spread.")
    }

    companion object {
        fun parse(net: PerpNet, coin: String, data: JsonObject, now: Long): PerpDepth {
            val sides = data.array("levels")
            val time = data.long("time")
            perpCheck(data.text("coin") == coin && freshPerp(time, now) && sides.size == 2, "Stale book. Check your clock and refresh.")
            val (bids, asks) = sides.mapIndexed { i, side ->
                require(side.jsonArray.size in 1..20)
                val levels = side.jsonArray.map { it.jsonObject.run { PerpLevel(positive("px"), positive("sz")) } }
                require(levels.zipWithNext().all { (a, b) -> if (i == 0) a.price > b.price else a.price < b.price })
                levels
            }
            return PerpDepth(net, coin, time, bids, asks).also { perpCheck(it.bid < it.ask) }
        }
    }
}

internal data class PerpSnapshot(val markets: Map<String, PerpMarket>, val depth: PerpDepth) {
    val row get() = markets[depth.coin] ?: throw PerpError("No active ${depth.coin} market. Pick another contract.")
    fun fresh(now: Long) = freshPerp(depth.time, now) && freshPerp(row.checked, now)
}

internal suspend fun PerpFeed.snapshot(net: PerpNet, coin: String, now: () -> Long = System::currentTimeMillis) =
    coroutineScope {
        require(coin.matches(perpName))
        val checked = now()
        val meta = async(Dispatchers.Default) {
            perpMarkets(net, info(net, perpRequest("metaAndAssetCtxs")).jsonArray, checked)
        }
        val book = info(net, perpRequest("l2Book") { put("coin", coin) }).jsonObject
        val snapshot = PerpSnapshot(meta.await(), PerpDepth.parse(net, coin, book, now()))
        ensureActive()
        perpCheck(snapshot.fresh(now()))
        snapshot
    }

internal enum class PerpInterval(val label: String, val step: Long) {
    Minute("1m", 60_000), Quarter("15m", 900_000), Hour("1h", 3_600_000),
    FourHours("4h", 14_400_000), Day("1d", 86_400_000)
}
internal data class PerpCandle(val time: Long, val open: BigDecimal, val high: BigDecimal, val low: BigDecimal, val close: BigDecimal)

internal suspend fun PerpFeed.candles(net: PerpNet, coin: String, interval: PerpInterval, count: Int, end: Long) =
    withContext(Dispatchers.Default) {
        require(coin.matches(perpName) && count in 2..370)
        val start = end - count * interval.step
        val data = info(net, perpRequest("candleSnapshot") {
            putJsonObject("req") {
                put("coin", coin); put("interval", interval.label); put("startTime", start); put("endTime", end)
            }
        }).jsonArray
        require(data.size in 2..count + 2)
        var previous = start - interval.step - 1
        data.map {
            val item = it.jsonObject
            require(item.text("s") == coin && item.text("i") == interval.label && item.num("v").signum() >= 0)
            val bar = item.run { PerpCandle(long("t"), positive("o"), positive("h"), positive("l"), positive("c")) }
            require(bar.time > previous && bar.time <= end && bar.high >= maxOf(bar.open, bar.close) && bar.low <= minOf(bar.open, bar.close))
            previous = bar.time
            bar
        }.also { require(end - it.last().time < interval.step * 2) }
    }

internal enum class PerpSide { Long, Short }
internal data class PerpInput(val side: PerpSide = PerpSide.Long, val margin: String = "100", val leverage: Int = 2)
internal data class PerpQuote(
    val row: PerpMarket, val time: Long, val side: PerpSide, val leverage: Int, val closing: Boolean,
    val size: BigDecimal, val limit: BigDecimal, val rate: BigDecimal, val price: BigDecimal, val notional: BigDecimal
) {
    val buy get() = (side == PerpSide.Long) != closing
    val fee get() = (notional * rate).up()
    val margin get() = notional.divide(leverage.toBigDecimal(), 18, RoundingMode.CEILING).stripTrailingZeros()
    val expires get() = minOf(row.checked, time) + depthAge

    fun reprice(fresh: PerpSnapshot, now: Long, deadline: Long = expires): PerpQuote {
        val next = fresh.row
        fresh.depth.check(next, now)
        perpCheck(now < deadline && row.net == next.net && row.coin == next.coin && row.id == next.id &&
            row.decimals == next.decimals && row.max == next.max && row.nextTier == next.nextTier &&
            fresh.depth.time >= time && (row.mark - next.mark).abs() <= row.mark * BigDecimal("0.005"),
            "Market changed or review expired. Review a new price.")
        val current = next.limit(buy)
        val (price, value) = fresh.depth.sweep(buy, size, if (buy) minOf(limit, current) else maxOf(limit, current))
        return copy(row = next, price = price, notional = value, time = fresh.depth.time)
    }
}

private fun PerpDepth.sweep(buy: Boolean, size: BigDecimal, limit: BigDecimal): Pair<BigDecimal, BigDecimal> {
    var cost = BigDecimal.ZERO
    var left = size
    for (level in if (buy) asks else bids) {
        if (left.signum() == 0 || (if (buy) level.price > limit else level.price < limit)) break
        val filled = minOf(level.size, left)
        cost += filled * level.price
        left -= filled
    }
    perpCheck(left.signum() == 0, "Not enough depth within 0.50% of mark. Try a smaller size.")
    return cost.divide(size, 18, if (buy) RoundingMode.CEILING else RoundingMode.DOWN).stripTrailingZeros() to cost.up()
}

internal fun PerpSnapshot.ticket(input: PerpInput, now: Long, close: BigDecimal? = null, rate: BigDecimal = paperRate): PerpQuote {
    depth.check(row, now)
    val (side, raw, leverage) = input
    perpCheck(leverage in 1..row.max && rate.signum() >= 0 && rate <= BigDecimal("0.01"))
    val buy = (side == PerpSide.Long) != (close != null)
    val limit = row.limit(buy)
    val size = close ?: run {
        perpCheck(leverage in perpLeverage && raw.matches(Regex("[0-9]{1,4}(?:\\.[0-9]{1,2})?")) &&
            raw.toBigDecimal() in BigDecimal.TEN..1000.toBigDecimal(), "Use $10 to $1,000 margin with at most two decimals.")
        val reference = if (buy) limit else maxOf(row.mark, depth.bid)
        val qty = (raw.toBigDecimal() * leverage.toBigDecimal()).divide(reference, row.decimals, RoundingMode.DOWN)
        perpCheck(qty * minOf(limit, row.mark) >= BigDecimal.TEN, "Increase margin to reach $10 after lot rounding.")
        perpCheck(row.nextTier?.let { qty * row.limit(true) < it } != false, "Size reaches a higher margin tier.")
        qty.stripTrailingZeros()
    }
    require(size.signum() > 0 && size.stripTrailingZeros().scale() <= row.decimals && limit.signum() > 0)
    val (price, value) = depth.sweep(buy, size, limit)
    return PerpQuote(row, depth.time, side, leverage, close != null, size, limit, rate, price, value)
}
