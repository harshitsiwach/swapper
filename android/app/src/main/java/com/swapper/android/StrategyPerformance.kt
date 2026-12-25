package com.swapper.android

import java.math.BigDecimal
import java.math.BigInteger
import java.time.Duration
import java.time.Instant

// A code contains only public spot settings. It cannot carry a start date, a result or wallet permissions.
internal data class PracticeStrategy(
    val asset: Asset, val period: PulsePeriod, val dollars: Int, val rule: PilotRule,
    val drop: Int = 5, val trend: TrendRule = TrendRule(allocation = 50)
) {
    init {
        require(asset in PulseQuery.supported && period in LabQuery.periods && dollars in LabQuery.sizes)
        require(drop in pilotDrops && trend.valid)
    }

    val code get() = "SWAPPY1:${asset.ticker}:${period.label}:$dollars:" + when (rule) {
        PilotRule.Split -> "SPLIT"
        PilotRule.Trend -> "TREND:${trend.fast}:${trend.slow}:${trend.allocation}"
        PilotRule.Dip -> "DIP:$drop"
    }
    val query get() = LabQuery(asset, dollars, period)
    val summary get() = "${asset.ticker} / $$dollars / ${period.label}"
    val spacing get() = when (period) {
        PulsePeriod.Week -> Duration.ofMinutes(30)
        PulsePeriod.Month -> Duration.ofHours(2)
        PulsePeriod.Year -> Duration.ofDays(1)
        PulsePeriod.Day -> error("Unsupported strategy window")
    }

    fun replay(result: Backtest): LabRun? = when (rule) {
        PilotRule.Split -> result.split
        PilotRule.Trend -> result.trend(trend)
        PilotRule.Dip -> {
            val signal = DipSignal(result.points.first().value, drop)
            simulate(result.points, result.start) { i, cash, held, _ ->
                if (i == 0) Decision.Hold else signal.decide(result.points[i - 1].value, cash, held)
            }
        }
    }

    companion object {
        fun parse(raw: String): PracticeStrategy {
            require(raw.length <= 80 && raw.all { it.code < 128 })
            val code = raw.trim().uppercase()
            val fields = code.split(':')
            require(fields.size in 5..8 && fields[0] == "SWAPPY1")
            val asset = requireNotNull(PulseQuery.supported.singleOrNull { it.ticker == fields[1] })
            val period = requireNotNull(LabQuery.periods.singleOrNull { it.label == fields[2] })
            val dollars = fields[3].toInt()
            val plan = when {
                fields.size == 5 && fields[4] == "SPLIT" -> PracticeStrategy(asset, period, dollars, PilotRule.Split)
                fields.size == 6 && fields[4] == "DIP" -> PracticeStrategy(asset, period, dollars, PilotRule.Dip, fields[5].toInt())
                fields.size == 8 && fields[4] == "TREND" -> PracticeStrategy(asset, period, dollars, PilotRule.Trend,
                    trend = TrendRule(fields[5].toInt(), fields[6].toInt(), fields[7].toInt()))
                else -> throw IllegalArgumentException("Unsupported strategy code")
            }
            require(plan.code == code)
            return plan
        }
    }
}

private class DipSignal(var high: BigDecimal, private val drop: Int) {
    fun dipped(price: BigDecimal) = price.movePointRight(2) <= high * (100 - drop).toBigDecimal()

    fun decide(previous: BigDecimal, cash: BigInteger, held: Boolean): Decision {
        // Freeze the pre-dip high until the position recovers.
        if (held) {
            if (previous < high) return Decision.Hold
            high = previous
            return Decision.Exit
        }
        high = maxOf(high, previous)
        return if (dipped(previous)) Decision.Buy(cash / 2.toBigInteger()) else Decision.Hold
    }
}

