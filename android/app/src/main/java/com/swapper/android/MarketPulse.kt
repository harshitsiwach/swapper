package com.swapper.android

import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.util.Locale

internal enum class PulsePeriod(val label: String, val seconds: Long) {
    Day("1D", 86_400), Week("1W", 7 * 86_400), Month("1M", 30 * 86_400), Year("1Y", 365 * 86_400)
}

internal enum class PulseLens(val label: String, val explanation: String) {
    Move("Change", "Change compares the first and last prices. It doesn't include trading costs."),
    Range("Range", "The gap between the highest and lowest samples, as a share of the starting price."),
    Dip("Biggest dip", "The largest drop from a peak to a later sample. A recovery can hide this in the final change.")
}

internal data class PulseQuery(
    val assets: List<Asset> = supported,
    val period: PulsePeriod = PulsePeriod.Day,
    val lens: PulseLens = PulseLens.Move
) {
    val single get() = assets.singleOrNull()
    val title get() = if (assets.size > 2) "Market pulse" else assets.joinToString(" vs ") { it.ticker }
    val example get() = single?.let {
        if (it == Asset.EthUSD) "Swap 1 SOL on Solana to USDC on Ethereum"
        else "Swap 100 USDC on Base to ${it.ticker} on ${it.network}"
    }

    companion object {
        val supported = listOf(Asset.Bitcoin, Asset.Ether, Asset.Sol, Asset.Bnb, Asset.EthUSD, Asset.EthTether)
        private val aliases = mapOf("bitcoin" to "BTC", "ether" to "ETH", "ethereum" to "ETH",
            "solana" to "SOL", "tether" to "USDT")
        fun asset(name: String) = supported.firstOrNull { it.ticker == (aliases[name.lowercase()] ?: name.uppercase()) }
    }
}

internal data class MarketPoint(val time: Instant, val value: BigDecimal) {
    val price: String get() {
        if (value < BigDecimal("0.00000001")) return "<$0.00000001"
        return NumberFormat.getCurrencyInstance(Locale.US).apply {
            maximumFractionDigits = if (value >= BigDecimal.TEN) 2 else 8
            roundingMode = RoundingMode.HALF_UP
        }.format(value)
    }
}

// Rank by exact fractions, never by rounded percentage labels.
private class PulseRatio(val n: BigDecimal, val d: BigDecimal) : Comparable<PulseRatio> {
    override fun compareTo(other: PulseRatio) = (n * other.d).compareTo(other.n * d)
    fun percent(signed: Boolean = false): String {
        val sign = when {
            n.signum() < 0 -> "-"
            signed && n.signum() > 0 -> "+"
            else -> ""
        }
        val value = n.abs().movePointRight(2).divide(d, 2, RoundingMode.HALF_UP)
        return sign + (if (value.signum() == 0 && n.signum() != 0) "<0.01" else value.toPlainString()) + "%"
    }
}

internal class PulseReading private constructor(val asset: Asset, val points: List<MarketPoint>) {
    val first = points.first()
    val last = points.last()
    val low = points.minBy { it.value }
    val high = points.maxBy { it.value }
    private val dip: PulseRatio

    init {
        var peak = first.value
        var largest = PulseRatio(BigDecimal.ZERO, BigDecimal.ONE)
        for (point in points) {
            peak = maxOf(peak, point.value)
            largest = maxOf(largest, PulseRatio(peak - point.value, peak))
        }
        dip = largest
    }

    private fun ratio(lens: PulseLens) = when (lens) {
        PulseLens.Move -> PulseRatio(last.value - first.value, first.value)
        PulseLens.Range -> PulseRatio(high.value - low.value, first.value)
        PulseLens.Dip -> dip
    }
    fun value(lens: PulseLens) = ratio(lens).percent(signed = lens == PulseLens.Move)

    companion object {
        fun create(asset: Asset, history: List<MarketPoint>, current: MarketPoint, period: PulsePeriod, now: Instant): PulseReading? {
            val start = history.firstOrNull() ?: return null
            val end = history.last()
            if (current.time > now || current.time < now.minusSeconds(90) || current.time < end.time ||
                Duration.between(start.time, end.time).seconds < period.seconds * 9 / 10 ||
                end.time < now.minusSeconds(period.seconds / 20) || start.time < now.minusSeconds(period.seconds + 300)) return null
            val points = history.filter { it.time < current.time } + current
            if (points.any { it.value.signum() <= 0 } || !points.zipWithNext().all { (a, b) -> a.time < b.time }) return null
            return PulseReading(asset, points)
        }

        fun summary(query: PulseQuery, readings: List<PulseReading>): String {
            val rows = query.assets.mapNotNull { asset -> readings.firstOrNull { it.asset == asset } }
            if (rows.size != query.assets.size || rows.isEmpty()) {
                return "Only ${rows.size} of ${query.assets.size} markets available. No comparison until all prices are fresh."
            }
            if (rows.size > 2) {
                val up = rows.count { it.last.value > it.first.value }
                val down = rows.count { it.last.value < it.first.value }
                return "$up up, $down down, ${rows.size - up - down} flat across these six markets."
            }
            val lens = query.lens
            val first = rows.first()
            val ticker = first.asset.ticker
            if (rows.size == 1) return when (lens) {
                PulseLens.Move -> "$ticker went from ${first.first.price} to ${first.last.price} (${first.value(lens)})."
                PulseLens.Range -> "$ticker ranged from ${first.low.price} to ${first.high.price}, a spread of ${first.value(lens)}."
                PulseLens.Dip -> "$ticker's biggest peak-to-trough drop was ${first.value(lens)}."
            }
            val (leader, other) = rows.sortedByDescending { it.ratio(lens) }
            if (leader.ratio(lens).compareTo(other.ratio(lens)) == 0)
                return "Both markets had the same ${lens.label.lowercase()}: ${first.value(lens)}."
            val label = when (lens) {
                PulseLens.Move -> "higher return"
                PulseLens.Range -> "wider range"
                PulseLens.Dip -> "larger dip"
            }
            if (leader.value(lens) == other.value(lens)) return "The two results are equal at the precision shown."
            return "${leader.asset.ticker} had the $label: ${leader.value(lens)} vs ${other.value(lens)} for ${other.asset.ticker}."
        }
    }
}
