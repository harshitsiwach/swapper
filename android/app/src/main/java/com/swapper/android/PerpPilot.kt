package com.swapper.android

import kotlinx.serialization.json.*
import java.math.BigDecimal
import java.math.RoundingMode

internal enum class PilotRule { Dip, Trend, Split }
internal enum class PilotStatus { Watching, Paused, Finished }
internal enum class PilotSignal { Enter, Exit }
internal val pilotDrops = listOf(3, 5, 10)
internal val pilotLosses = listOf(5, 10, 20)
internal val pilotTargets = listOf(0, 10, 25, 50)
internal const val pilotExample = "Watch SOL with a $500 practice budget. Buy after a 5% dip, sell when it recovers, and pause if I lose $50."

internal data class PilotPlan(
    val coin: String = "BTC", val rule: PilotRule = PilotRule.Trend, val budget: Int = 500,
    val period: PulsePeriod = PulsePeriod.Day, val leverage: Int = 1, val loss: Int = 10, val target: Int = 0,
    val drop: Int = 5, val trend: TrendRule = TrendRule(allocation = 50)
) {
    init {
        require(coin.matches(perpName) && budget in LabQuery.sizes && leverage in 1..3 && loss in pilotLosses &&
            target in pilotTargets && drop in pilotDrops && trend.valid)
    }
    val duration get() = period.seconds * 1000
    val interval get() = when (period) {
        PulsePeriod.Day -> PerpInterval.Quarter
        PulsePeriod.Week -> PerpInterval.Hour
        PulsePeriod.Month -> PerpInterval.FourHours
        PulsePeriod.Year -> PerpInterval.Day
    }
    val description get() = when (rule) {
        PilotRule.Dip -> "Buy with half the cash after a $drop% dip. Exit on recovery to the previous high."
        PilotRule.Trend -> "Use ${trend.allocation}% of cash while the ${trend.fast}-sample average is above the ${trend.slow}-sample average. Exit otherwise."
        PilotRule.Split -> "Make four equal scheduled buys and hold until the end or a stop."
    }
    val terms get() = "$coin long / ${leverage}x isolated / ${period.label}. $description " +
        "$$budget virtual budget. Stop at $${budget * loss / 100} loss." +
        if (target == 0) "" else " Take profit at $target%."

    fun encode() = buildJsonObject {
        put("coin", coin); put("rule", rule.name); put("budget", budget); put("period", period.name)
        put("leverage", leverage); put("loss", loss); put("target", target); put("drop", drop)
        put("fast", trend.fast); put("slow", trend.slow); put("allocation", trend.allocation)
    }

    companion object {
        fun decode(d: JsonObject) = d.run {
            PilotPlan(text("coin"), PilotRule.valueOf(text("rule")), int("budget"), PulsePeriod.valueOf(text("period")),
                int("leverage"), int("loss"), int("target"), int("drop"), TrendRule(int("fast"), int("slow"), int("allocation")))
        }

        // A proposal can only populate the form. Reject trailing instructions.
        fun propose(raw: String): PilotPlan {
            require(raw.length <= 180)
            val prompt = raw.trim().uppercase().replace(Regex(" +"), " ")
            if (prompt.startsWith("SWAPPY1:")) {
                val copy = PracticeStrategy.parse(raw)
                return PilotPlan(copy.asset.ticker, copy.rule, copy.dollars, copy.period, drop = copy.drop, trend = copy.trend)
            }
            require(raw.all { it in ' '..'~' })
            val match = requireNotNull(Regex("""WATCH ([A-Z0-9]{1,16}) WITH (?:A )?\$(100|500|1,?000)(?: PRACTICE BUDGET)?(?: AT ([123])X)?[.,] (?:BUY (?:AFTER )?A (3|5|10)% DIP(?:, SELL WHEN IT RECOVERS)?|FOLLOW THE TREND|MAKE FOUR BUYS)[.,] (?:AND )?(?:STOP|PAUSE) IF I LOSE \$(\d{1,3})\.?""")
                .matchEntire(prompt)).groupValues
            val budget = match[2].replace(",", "").toInt()
            val loss = requireNotNull(pilotLosses.singleOrNull { it * budget == match[5].toInt() * 100 })
            val rule = if (match[4].isNotEmpty()) PilotRule.Dip else if ("FOUR BUYS" in prompt) PilotRule.Split else PilotRule.Trend
            return PilotPlan(match[1], rule, budget, leverage = match[3].toIntOrNull() ?: 1, loss = loss, drop = match[4].toIntOrNull() ?: 5)
        }
    }
}