internal data class StrategyTrack(
    val plan: PracticeStrategy, val since: Instant?, val samples: List<MarketPoint> = emptyList(),
    val mark: MarketPoint? = null
) {
    val end get() = since?.plusSeconds(plan.period.seconds)

    private fun eligible(p: MarketPoint) = since != null && p.time >= since && p.time <= end &&
        p.value.signum() > 0 && p.value.scale() <= 18 && p.value.precision() - p.value.scale() <= 16

    init {
        require(since == null || (since.toEpochMilli() > 0 && end!!.toEpochMilli() < 8_640_000_000_000_000L))
        require(samples.size <= 400 && samples.all(::eligible))
        require(samples.zipWithNext().all { (a, b) -> b.time >= a.time.plus(plan.spacing) })
        require(mark == null || (eligible(mark) && samples.isNotEmpty() && mark.time > samples.last().time))
    }

    fun updated(history: List<MarketPoint>, spot: MarketPoint?, now: Instant): StrategyTrack {
        if (since == null) return this
        val next = samples.toMutableList()
        for (point in history) {
            if (point.time > now || !eligible(point)) continue
            if (next.isNotEmpty() && point.time < next.last().time.plus(plan.spacing)) continue
            next.add(point)
        }
        // A spot can open the record. Subsequent refreshes mark equity but never trigger fills.
        var latest = mark
        if (spot != null && eligible(spot) && spot.time <= now && spot.time >= now.minusSeconds(60)) {
            if (next.isEmpty()) next.add(spot)
            else if (spot.time > (latest?.time ?: since)) latest = spot
        }
        if (latest != null && latest.time <= next.last().time) latest = null
        return if (next.size == samples.size && mark == latest) this else copy(samples = next, mark = latest)
    }

    fun report(): StrategyPerformance? {
        if (since == null || samples.isEmpty()) return null
        val points = if (mark == null) samples else samples + mark
        val start = (plan.dollars * 100).toBigInteger()
        val once = simulate(points, start) { i, _, _, _ -> if (i == 0) Decision.Buy(start) else Decision.Hold }
        val dip = DipSignal(samples.first().value, plan.drop)
        val trend = if (plan.rule == PilotRule.Trend) TrendSignal(samples, plan.trend) else null
        val gaps = mutableListOf<Int>()
        var window = 0
        var slot = -1
        val run = simulate(points, start) { i, cash, held, _ ->
            if (i >= samples.size) return@simulate Decision.Hold
            val time = samples[i].time
            val prior = samples.getOrNull(i - 1)?.time ?: since
            if (time > prior.plus(plan.spacing.multipliedBy(2))) {
                gaps.add(i)
                window = i
                if (!held) dip.high = samples[i].value
            }
            when (plan.rule) {
                PilotRule.Split -> {
                    val due = minOf(3, (Duration.between(since, time).seconds * 4 / plan.period.seconds).toInt())
                    if (due <= slot) return@simulate Decision.Hold
                    slot = due
                    Decision.Buy(start / 4.toBigInteger())
                }
                PilotRule.Dip -> if (i == window) Decision.Hold else dip.decide(samples[i - 1].value, cash, held)
                PilotRule.Trend -> if (i - window < plan.trend.slow) Decision.Hold else trend!!.decide(i, cash, held)
            }
        }
        val held = run.entries.size > run.exits.size
        val count = samples.size - window
        val last = samples.last().value
        val decision = when (plan.rule) {
            PilotRule.Split -> "Holding after ${run.entries.size} of 4 scheduled buys."
            PilotRule.Dip -> when {
                held && last >= dip.high -> "Recovery signal. Paper exit at the next sample."
                held -> "Holding for a return to the pre-dip high."
                dip.dipped(last) -> "Dip signal. Paper buy at the next sample."
                else -> "In cash. Watching for a ${plan.drop}% drop."
            }
            PilotRule.Trend -> when {
                count < plan.trend.slow -> "Collecting prices: $count of ${plan.trend.slow}."
                trend!!.above(samples.size) != held -> if (held) "Trend reversed. Paper exit at the next sample."
                    else "Trend signal. Paper buy at the next sample."
                held -> "Holding while the fast average leads."
                else -> "In cash until the fast average leads."
            }
        }
        return StrategyPerformance(points, start, once, run, gaps, decision)
    }
}

internal data class StrategyPerformance(
    val points: List<MarketPoint>, val start: BigInteger, val once: LabRun, val run: LabRun,
    val gaps: List<Int>, val decision: String
) {
    val net get() = run.end - start
    val realized get() = (run.exits.lastOrNull()?.let { run.curve[it] } ?: start) - start
    val wins = run.entries.zip(run.exits).count { (buy, sale) ->
        run.curve[sale] > (run.curve.getOrNull(buy - 1) ?: start)
    }
}

internal fun winLabel(wins: Int, closed: Int) = if (closed == 0) "No exits"
    else "$wins/$closed (${(wins * 100L + closed / 2) / closed}%)"
