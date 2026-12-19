package com.swapper.android

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap

// Coinbase's USD endpoint returns units of token per dollar. Keep that direction
// for alerts; the reciprocal is a display-only reference, not a trade amount.
internal data class MarketRates(val checked: Instant, val rates: Map<String, BigDecimal>) {
    fun fresh(now: Instant) = checked <= now && checked >= now.minusSeconds(90)

    fun point(asset: Asset, now: Instant): MarketPoint? {
        if (!fresh(now)) return null
        val rate = rates[asset.ticker]?.takeIf { it.signum() > 0 } ?: return null
        val price = BigDecimal.ONE.divide(rate, 18, RoundingMode.HALF_UP)
        return if (price.signum() > 0) MarketPoint(checked, price) else null
    }

    companion object {
        const val endpoint = "https://api.coinbase.com/v2/exchange-rates?currency=USD"

        fun parse(data: JSONObject, started: Instant): MarketRates {
            val values = data.getJSONObject("rates")
            require(data.opt("currency") == "USD" && exactAmount(values.opt("USD") as? String ?: "", 18) == "1")
            val rates = PulseQuery.supported.mapNotNull { asset ->
                exactAmount(values.opt(asset.ticker) as? String ?: "", 18)?.let { asset.ticker to it.toBigDecimal() }
            }.toMap()
            return MarketRates(started, rates)
        }

        suspend fun fetch(): MarketRates {
            val started = Instant.now()
            return parse(readPublicJson(endpoint).getJSONObject("data"), started)
        }
    }
}

internal object PriceHistory {
    data class Entry(val checked: Instant, val points: List<MarketPoint>)
    private val cache = ConcurrentHashMap<Pair<Asset, PulsePeriod>, Entry>()

    fun endpoint(asset: Asset, period: PulsePeriod) =
        "https://api.coinbase.com/v2/prices/${asset.ticker}-USD/historic?period=${period.name.lowercase()}"

    suspend fun series(asset: Asset, period: PulsePeriod): Entry = withContext(Dispatchers.Default) {
        require(asset in PulseQuery.supported)
        val now = Instant.now()
        val key = asset to period
        cache[key]?.let { if (it.checked <= now && it.checked > now.minusSeconds(300)) return@withContext it }
        val data = readPublicJson(endpoint(asset, period)).getJSONObject("data")
        ensureActive()
        Entry(now, parse(data, asset, period, now)).also { cache[key] = it }
    }

    fun parse(data: JSONObject, asset: Asset, period: PulsePeriod, now: Instant): List<MarketPoint> {
        require(data.opt("base") == asset.ticker && data.opt("currency") == "USD")
        val prices = data.getJSONArray("prices")
        require(prices.length() in 2..1_000)
        val values = sortedMapOf<Instant, BigDecimal>()
        for (index in 0 until prices.length()) {
            val row = prices.getJSONObject(index)
            val time = Instant.ofEpochSecond((row.get("time") as String).toLong())
            val value = requireNotNull(exactAmount(row.get("price") as String, 18)).toBigDecimal()
            require(time <= now && (values[time] == null || values[time] == value))
            if (time >= now.minusSeconds(period.seconds)) values[time] = value
        }
        require(values.size >= 2 && values.lastKey() >= now.minusSeconds(period.seconds / 20) &&
            values.lastKey() >= values.firstKey().plusSeconds(period.seconds * 9 / 10))
        return values.map { MarketPoint(it.key, it.value) }
    }
}
