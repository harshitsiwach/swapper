package com.swapper.android

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class StrategyPerformanceTest {
    private val since = Instant.parse("2026-01-12T00:00:00Z")
    private val code = "SWAPPY1:SOL:1W:100:DIP:10"
    private val plan = PracticeStrategy.parse(code)
    private val copy = StrategyTrack(plan, since)
    private fun point(index: Int, price: Int) = MarketPoint(since.plusSeconds(index * 1800L), price.toBigDecimal())
    private val prices = listOf(point(-1, 400), point(0, 50), point(1, 45), point(2, 40),
        point(3, 50), point(4, 60), point(5, 70))

    @Test fun commandsAndCrossPlatformCodesOnlyPreviewSupportedSettings() {
        for (shared in listOf(code, "SWAPPY1:BTC:1M:500:SPLIT", "SWAPPY1:ETH:1Y:1000:TREND:2:12:25")) {
            val request = requireNotNull(CoachRequest.parse(" ${shared.lowercase()}\n"))
            assertNull(request.prompt)
            assertEquals(shared, (request.action as CoachAction.Strategies).preview?.code)
        }
        assertEquals(CoachAction.Strategies(StrategyPage.Agents), CoachRequest.parse("Agent dashboard")?.action)
        assertEquals(CoachAction.Strategies(StrategyPage.Copies), CoachRequest.parse("Open my copies")?.action)
        assertEquals(CoachAction.Strategies(), CoachRequest.parse("Copy a strategy")?.action)
        val dip = CoachRequest.parse("Backtest dip $100 of SOL this week")?.action as CoachAction.Strategies
        assertEquals("SWAPPY1:SOL:1W:100:DIP:5", dip.preview?.code)
        for (bad in listOf("$code:LIVE", "$code send ETH", code.replace("SOL", "DOGE"),
                code.replace("1W", "1D"), code.replace("100", "0100"), code.replace("10", "0"),
                "SWAPPY1:SOL:1W:500:TREND:5:20", "SWAPPY1:SOL:1W:500:TREND:5:20:75",
                "SWAPPY1:SOL:1W:500:SPLIT:BUY", "SWAPPY1:SOL:1W:500:DIP:+3", code.padEnd(81))) {
            assertTrue(bad, runCatching { PracticeStrategy.parse(bad) }.isFailure)
            assertTrue(bad, CoachRequest.parse(bad)?.action is CoachAction.Help)
        }
        for (text in listOf("Agent dashboard and sign an order", "Copy strategy then swap 1 ETH for SOL",
                "Backtest dip UNKNOWN", "My copies and buy BTC")) {
            assertTrue(text, CoachRequest.parse(text)?.action is CoachAction.Help)
        }
    }

    @Test fun onlyPostCopySamplesCanFillAndClosedWinsUseBothFees() {
        val signal = copy.updated(prices, null, point(1, 45).time)
        assertEquals(2, signal.samples.size)
        assertTrue(signal.report()!!.decision.contains("next sample"))
        val spot = MarketPoint(since.plusSeconds(2700), 20.toBigDecimal())
        val marked = signal.updated(emptyList(), spot, spot.time)
        assertTrue(marked.report()!!.run.entries.isEmpty())
        assertSame(marked, marked.updated(emptyList(), spot, spot.time))
        assertSame(copy, copy.updated(emptyList(), spot, spot.time.plusMillis(60_001)))
        val held = marked.updated(prices, null, point(3, 50).time).report()!!
        assertEquals(0.toBigInteger(), held.realized)
        assertEquals(1188.toBigInteger(), held.net)
        assertEquals("No exits", winLabel(held.wins, held.run.exits.size))
        val end = marked.updated(prices, prices.last(), point(4, 60).time)
        assertSame(end, end.updated(prices, null, point(4, 60).time))
        assertNull(end.mark)
        val report = end.report()!!
        assertEquals(listOf(2), report.run.entries)
        assertEquals(listOf(4), report.run.exits)
        assertEquals(12375.toBigInteger(), report.run.end)
        assertEquals(11940.toBigInteger(), report.once.end)
        assertEquals("-0.50%", report.run.drawdown)
        assertEquals("$1.00", report.run.fees)
        assertEquals(2375.toBigInteger(), report.realized)
        assertEquals("1/1 (100%)", winLabel(report.wins, report.run.exits.size))
    }

    @Test fun openingPriceAndRapidRefreshDoNotCreateAHistoryOrTriggerATrade() {
        val first = copy.updated(emptyList(), point(0, 50), since)
        assertEquals("--", first.report()!!.run.exposure)
        val latest = MarketPoint(since.plusMillis(12), 1.toBigDecimal())
        val updated = first.updated(emptyList(), latest, latest.time)
        assertEquals(1, updated.samples.size)
        assertEquals(latest, updated.mark)
        assertTrue(updated.report()!!.run.entries.isEmpty())
        assertFalse(updated.report()!!.decision.contains("signal"))
        val loss = listOf(50, 45, 50, 50).mapIndexed(::point)
        val report = copy.updated(loss, null, loss.last().time).report()!!
        assertEquals(-100.toBigInteger(), report.realized)
        assertEquals("0/1 (0%)", winLabel(report.wins, report.run.exits.size))
    }

    @Test fun gapsCancelSignalsAndMissedQuarterBuysAreNotReplayed() {
        val gap = listOf(point(0, 50), point(1, 45), point(5, 32))
        val interrupted = copy.updated(gap, null, gap.last().time).report()!!
        assertTrue(interrupted.run.entries.isEmpty())
        assertEquals(listOf(2), interrupted.gaps)
        val split = StrategyTrack(PracticeStrategy.parse("SWAPPY1:BTC:1W:500:SPLIT"), since)
        val slots = listOf(point(0, 50), point(168, 40), point(252, 100), point(337, 200))
        val report = split.updated(slots, slots.last(), slots.last().time).report()!!
        assertEquals(listOf(0, 1, 2), report.run.entries)
        assertEquals(3, report.points.size)
        assertEquals(0, report.wins)
        assertEquals(0.toBigInteger(), report.realized)
    }

    @Test fun trendAndDipReplaysUseThePreviousSampleAndPreserveTheBudget() {
        val trend = PracticeStrategy.parse("SWAPPY1:ETH:1W:100:TREND:2:12:50")
        val samples = (0..13).map { point(it, when (it) { 11 -> 60; 12 -> 40; else -> 50 }) }
        val report = StrategyTrack(trend, since).updated(samples, null, samples.last().time).report()!!
        assertEquals(listOf(12), report.run.entries)
        assertEquals(listOf(13), report.run.exits)
        assertEquals(1138.toBigInteger(), report.realized)
        val now = since.plusSeconds(plan.period.seconds)
        val history = (0..16).map { MarketPoint(since.plusSeconds(it * plan.period.seconds / 16),
            listOf(50, 45, 40, 50).getOrElse(it) { 60 }.toBigDecimal()) }
        val result = requireNotNull(Backtest.run(plan.query, history, now))
        val replay = requireNotNull(plan.replay(result))
        assertEquals(12375.toBigInteger(), replay.end)
        assertEquals(listOf(2), replay.entries)
        assertEquals(listOf(4), replay.exits)
        assertTrue(copy.samples.isEmpty())
    }

    private var saved: String? = null
    private val storage = object : DeskStorage {
        override suspend fun read(key: String): String? {
            assertEquals(strategyKey, key)
            return saved
        }
        override suspend fun write(key: String, previous: String?, next: String) {
            assertEquals(strategyKey, key)
            check(previous == saved)
            saved = next
        }
    }
    private var time = since
    private var historyReads = 0
    private var rateReads = 0
    private val feed = object : StrategyPrices {
        override suspend fun rates(): MarketRates {
            rateReads++
            return MarketRates(time, mapOf("SOL" to "0.02".toBigDecimal()))
        }
        override suspend fun history(asset: Asset, period: PulsePeriod): List<MarketPoint> {
            historyReads++
            return prices
        }
    }
    private suspend fun open(source: StrategyPrices = feed) = StrategyLibrary(storage, source) { time }.also { it.restore() }

    @Test fun sameMillisecondOpeningPriceStillRequiresTheCheckToHaveFinished() = runBlocking {
        time = since.plusNanos(250_000)
        val checked = since.plusNanos(500_000)
        val library = open(object : StrategyPrices by feed {
            override suspend fun rates() = MarketRates(checked, mapOf("SOL" to "0.02".toBigDecimal()))
        })
        assertTrue(library.save(plan))
        assertFalse(library.refresh())
        assertTrue(library.tracks!!.single().samples.isEmpty())
        time = checked.plusNanos(1)
        assertTrue(library.refresh())
        assertEquals(since, library.tracks!!.single().samples.single().time)
        assertEquals(since, open().tracks!!.single().samples.single().time)
    }

    @Test fun undatedCopiesStartExplicitlyAndEditsResetOnlyTheirOwnRecord() = runBlocking {
        val legacy = """["$code"]"""
        saved = legacy
        val library = open()
        val stale = open()
        assertTrue(library.refresh())
        assertNull(library.tracks!!.single().report())
        assertEquals(legacy, saved)
        assertEquals(0, rateReads)
        assertTrue(library.begin(code))
        assertFalse(library.begin(code))
        assertFalse(library.save(plan))
        assertTrue(library.save(plan.copy(rule = PilotRule.Split)))
        time = point(4, 60).time
        assertTrue(library.refresh())
        assertEquals(1, historyReads)
        assertEquals(1, rateReads)
        assertFalse(stale.remove(code))
        assertNotNull(stale.error)
        val restored = open()
        val tracked = restored.tracks!!.last()
        assertEquals(2375.toBigInteger(), tracked.report()!!.net)
        assertTrue(restored.save(plan.copy(drop = 5), restored.tracks!!.first().plan.code))
        val edited = open().tracks!!
        assertEquals(time, edited.first().since)
        assertNull(edited.first().report())
        assertEquals(tracked, edited.last())
    }

    @Test fun anOutstandingRefreshCannotReviveARemovedCopyOrRedateItsReplacement() = runBlocking {
        val waiting = CompletableDeferred<Unit>()
        val response = CompletableDeferred<MarketRates>()
        val library = open(object : StrategyPrices by feed {
            override suspend fun rates(): MarketRates { waiting.complete(Unit); return response.await() }
        })
        assertTrue(library.save(plan))
        val refresh = async { library.refresh() }
        waiting.await()
        assertTrue(library.remove(code))
        time = since.plusSeconds(30)
        assertTrue(library.save(plan))
        response.complete(MarketRates(since, mapOf("SOL" to "0.02".toBigDecimal())))
        refresh.await()
        val only = open().tracks!!.single()
        assertEquals(time, only.since)
        assertTrue(only.samples.isEmpty())
    }

    @Test fun malformedAndDuplicateRecordsCannotBeOverwritten() = runBlocking {
        val ms = since.toEpochMilli()
        fun row(samples: String, mark: String = "null") =
            """[{"code":"$code","since":$ms,"samples":[$samples],"mark":$mark}]"""
        val sample = """{"time":$ms,"value":"50"}"""
        for (bad in listOf("[] trailing", """["$code","$code"]""", """["$code:LIVE"]""",
                row(sample.replace("\"50\"", "\"0\"")), row(sample.replace("$ms", "${ms - 1}")),
                row("$sample,$sample"), row("", sample), row(sample, sample), row(sample.replace("\"50\"", "50")))) {
            saved = bad
            val library = open()
            assertNull(library.tracks)
            assertFalse(library.save(plan))
            assertEquals(bad, saved)
        }
    }
}
