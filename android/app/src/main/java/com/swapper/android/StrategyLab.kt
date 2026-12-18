package com.swapper.android

import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.math.BigInteger
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.util.Locale

internal data class LabQuery(
    val asset: Asset = Asset.Sol, val dollars: Int = 500,
    val period: PulsePeriod = PulsePeriod.Month, val paper: Boolean = false
) {
    companion object {
        val sizes = listOf(100, 500, 1000)
        val periods = listOf(PulsePeriod.Week, PulsePeriod.Month, PulsePeriod.Year)
    }
}

// Virtual dollars are cents. Round simulated fractional coins down to 12 places
// and mark the position to the nearest cent. None of these quantities are token units.
private val tradeCost = BigInteger.valueOf(50)
private fun coins(cents: BigInteger, price: BigDecimal) =
    BigDecimal(cents - tradeCost, 2).divide(price, 12, RoundingMode.DOWN)
private fun mark(units: BigDecimal, price: BigDecimal) =
    (units * price).movePointRight(2).setScale(0, RoundingMode.HALF_UP).toBigIntegerExact()

internal fun labMoney(cents: BigInteger): String =
    NumberFormat.getCurrencyInstance(Locale.US).format(BigDecimal(cents, 2))

internal fun labChange(value: BigInteger, start: BigInteger): String {
    val change = value - start
    val pct = BigDecimal(change).movePointRight(2).divide(BigDecimal(start), 2, RoundingMode.HALF_UP)
    val prefix = when (change.signum()) { -1 -> "-"; 1 -> "+"; else -> "" }
    return prefix + (if (pct.signum() == 0 && change.signum() != 0) "<0.01" else pct.abs().toPlainString()) + "%"
}

internal data class LabRun(val curve: List<BigInteger>, val drawdown: String, val entries: List<Int>) {
    val end get() = curve.last()
}

internal class Backtest private constructor(
    val points: List<MarketPoint>, val start: BigInteger, val once: LabRun, val split: LabRun
) {
    val lesson: String get() {
        val gap = once.end - split.end
        if (gap.signum() == 0) return "Both plans finished at the same value after entry costs."
        val winner = if (gap.signum() > 0) "Buying once" else "Splitting the buys"
        return "$winner ended ${labMoney(gap.abs())} ahead. Four buys kept cash on the sidelines longer and cost $1.50 more."
    }

    companion object {
        fun run(query: LabQuery, points: List<MarketPoint>, now: Instant): Backtest? {
            if (query.dollars !in LabQuery.sizes || query.period !in LabQuery.periods ||
                query.asset !in PulseQuery.supported || points.size !in 9..1000) return null
            val first = points.first().time
            val last = points.last().time
            val span = Duration.between(first, last).seconds
            val window = query.period.seconds
            if (last > now || last < now.minusSeconds(window / 20 + 300) || first < now.minusSeconds(window + 300) ||
                span < window * 9 / 10 || points.any { it.value.signum() <= 0 } ||
                points.zipWithNext().any { (a, b) -> Duration.between(a.time, b.time).seconds !in 1..(window / 8) }) return null
            val start = BigInteger.valueOf(query.dollars * 100L)
            fun plan(count: Int): LabRun {
                var cash = start
                var position = BigDecimal.ZERO
                var peak = start
                var worst = start
                var worstPeak = start
                val ticket = start / count.toBigInteger()
                val entries = mutableListOf<Int>()
                // First observed price at or after each scheduled time, not the nearest future low.
                val curve = points.mapIndexed { index, point ->
                    if (entries.size < count && Duration.between(first, point.time).seconds * count >= window * entries.size) {
                        position += coins(ticket, point.value)
                        cash -= ticket
                        entries.add(index)
                    }
                    val value = cash + mark(position, point.value)
                    peak = maxOf(peak, value)
                    if (value * worstPeak < worst * peak) {
                        worst = value
                        worstPeak = peak
                    }
                    value
                }
                return LabRun(curve, labChange(worst, worstPeak), entries)
            }
            return Backtest(points, start, plan(1), plan(4))
        }
    }
}

internal data class PaperFill(val asset: Asset, val dollars: Int?, val price: MarketPoint) {
    fun fresh(now: Instant) = price.time <= now && price.time >= now.minusSeconds(60)
    val label get() = (dollars?.let { "Buy $$it of " } ?: "Sell all ") + asset.ticker
}

// Replay the small device-only ledger on restore; never trust cached balances.
internal class PaperBook private constructor(
    val cash: BigInteger, val positions: Map<Asset, BigDecimal>, val fills: List<PaperFill>
) {
    constructor() : this(start, emptyMap(), emptyList())

    fun value(prices: Map<Asset, MarketPoint>, now: Instant): BigInteger? {
        var total = cash
        for ((asset, amount) in positions) {
            val price = prices[asset] ?: return null
            if (price.time > now || price.time < now.minusSeconds(60) || price.value.signum() <= 0) return null
            total += mark(amount, price.value)
        }
        return total
    }

    fun trade(fill: PaperFill, now: Instant): PaperBook? {
        val (asset, dollars, price) = fill
        if (!fill.fresh(now) || asset !in PulseQuery.supported || price.value.signum() <= 0 ||
            price.value.scale() > 18 || fills.lastOrNull()?.price?.time?.let { it > price.time } == true) return null
        val held = positions[asset] ?: BigDecimal.ZERO
        if (dollars == null) {
            val proceeds = mark(held, price.value) - tradeCost
            if (proceeds.signum() <= 0) return null
            return PaperBook(cash + proceeds, positions - asset, fills + fill)
        }
        if (dollars !in LabQuery.sizes) return null
        val budget = BigInteger.valueOf(dollars * 100L)
        val bought = coins(budget, price.value)
        if (cash < budget || bought.signum() <= 0) return null
        return PaperBook(cash - budget, positions + (asset to held + bought), fills + fill)
    }

    fun encode(): String = JSONArray().apply {
        fills.forEach {
            put(JSONObject().put("id", it.asset.id).put("amount", it.dollars ?: 0)
                .put("price", it.price.value.toPlainString()).put("time", it.price.time.toString()))
        }
    }.toString()

    companion object {
        const val KEY = "swappy.paper.v1"
        val start: BigInteger = BigInteger.valueOf(1_000_000)

        fun restore(raw: String): PaperBook? = runCatching {
            val rows = JSONArray(raw)
            (0 until rows.length()).fold(PaperBook()) { book, i ->
                val row = rows.getJSONObject(i)
                val asset = PulseQuery.supported.single { it.id == row.get("id") }
                val price = requireNotNull(exactAmount(row.get("price") as String, 18)).toBigDecimal()
                val point = MarketPoint(Instant.parse(row.get("time") as String), price)
                val dollars = (row.get("amount") as Int).takeUnless { it == 0 }
                requireNotNull(book.trade(PaperFill(asset, dollars, point), point.time))
            }
        }.getOrNull()
    }
}
