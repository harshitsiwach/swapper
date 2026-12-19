package com.swapper.android

import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class StrategyLabTest {
    private val now = Instant.ofEpochSecond(2_000_000_000)
    private val query = LabQuery(dollars = 100)

    @Test fun coachCanOnlyOpenAPreviewForKnownMarketsAndFixedBudgets() {
        val sol = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol)))
        val request = requireNotNull(CoachRequest.parse("Backtest $100 of SOL this month"))
        assertEquals(CoachAction.Lab(query), request.action)
        assertNull(request.prompt)
        assertEquals(CoachAction.Lab(LabQuery(period = PulsePeriod.Week)), CoachRequest.parse("Backtest it this week", sol)?.action)
        assertEquals(CoachAction.Lab(LabQuery(dollars = 1000, paper = true)), CoachRequest.parse("Paper buy $1,000 of SOL")?.action)
        for (text in listOf("Backtest it", "Paper buy $10 of SOL", "Backtest BTC and send", "Paper trade ABC")) {
            assertTrue(text, CoachRequest.parse(text)?.action is CoachAction.Help)
        }
    }

    private val series = (0..16).map { i ->
        MarketPoint(now.minusSeconds((16 - i) * query.period.seconds / 16), "50".toBigDecimal())
    }

    @Test fun costsAndIdleCashCountEvenWhenThePriceIsFlat() {
        val run = requireNotNull(Backtest.run(query, series, now))
        assertEquals(9950.toBigInteger(), run.once.end)
        assertEquals(9800.toBigInteger(), run.split.end)
        assertEquals(listOf(0, 4, 8, 12), run.split.entries)
        assertEquals("-2.00%", run.split.drawdown)
        assertEquals(9950.toBigInteger(), run.split.curve.first())
    }

    @Test fun buysUseTheFirstAvailableSampleNotTheBestPriceInTheInterval() {
        val history = series.mapIndexed { i, p -> if (i in 5..7) p.copy(value = "25".toBigDecimal()) else p }
            .filterIndexed { i, _ -> i != 4 }
        val run = requireNotNull(Backtest.run(query, history, now))
        assertEquals(listOf(0, 4, 7, 11), run.split.entries)
        assertEquals(12250.toBigInteger(), run.split.end)
        assertEquals("-50.25%", run.once.drawdown)
        assertEquals(9950.toBigInteger(), run.once.end)
    }

    @Test fun missingStaleUnorderedAndNonpositiveSamplesDoNotBecomeResults() {
        for (history in listOf(series.drop(7), series.reversed(), series.filterIndexed { i, _ -> i !in 3..9 },
            series + series.last(), series.map { it.copy(value = 0.toBigDecimal()) })) {
            assertNull(Backtest.run(query, history, now))
        }
        assertNull(Backtest.run(query, series, now.plusSeconds(172800)))
        assertNull(Backtest.run(query, series, now.minusSeconds(1)))
    }

    @Test fun roundTripChargesBothSidesAndRestoreReplaysOnlyValidTrades() {
        val buy = PaperFill(Asset.Sol, 100, series.last())
        val sell = buy.copy(dollars = null)
        assertNull(PaperBook().trade(sell, now))
        assertNull(PaperBook().trade(buy, now.plusSeconds(61)))
        assertNull(PaperBook().trade(buy, now.minusSeconds(1)))
        val bought = requireNotNull(PaperBook().trade(buy, now))
        assertEquals("1.99", bought.positions.getValue(Asset.Sol).stripTrailingZeros().toPlainString())
        val restored = requireNotNull(PaperBook.restore(bought.encode()))
        assertNull(restored.value(emptyMap(), now))
        assertEquals(999950.toBigInteger(), restored.value(mapOf(Asset.Sol to buy.price), now))
        assertEquals(999900.toBigInteger(), restored.trade(sell, now)?.cash)
        assertNull(PaperBook.restore(bought.encode().replace("solana.sol", "fake.sol")))
        assertNull(restored.trade(buy.copy(dollars = -100), now))
    }

    @Test fun onlyMissingStorageOpensANewPaperPortfolio() {
        assertEquals(PaperBook.start, PaperBook.restore(null)?.cash)
        assertNull(PaperBook.restore(4))
        assertNull(PaperBook.restore(""))
        assertNull(PaperBook.restore("[] followed by corrupted data"))
        val book = requireNotNull(PaperBook().trade(PaperFill(Asset.Sol, 100, series.last()), now))
        assertNull(PaperBook.restore(book.encode().replace("\"marks\":{}", "\"marks\":{\"unknown\":\"100\"}")))
    }

    @Test fun noPaperLeverageAndNoPartialPortfolioTotals() {
        val fill = PaperFill(Asset.Bitcoin, 1000, series.last())
        var book = requireNotNull(PaperBook().trade(fill.copy(asset = Asset.Sol), now))
        repeat(9) { book = requireNotNull(book.trade(fill, now)) }
        assertNull(book.trade(fill, now))
        assertNull(book.value(mapOf(Asset.Bitcoin to fill.price), now))
        val marks = book.positions.keys.associateWith { fill.price }
        assertEquals(999500.toBigInteger(), book.value(marks, now))
        assertNull(book.value(marks, now.plusSeconds(61)))
    }

    @Test fun movingAverageUsesOnlyEarlierSamplesAndChargesBothSides() {
        val prices = series.mapIndexed { i, p -> p.copy(value = when (i) {
            11 -> 60; 12 -> 40; else -> 50
        }.toBigDecimal()) }
        val rule = TrendRule(2, 12, 50)
        val result = requireNotNull(Backtest.run(query, prices, now)?.trend(rule))
        assertEquals(listOf(12), result.entries)
        assertEquals(listOf(13), result.exits)
        assertEquals(listOf(10000, 9950, 11138).map { it.toBigInteger() }, result.curve.subList(11, 14))
        assertEquals(11138.toBigInteger(), result.end)
        assertEquals("6.25%", result.exposure)
        assertEquals("-0.50%", result.drawdown)
        val flat = requireNotNull(Backtest.run(query, series, now))
        assertEquals(10000.toBigInteger(), flat.trend(rule)?.end)
        assertNull(flat.trend(TrendRule()))
        assertNull(flat.trend(rule.copy(allocation = 125)))
        assertEquals(CoachAction.Lab(query.copy(period = PulsePeriod.Week, moving = true)),
            CoachRequest.parse("Backtest moving average $100 of SOL this week")?.action)
        assertEquals(CoachAction.Lab(LabQuery(moving = true)), CoachRequest.parse("Backtest SMA on SOL")?.action)
        assertTrue(CoachRequest.parse("Backtest SMA SOL and send ETH")?.action is CoachAction.Help)
    }

    @Test fun paperHistoryUsesOnlySimultaneousMarksAndSurvivesRestore() {
        val first = requireNotNull(PaperBook().trade(PaperFill(Asset.Sol, 100, series.last()), now))
        val second = PaperFill(Asset.Bitcoin, 100, series.last())
        val partial = requireNotNull(first.trade(second, now, mapOf(Asset.Sol to series.first())))
        assertNull(partial.equity[1])
        val current = MarketPoint(now, 60.toBigDecimal())
        val book = requireNotNull(first.trade(second, now, mapOf(Asset.Sol to current)))
        assertEquals(listOf(999950, 1001890).map { it.toBigInteger() }, book.equity)
        assertEquals(book.equity, requireNotNull(PaperBook.restore(book.encode())).equity)
    }
}
