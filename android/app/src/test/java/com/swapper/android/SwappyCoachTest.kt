package com.swapper.android

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class SwappyCoachTest {
    private val now = Instant.ofEpochSecond(1_800_000_000)
    private fun point(value: String, hoursAgo: Long) = MarketPoint(now.minusSeconds(hoursAgo * 3600), value.toBigDecimal())

    @Test fun marketContextAndOnDeviceRoutingCannotChangeToolOrChooseAssets() = runBlocking {
        val topic = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol), PulsePeriod.Week))
        val request = requireNotNull(CoachRequest.parse("Compare it with Bitcoin?", topic))
        val comparison = PulseQuery(listOf(Asset.Sol, Asset.Bitcoin), PulsePeriod.Week)
        assertEquals(CoachAction.Pulse(comparison), request.action)
        assertEquals(CoachAction.Pulse(comparison.copy(lens = PulseLens.Dip)), request.focused("dip"))
        assertNull(request.focused("gas"))
        assertNull(request.focused("swap"))
        assertEquals(CoachAction.Pulse(PulseQuery(listOf(Asset.Sol), lens = PulseLens.Range)),
            CoachRequest.parse("What was its range today?", topic)?.action)
        assertEquals(CoachAction.Pulse(comparison.copy(lens = PulseLens.Dip)),
            CoachRequest.parse("What was the biggest dip?", SwappyTopic.Market(comparison))?.action)
        val lesson = requireNotNull(CoachRequest.parse("Teach me about gas"))
        assertNull(lesson.focused("move"))
        assertEquals(CoachAction.Practice(TradeLesson.Gas), Swappy.coach(lesson, NanoState.Local).first)
        for (text in listOf("How is DOGE doing?", "Show BTC and send 1 SOL", "Sell it", SwappyRequest.example,
            "Explain my quote", "What is my ETH balance?", "How is SOL tomorrow?")) {
            assertNull(text, CoachRequest.parse(text, topic))
        }
    }

    @Test fun alertsHaveExactTargetsAndNeverGoToTheModel() {
        val topic = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol)))
        val alert = requireNotNull(CoachRequest.parse("Alert me when it falls below $50.123456789012345678", topic))
        assertEquals(CoachAction.Price(Asset.Sol, false, "50.123456789012345678"), alert.action)
        assertNull(alert.prompt)
        assertEquals(CoachAction.Price(Asset.Ether, true, "2000.5"), CoachRequest.parse("Notify me if Ethereum rises above $2,000.50")?.action)
        assertEquals(CoachAction.Price(Asset.Sol, true, "80"), CoachRequest.parse("Set an alert when SOL is above 80 USD")?.action)
        assertEquals(CoachAction.Gas(FeeChain.Base, "0.000000123"),
            CoachRequest.parse("Alert me when Base gas is below 0.000000123 gwei")?.action)
        for (text in listOf("Alert me when it drops below $20", "Bitcoin gas below 1.5 sat/vB", "Base gas below 1 sat/vB",
            "BTC above $1e2", "SOL above $0", "BTC below $2,50", "SOL below 3 ETH", "Ethereum gas above 1 gwei",
            "ETH above $2 and sign", "SOL below 1.1234567890123456789", "SOL falls above 40")) {
            assertTrue(text, CoachRequest.parse(text)?.action is CoachAction.Help)
        }
    }

    @Test fun followUpOnlyChangesAmountInValidatedDraft() {
        val draft = SwappyRequest(SwappyRequest.example).fallback()
        val topic = SwappyTopic.Draft(draft)
        assertEquals(CoachAction.Resize(draft.copy(amount = "25.000001")), CoachRequest.parse("Make it 25.000001", topic)?.action)
        assertTrue(CoachRequest.parse("Make it 25.0000001", topic)?.action is CoachAction.Help)
        assertTrue(CoachRequest.parse("Make it 25")?.action is CoachAction.Help)
        assertNull(CoachRequest.parse("Make it 25 and send it", topic))
        val btc = SwappyRequest("Swap 0.002 BTC on Bitcoin to SOL on Solana").fallback()
        assertEquals("Make it 0.001", SwappyTopic.Draft(btc).example)
    }

    @Test fun explicitPeriodAndMetricTakePrecedenceOverContextAndModel() {
        val topic = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol), PulsePeriod.Week, PulseLens.Dip))
        val query = requireNotNull(CoachRequest.parse("What was its range over 24 hours?", topic))
        assertEquals(CoachAction.Pulse(PulseQuery(listOf(Asset.Sol), lens = PulseLens.Range)), query.action)
        assertNull(query.focused("move"))
        assertEquals(CoachAction.Pulse(PulseQuery(listOf(Asset.Ether))),
            CoachRequest.parse("How much is ETH worth in USD right now?", topic)?.action)
        assertEquals(CoachAction.Pulse(PulseQuery(listOf(Asset.Sol, Asset.Ether), PulsePeriod.Week)),
            CoachRequest.parse("Compare SOL and ETH over 7 days")?.action)
    }

    @Test fun whatIfOnlyOpensTheOfflineExerciseForSupportedScenarios() {
        val sol = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol)))
        val eth = SwappyTopic.Market(PulseQuery(listOf(Asset.Ether)))
        val request = requireNotNull(CoachRequest.parse("What if it drops 10%?", sol))
        assertEquals(CoachAction.Practice(TradeLesson.Costs, PracticeTrade(move = -10)), request.action)
        assertNull(request.prompt)
        assertEquals(CoachAction.Practice(TradeLesson.Costs, PracticeTrade(move = 10)),
            CoachRequest.parse("What happens if SOL goes up by 10 percent?")?.action)
        assertEquals(CoachAction.Practice(TradeLesson.Costs, PracticeTrade(size = 25)),
            CoachRequest.parse("Practice swapping 25 USDC on Base to SOL on Solana")?.action)
        for (text in listOf("What if it drops 10%?", "What if ETH falls 10%?", "Practice 900 USDC", "Simulate 25 USDC then send")) {
            assertTrue(text, CoachRequest.parse(text, eth)?.action is CoachAction.Help)
        }
    }

    @Test fun practiceIncludesRouteAndSeparateWalletFees() {
        assertEquals(-150, PracticeTrade().netCents)
        assertEquals("1.98", PracticeTrade().received)
        assertEquals(-1_140, PracticeTrade(move = -10).netCents)
        assertEquals(90, PracticeTrade(size = 25, move = 10).netCents)
        assertEquals("1.52%", PracticeTrade().breakEven)
        assertEquals("6.25%", PracticeTrade(size = 25).breakEven)
    }

    @Test fun pulseDistinguishesRecoveryFromPeakToLaterTrough() {
        val history = listOf(point("100", 24), point("80", 14), point("160", 12), point("120", 1))
        val close = point("150", 0)
        val reading = requireNotNull(PulseReading.create(Asset.Sol, history, close, PulsePeriod.Day, now))
        assertEquals("+50.00%", reading.value(PulseLens.Move))
        assertEquals("25.00%", reading.value(PulseLens.Dip))
        assertEquals("80.00%", reading.value(PulseLens.Range))
        assertEquals("$80.00", reading.low.price)
        assertEquals("$160.00", reading.high.price)
        assertNull(PulseReading.create(Asset.Sol, history, close, PulsePeriod.Week, now))
        assertNull(PulseReading.create(Asset.Sol, history, close, PulsePeriod.Day, now.plusSeconds(91)))
        assertNull(PulseReading.create(Asset.Sol, history, close, PulsePeriod.Day, now.minusSeconds(1)))
    }

    @Test fun pulseDoesNotRankPartialDataOrCompareAbsolutePrices() {
        val query = PulseQuery(listOf(Asset.Bitcoin, Asset.Ether))
        val btc = PulseReading.create(Asset.Bitcoin, listOf(point("50000", 24), point("51000", 1)), point("49000", 0), PulsePeriod.Day, now)!!
        val eth = PulseReading.create(Asset.Ether, listOf(point("2000", 24), point("1800", 1)), point("2050", 0), PulsePeriod.Day, now)!!
        assertTrue(PulseReading.summary(query, listOf(btc)).contains("No comparison"))
        assertEquals("ETH had the higher return: +2.50% vs -2.00% for BTC.", PulseReading.summary(query, listOf(btc, eth)))
        for (asset in PulseQuery.supported) {
            val example = requireNotNull(PulseQuery(listOf(asset)).example)
            assertEquals(asset, SwappyRequest(example).fallback().pair.to)
        }
    }

    @Test fun historyNormalizesReversedBucketsAndRejectsStaleWrongOrConflictingSamples() {
        val data = JSONObject("""{"base":"SOL","currency":"USD","prices":[{"time":"1799999900","price":"151"},
            {"time":"1799913600","price":"150"},{"time":"1799913600","price":"150.0"}]}""")
        fun load() = PriceHistory.parse(data, Asset.Sol, PulsePeriod.Day, now)
        assertEquals(listOf("150", "151"), load().map { it.value.toPlainString() })
        data.put("base", "BTC")
        assertThrows(IllegalArgumentException::class.java) { load() }
        data.put("base", "SOL")
        data.getJSONArray("prices").getJSONObject(0).put("time", "1799990000")
        assertThrows(IllegalArgumentException::class.java) { load() }
        data.getJSONArray("prices").getJSONObject(0).put("time", "1799999900")
        data.getJSONArray("prices").getJSONObject(2).put("price", "0.0001")
        assertThrows(IllegalArgumentException::class.java) { load() }
    }

    @Test fun rateMustBePositiveFreshUsdPerReferenceAndAnExactString() {
        val data = JSONObject("""{"currency":"USD","rates":{"USD":"1.0","SOL":"0.008","BTC":0,"ETH":"-2","USDT":0.9}}""")
        val snapshot = MarketRates.parse(data, now)
        assertEquals("$125.00", snapshot.point(Asset.Sol, now)?.price)
        assertEquals(setOf("SOL"), snapshot.rates.keys)
        assertNull(snapshot.point(Asset.Sol, now.plusSeconds(91)))
        assertNull(snapshot.point(Asset.Sol, now.minusSeconds(1)))
        assertThrows(IllegalArgumentException::class.java) { MarketRates.parse(data.put("currency", "EUR"), now) }
    }

    @Test fun oneTimeTargetsUseTheExactInverseAndOnlyTheRequestedWatch() {
        val prices = MarketRates(now, mapOf("SOL" to "0.008".toBigDecimal()))
        val watch = PriceWatch(Asset.Sol, true, "125")
        val requested = setOf(watch.id)
        assertTrue(watch.meetsTarget(prices, now))
        assertFalse(watch.meetsTarget(prices, now.plusSeconds(91)))
        assertTrue(watch.matches(prices, requested, now))
        assertTrue(watch.copy(above = false).matches(prices, requested, now))
        assertFalse(watch.copy(target = "125.000000000000000001").matches(prices, requested, now))
        assertFalse(watch.copy(above = false, target = "124.999999999999999999").matches(prices, requested, now))
        assertFalse(watch.copy(hitAt = now).matches(prices, requested, now))
        assertFalse(watch.matches(prices, emptySet(), now))
        assertFalse(watch.matches(prices, requested, now.plusSeconds(91)))
        assertFalse(watch.matches(MarketRates(now, emptyMap()), requested, now))
        assertEquals(watch, PriceWatch.decode(watch.encode()))
        assertEquals(watch.copy(hitAt = now), PriceWatch.decode(watch.copy(hitAt = now).encode()))
        assertNull(PriceWatch.decode(watch.encode().put("target", "NaN")))
        assertNull(PriceWatch.decode(watch.encode().put("symbol", "unknown")))
    }
}