internal data class PilotScore(val mark: BigDecimal, val closed: Int = 0, val wins: Int = 0)

internal data class PilotRun(
    val plan: PilotPlan, val book: VirtualBook, val started: Long, val last: Long, val depthTime: Long,
    val high: BigDecimal, val samples: List<BigDecimal>, val count: Int = 1, val parts: Int = 0,
    val status: PilotStatus = PilotStatus.Watching, val pending: PilotSignal? = null, val reason: String = "",
    val score: PilotScore? = null
) {
    val end get() = started + plan.duration
    private val held get() = book.positions.singleOrNull()
    val lastNet: BigDecimal? get() {
        val cash = book.cash - plan.budget.toBigDecimal()
        val position = held ?: return cash
        val mark = score?.mark ?: return null
        return cash + maxOf(BigDecimal.ZERO, position.collateral + position.pnl(mark))
    }

    // Count one round trip per closed position, not installments or a truncated journal.
    private fun record(next: VirtualBook, mark: BigDecimal): PilotRun {
        val previous = held
        val updated = score?.let {
            if (previous == null || next.positions.isNotEmpty()) it.copy(mark = mark)
            else {
                val won = next.cash > book.cash + previous.margin + previous.fees
                PilotScore(mark, it.closed + 1, it.wins + if (won) 1 else 0)
            }
        }
        return copy(book = next, score = updated)
    }

    private fun decision(now: Long, why: String) = copy(reason = why, book = book.note(now, why))
    fun pause(now: Long, why: String = "Paused. Open positions stay in the simulation.") =
        if (status != PilotStatus.Watching) this else copy(status = PilotStatus.Paused, pending = null).decision(now, why)

    fun resume(s: PerpSnapshot, now: Long): PilotRun {
        require(status == PilotStatus.Paused && s.row.checked >= last && s.depth.time >= depthTime)
        checkMarket(s, now)
        val clear = copy(status = PilotStatus.Watching, pending = null, samples = listOf(s.row.mark),
            high = if (held == null) s.row.mark else high)
        return clear.decision(now, "Resumed. Missed signals were skipped.").observe(s, now, true)
    }

    private fun checkMarket(s: PerpSnapshot, now: Long) {
        require(s.row.coin == plan.coin && s.row.net == PerpNet.Mainnet && plan.leverage <= s.row.max)
        s.depth.check(s.row, now)
    }

    fun stop(s: PerpSnapshot, now: Long, why: String = "Stopped by you."): PilotRun {
        checkMarket(s, now)
        require(status != PilotStatus.Finished && s.row.checked >= last)
        var final = book.settle(s.markets, now)
        final.held(plan.coin)?.let { final = final.fill(it.close(s, now), now) }
        return record(final, s.row.mark).copy(last = s.row.checked, status = PilotStatus.Finished, pending = null).decision(now, why)
    }

    private fun observe(s: PerpSnapshot, now: Long, funding: Boolean): PilotRun {
        val next = record(book.settle(s.markets, now, funding), s.row.mark)
            .copy(last = s.row.checked, depthTime = s.depth.time, count = count + 1)
        val value = requireNotNull(next.book.equity(s.markets, now)).movePointRight(2)
        val why = when {
            held != null && next.held == null -> "Liquidation ended this run."
            value <= (plan.budget * (100 - plan.loss)).toBigDecimal() -> "Loss limit reached."
            plan.target > 0 && value >= (plan.budget * (100 + plan.target)).toBigDecimal() -> "Profit target reached."
            now >= end -> "Time limit reached."
            else -> return next
        }
        return try { next.stop(s, now, why) }
        catch (e: Exception) { next.pause(now, "No paper exit. ${e.perpMessage()}") }
    }

    private fun enter(s: PerpSnapshot, now: Long): VirtualBook {
        val split = plan.rule == PilotRule.Split
        val share = when (plan.rule) { PilotRule.Split -> 25; PilotRule.Trend -> plan.trend.allocation; PilotRule.Dip -> 50 }
        val cash = if (split) plan.budget.toBigDecimal() else minOf(plan.budget.toBigDecimal(), book.cash)
        val budget = (cash * share.toBigDecimal() * BigDecimal("0.00998")).setScale(2, RoundingMode.DOWN)
        return book.fill(s.ticket(PerpInput(PerpSide.Long, budget.wire(), plan.leverage), now), now, split)
    }

    // Use only consecutive observations. A trigger can fill on the NEXT book, never its own.
    fun advance(s: PerpSnapshot, now: Long, replayStep: Long = 0): PilotRun {
        if (status != PilotStatus.Watching) return this
        if (now < last || now - last > (if (replayStep == 0L) 30_000L else replayStep) ||
            (pending != null && replayStep == 0L && !freshPerp(depthTime, now)))
            return pause(now, "Price gap. Resume with fresh prices; no signals replayed.")
        var p = this
        try {
            checkMarket(s, now)
            if (s.row.checked <= last || s.depth.time <= depthTime) return this
            p = observe(s, now, replayStep == 0L)
            if (p.status != PilotStatus.Watching) return p
            if (plan.rule == PilotRule.Split) {
                val due = ((now - started) * 4 / plan.duration).toInt() + 1
                if (due <= parts) return p.copy(reason = "Holding after slot $parts of 4.")
                if (due > parts + 1) p = p.decision(now, "Skipped scheduled buys while away.")
                return p.copy(parts = due, book = p.enter(s, now), reason = "Scheduled buy $due of 4.")
            }
            val mark = s.row.mark
            p = when (pending) {
                PilotSignal.Enter -> p.copy(book = p.enter(s, now))
                PilotSignal.Exit -> p.record(p.book.fill(requireNotNull(p.held).close(s, now), now), mark).copy(high = mark)
                null -> p
            }
            val prices = samples.takeLast(49) + mark
            val held = p.held != null
            val peak = if (held) p.high else maxOf(mark, p.high)
            val trend = plan.trend
            val signal = when {
                plan.rule == PilotRule.Dip -> when {
                    held && mark >= peak -> PilotSignal.Exit
                    !held && mark.movePointRight(2) <= peak * (100 - plan.drop).toBigDecimal() -> PilotSignal.Enter
                    else -> null
                }
                prices.size < trend.slow -> null
                else -> {
                    val above = prices.takeLast(trend.fast).sumOf { it } * trend.slow.toBigDecimal() >
                        prices.takeLast(trend.slow).sumOf { it } * trend.fast.toBigDecimal()
                    if (above == held) null else if (above) PilotSignal.Enter else PilotSignal.Exit
                }
            }
            p = p.copy(samples = prices, high = peak, pending = signal)
            val why = when {
                signal != null -> "$signal signal at ${mark.price()}. Waiting for the next price."
                plan.rule == PilotRule.Dip -> if (held) "Waiting for recovery." else "Waiting for a ${plan.drop}% dip."
                prices.size < trend.slow -> "Collecting ${trend.slow} observations."
                held -> "Holding. Fast average above slow."
                else -> "No entry. Fast average is not above slow."
            }
            return if (why == reason) p else p.decision(now, why)
        } catch (e: Exception) { return p.pause(now, "No paper fill. ${e.perpMessage()}") }
    }

    // Running permission and unfilled signals never survive a screen or process restart.
    fun encode() = buildJsonObject {
        put("plan", plan.encode()); put("book", book.encode()); put("started", started); put("last", last)
        put("depthTime", depthTime); put("high", high.wire()); put("count", count); put("parts", parts)
        put("finished", status == PilotStatus.Finished); put("reason", reason)
        score?.let {
            putJsonObject("score") { put("mark", it.mark.wire()); put("closed", it.closed); put("wins", it.wins) }
        }
    }

    companion object {
        fun start(plan: PilotPlan, s: PerpSnapshot, now: Long): PilotRun {
            val run = PilotRun(plan, VirtualBook(plan.budget.toBigDecimal()), now, s.row.checked, s.depth.time,
                s.row.mark, listOf(s.row.mark), score = PilotScore(s.row.mark))
            run.checkMarket(s, now)
            return run.decision(now, "Started ${plan.rule} on ${plan.coin} at ${s.row.mark.price()}. Paper only.")
        }

        fun decode(d: JsonObject): PilotRun {
            val plan = PilotPlan.decode(d.obj("plan"))
            val book = VirtualBook.decode(d.obj("book"))
            val finished = d.value("finished").boolean
            val score = d["score"]?.jsonObject?.run { PilotScore(positive("mark"), int("closed"), int("wins")) }
            val run = PilotRun(plan, book, d.long("started"), d.long("last"), d.long("depthTime"), d.positive("high"),
                emptyList(), d.int("count"), d.int("parts"), if (finished) PilotStatus.Finished else PilotStatus.Paused,
                reason = if (finished) d.text("reason") else "Paused. Review before resuming with fresh prices.", score = score)
            require(score == null || score.closed in 0..run.count && score.wins in 0..score.closed)
            require(run.started in 1..8_639_999_000_000_000L && run.last in 1..8_640_000_000_000_000L &&
                run.depthTime in 1..8_640_000_000_000_000L && run.count in 1..100_000_000 && run.parts in 0..4 &&
                run.reason.length <= 240 && book.positions.size <= 1 && book.positions.all {
                    !finished && it.coin == plan.coin && it.leverage == plan.leverage && it.side == PerpSide.Long
                })
            return run
        }
    }
}

