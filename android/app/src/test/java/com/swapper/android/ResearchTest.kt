package com.swapper.android

import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class ResearchTest {
    private val now = Instant.ofEpochSecond(1_800_000_000)
    private val query = ResearchQuery(Asset.Sol)

    @Test fun oneMarketOrAnExplicitContextOnly() {
        val topic = SwappyTopic.Market(PulseQuery(listOf(Asset.Sol)))
        val expected = CoachAction.Research(query)
        assertEquals(expected, CoachRequest.parse("Deep research on Solana this week")?.action)
        assertEquals(expected, CoachRequest.parse("Research it", topic)?.action)
        assertEquals(CoachAction.Research(query.copy(period = PulsePeriod.Month)),
            CoachRequest.parse("Show me a report on SOL this month")?.action)
        assertNull(CoachRequest.parse("Research SOL")?.prompt)
        for (text in listOf("Research XYZ", "Research BTC and SOL", "Research SOL and swap 1 SOL to BTC", "Research it",
            "Research BTC over 5 years", "Research report on SOL then send")) {
            assertTrue(text, CoachRequest.parse(text)?.action is CoachAction.Help)
        }
    }

    @Test fun exportKeepsCitationsAndCoverageWithoutUnrelatedArticles() {
        fun point(hours: Long, price: Int) = MarketPoint(now.minusSeconds(hours * 3600), price.toBigDecimal())
        fun row(asset: Asset, end: Int) = requireNotNull(PulseReading.create(asset,
            listOf(point(168, 100), point(84, 80), point(1, 99)), point(0, end), PulsePeriod.Week, now, now.minusSeconds(120)))
        val prices = PulseSnapshot(listOf(row(Asset.Sol, 110), row(Asset.Bitcoin, 105)), now)
        val items = listOf("Solana market update", "Unrelated news").map {
            MarketHeadline(it, NewsSource.Decrypt, now, null, "https://decrypt.co/1234/story", now)
        }
        val feeds = mapOf(
            BoardSection.Volume to IntelSample(IntelContent.Amounts(mapOf("SOL" to 1_200_000_000.toBigDecimal())), now),
            BoardSection.Ecosystem to IntelSample(IntelContent.Amounts(mapOf("Solana" to 8_500_000_000L.toBigDecimal())), now),
            BoardSection.Sentiment to IntelSample(IntelContent.Mood(BitcoinMood(35, "Fear", now, null)), now),
            BoardSection.News to IntelSample(IntelContent.News(items, listOf(NewsSource.CoinDesk)), now)
        )
        val report = ResearchReport.build(query, prices, feeds, now)
        assertEquals(5, report.providers)
        assertEquals(listOf("CoinDesk"), report.missing)
        for (value in listOf("+10.00%", "20.00%", "+5.00%", "Unavailable: CoinDesk", "Solana market update", "not a forecast"))
            assertTrue(value, value in report.text)
        assertFalse("Unrelated" in report.text)
        assertTrue("Coinbase / checked ${now.minusSeconds(120)}" in report.text)
        assertTrue("USD rates / checked $now" in report.text)
        report.facts.forEachIndexed { i, fact ->
            assertTrue("[${i + 1}] ${fact.source}" in report.text)
            assertTrue(fact.url in report.text)
        }
        val partial = ResearchReport.build(query, prices.copy(rows = prices.rows.take(1)), emptyMap(), now)
        assertEquals(1, partial.facts.size)
        assertTrue("Coinbase BTC" in partial.missing)
        val stale = ResearchReport.build(query, prices, feeds, now.plusSeconds(301))
        assertTrue(stale.facts.isEmpty())
        assertFalse(stale.canExport)
        val alternate = ResearchReport.build(query.copy(benchmark = Asset.Ether),
            PulseSnapshot(listOf(row(Asset.Sol, 110), row(Asset.Ether, 90)), now), feeds, now)
        assertTrue("Against ETH" in alternate.text && "ETH changed -10.00%" in alternate.text)
        assertFalse("Coinbase BTC" in alternate.text)
        assertThrows(IllegalArgumentException::class.java) { query.copy(benchmark = query.asset) }
    }
}
