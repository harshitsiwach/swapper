package com.swapper.android

import kotlinx.serialization.json.*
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
    val period: PulsePeriod = PulsePeriod.Month, val paper: Boolean = false, val moving: Boolean = false
) {
    companion object {
        val sizes = listOf(100, 500, 1000)
        val periods = listOf(PulsePeriod.Week, PulsePeriod.Month, PulsePeriod.Year)
    }
}

internal data class TrendRule(val fast: Int = 5, val slow: Int = 20, val allocation: Int = 100) {
    val valid get() = fast in fastOptions && slow in slowOptions && allocation in allocations
    companion object {
        val fastOptions = listOf(2, 5, 10)
        val slowOptions = listOf(12, 20, 50)
        val allocations = listOf(25, 50, 100)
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

internal data class LabRun(
    val curve: List<BigInteger>, val drawdown: String, val entries: List<Int>, val exits: List<Int>, val exposure: String
) {
    val end get() = curve.last()
    val fees get() = labMoney((entries.size + exits.size).toBigInteger() * tradeCost)
}

internal sealed interface Decision {
    data class Buy(val ticket: BigInteger) : Decision
    data object Exit : Decision
    data object Hold : Decision
}

internal fun simulate(
    points: List<MarketPoint>, start: BigInteger, decide: (Int, BigInteger, Boolean, Int) -> Decision
): LabRun {
    var cash = start
    var position = BigDecimal.ZERO
    var peak = start
    var worst = start
    var worstPeak = start
    var invested = 0L
    val entries = mutableListOf<Int>()
    val exits = mutableListOf<Int>()
    val curve = points.mapIndexed { index, point ->
        when (val action = decide(index, cash, position.signum() > 0, entries.size)) {
            is Decision.Buy -> if (action.ticket > tradeCost && action.ticket <= cash) {
                val units = coins(action.ticket, point.value)
                if (units.signum() > 0) {
                    position += units
                    cash -= action.ticket
                    entries.add(index)
                }
            }
            Decision.Exit -> {
                val proceeds = mark(position, point.value)
                if (proceeds > tradeCost) {
                    cash += proceeds - tradeCost
                    position = BigDecimal.ZERO
                    exits.add(index)
                }
            }
            Decision.Hold -> Unit
        }
        if (position.signum() > 0 && index < points.lastIndex)
            invested += Duration.between(point.time, points[index + 1].time).toMillis()
        val value = cash + mark(position, point.value)
        peak = maxOf(peak, value)
        if (value * worstPeak < worst * peak) { worst = value; worstPeak = peak }
        value
    }
    val span = Duration.between(points.first().time, points.last().time).toMillis().toBigInteger()
    val exposure = if (span.signum() == 0) "--" else labChange(span + invested.toBigInteger(), span).removePrefix("+")
    return LabRun(curve, labChange(worst, worstPeak), entries, exits, exposure)
}

internal class TrendSignal(points: List<MarketPoint>, private val rule: TrendRule) {
    private val sums = points.runningFold(BigDecimal.ZERO) { sum, point -> sum + point.value }

    // Prefix i excludes the fill price, including when checking the next pending signal.
    fun above(i: Int): Boolean {
        val fast = (sums[i] - sums[i - rule.fast]) * rule.slow.toBigDecimal()
        val slow = (sums[i] - sums[i - rule.slow]) * rule.fast.toBigDecimal()
        return fast > slow
    }

    fun decide(i: Int, cash: BigInteger, held: Boolean) = when {
        above(i) == held -> Decision.Hold
        held -> Decision.Exit
        else -> Decision.Buy(cash * rule.allocation.toBigInteger() / 100.toBigInteger())
    }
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

    fun trend(rule: TrendRule): LabRun? {
        if (!rule.valid || points.size <= rule.slow) return null
        val signal = TrendSignal(points, rule)
        return simulate(points, start) { i, cash, held, _ ->
            if (i < rule.slow) Decision.Hold else signal.decide(i, cash, held)
        }
    }

    fun trendLesson(run: LabRun): String {
        val gap = once.end - run.end
        val winner = if (gap.signum() > 0) "Buying once" else "The moving average"
        val lead = if (gap.signum() == 0) "Both plans finished even." else "$winner ended ${labMoney(gap.abs())} ahead."
        return "$lead The rule held the coin for ${run.exposure} of the period. Time in cash can miss rebounds."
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
                val ticket = start / count.toBigInteger()
                return simulate(points, start) { i, _, _, buys ->
                    if (buys < count && Duration.between(first, points[i].time).seconds * count >= window * buys)
                        Decision.Buy(ticket) else Decision.Hold
                }
            }
            return Backtest(points, start, plan(1), plan(4))
        }
    }
}