internal data class PilotReport(val end: BigDecimal, val drawdown: String, val entries: Int, val reason: String)

internal fun PilotPlan.replay(row: PerpMarket, candles: List<PerpCandle>, checked: Long): PilotReport {
    val step = interval.step
    val count = (duration / step).toInt() + 1
    val closes = candles.filter { it.time + step <= checked }.takeLast(count)
    perpCheck(closes.size == count && checked - closes.last().time < step * 2 &&
        closes.zipWithNext().all { (a, b) -> b.time - a.time == step }, "Need consecutive closed candles. Try a shorter run.")
    var run: PilotRun? = null
    var peak = budget.toBigDecimal()
    var draw = BigDecimal.ZERO
    var entries = 0
    for (candle in closes) {
        val time = candle.time + step
        val mark = candle.close
        val item = row.copy(mark = mark, oracle = mark, funding = BigDecimal.ZERO, checked = time)
        val cost = (mark * BigDecimal("0.0005")).up()
        val size = 5000.toBigDecimal().divide(mark, 18, RoundingMode.DOWN)
        val s = PerpSnapshot(mapOf(coin to item), PerpDepth(row.net, coin, time,
            listOf(PerpLevel(mark - cost, size)), listOf(PerpLevel(mark + cost, size))))
        val before = run?.book?.held(coin)?.size ?: BigDecimal.ZERO
        run = run?.advance(s, time, step) ?: PilotRun.start(this, s, time)
        perpCheck(run.status != PilotStatus.Paused, run.reason)
        if ((run.book.held(coin)?.size ?: BigDecimal.ZERO) > before) entries++
        val value = requireNotNull(run.book.equity(s.markets, time))
        peak = maxOf(value, peak)
        draw = maxOf(draw, (peak - value).divide(peak, 18, RoundingMode.DOWN))
        if (run.status == PilotStatus.Finished) break
    }
    val result = requireNotNull(run)
    require(result.status == PilotStatus.Finished)
    return PilotReport(result.book.cash, draw.ratio(BigDecimal.ONE), entries, result.reason)
}