internal data class PaperFill(val asset: Asset, val dollars: Int?, val price: MarketPoint, val marks: Map<Asset, BigDecimal> = emptyMap()) {
    fun fresh(now: Instant) = price.time <= now && price.time >= now.minusSeconds(60)
    val label get() = (dollars?.let { "Buy $$it of " } ?: "Sell all ") + asset.ticker
}

// Replay the small device-only ledger on restore; never trust cached balances.
internal class PaperBook private constructor(
    val cash: BigInteger, val positions: Map<Asset, BigDecimal>, val fills: List<PaperFill>, val equity: List<BigInteger?>
) {
    constructor() : this(start, emptyMap(), emptyList(), emptyList())

    fun value(prices: Map<Asset, MarketPoint>, now: Instant): BigInteger? {
        var total = cash
        for ((asset, amount) in positions) {
            val price = prices[asset] ?: return null
            if (price.time > now || price.time < now.minusSeconds(60) || price.value.signum() <= 0) return null
            total += mark(amount, price.value)
        }
        return total
    }

    fun trade(fill: PaperFill, now: Instant, prices: Map<Asset, MarketPoint> = emptyMap()): PaperBook? {
        val (asset, dollars, price) = fill
        if (!fill.fresh(now) || asset !in PulseQuery.supported || price.value.signum() <= 0 ||
            price.value.scale() > 18 || fills.lastOrNull()?.price?.time?.let { it > price.time } == true) return null
        val held = positions[asset] ?: BigDecimal.ZERO
        fun record(remaining: BigInteger, open: Map<Asset, BigDecimal>): PaperBook {
            // Do not infer values across gaps in older, single-price ledgers.
            val marks = (open.keys - asset).mapNotNull { other ->
                val observed = prices[other]?.takeIf { it.time == price.time }?.value ?: fill.marks[other]
                observed?.takeIf { it.signum() > 0 }?.let { other to it }
            }.toMap()
            val values = open.mapNotNull { (key, units) ->
                (if (key == asset) price.value else marks[key])?.let { mark(units, it) }
            }
            val total = if (open.size == values.size) values.fold(remaining, BigInteger::add) else null
            return PaperBook(remaining, open, fills + fill.copy(marks = marks), equity + total)
        }
        if (dollars == null) {
            val proceeds = mark(held, price.value) - tradeCost
            if (proceeds.signum() <= 0) return null
            return record(cash + proceeds, positions - asset)
        }
        if (dollars !in LabQuery.sizes) return null
        val budget = BigInteger.valueOf(dollars * 100L)
        val bought = coins(budget, price.value)
        if (cash < budget || bought.signum() <= 0) return null
        return record(cash - budget, positions + (asset to held + bought))
    }

    fun encode(): String = JSONArray().apply {
        fills.forEach {
            val marks = JSONObject()
            it.marks.forEach { (asset, price) -> marks.put(asset.id, price.toPlainString()) }
            put(JSONObject().put("id", it.asset.id).put("amount", it.dollars ?: 0).put("marks", marks)
                .put("price", it.price.value.toPlainString()).put("time", it.price.time.toString()))
        }
    }.toString()

    companion object {
        const val KEY = "swappy.paper.v1"
        val start: BigInteger = BigInteger.valueOf(1_000_000)

        // Only an absent preference is a new book. Android's JSONArray parser
        // accepts trailing garbage, which would let a subsequent save erase it.
        fun restore(raw: Any?): PaperBook? = runCatching {
            if (raw == null) return PaperBook()
            require(raw is String)
            fun asset(id: String) = PulseQuery.supported.single { it.id == id }
            fun string(value: JsonElement) = value.jsonPrimitive.also { require(it.isString) }.content
            fun price(value: JsonElement) = requireNotNull(exactAmount(string(value), 18)).toBigDecimal()
            Json.parseToJsonElement(raw).jsonArray.fold(PaperBook()) { book, value ->
                val row = value.jsonObject
                val time = Instant.parse(string(row.getValue("time")))
                require(time > Instant.EPOCH)
                val point = MarketPoint(time, price(row.getValue("price")))
                val dollars = row.getValue("amount").jsonPrimitive.also { require(!it.isString) }.int.takeUnless { it == 0 }
                val observed = row["marks"]?.jsonObject.orEmpty().map { (id, mark) -> asset(id) to price(mark) }.toMap()
                val asset = asset(string(row.getValue("id")))
                requireNotNull(book.trade(PaperFill(asset, dollars, point, observed), point.time))
            }
        }.getOrNull()
    }
}
