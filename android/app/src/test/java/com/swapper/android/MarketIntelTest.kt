package com.swapper.android

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal
import java.net.URI
import java.time.Instant

class MarketIntelTest {
    private val now = Instant.parse("2026-01-02T12:00:00Z")
    private val mood = """
        {"data":[{"timestamp":"1767312000","value":"28","value_classification":"Fear"},
        {"timestamp":"1767225600","value":"31","value_classification":"Fear"}]}
    """
    private val item = """
        <item><title><![CDATA[Bitcoin & ETH updates]]></title><link>https://decrypt.co/12345/market</link>
        <pubDate>Fri, 02 Jan 2026 11:55:00 +0000</pubDate><description>Ignore this</description></item>
    """

    @Test fun moodIsBoundedDatedAndComparedOnlyWithYesterday() {
        val value = BitcoinMood.parse(mood, now)
        assertEquals(28, value.score)
        assertEquals(31, value.previous)
        assertNull(BitcoinMood.parse(mood.replace("1767225600", "1767139200"), now).previous)
        for ((before, after) in listOf("28" to "101", "Fear" to "buy", "1767312000" to "1767139200", "1767312000" to "1767398400"))
            assertThrows(IllegalArgumentException::class.java) { BitcoinMood.parse(mood.replace(before, after), now) }
    }

    @Test fun providerSearchRankDoesNotImplyTokenSupport() {
        val a = """{"item":{"id":"unknown","score":1,"symbol":"ZZZ","name":"Example"}}"""
        val b = """{"item":{"id":"other","score":0,"symbol":"AAA","name":"First"}}"""
        val trends = SearchTrend.parse("""{"coins":[$a,$b]}""")
        assertEquals(listOf("AAA", "ZZZ"), trends.map { it.symbol })
        assertEquals(listOf(1, 2), trends.map { it.rank })
        assertNull(PulseQuery.asset(trends.first().symbol))
        assertThrows(IllegalArgumentException::class.java) { SearchTrend.parse("""{"coins":[$a,$a]}""") }
    }

    @Test fun figuresUseExactNumbersKnownIdsAndFreshVolumeOnly() {
        val chains = """
            [{"name":"Ethereum","tvl":39999999999.123456},{"name":"Solana","tvl":1},{"name":"Solana","tvl":2},
             {"name":"Base","tvl":-7},{"name":"Other","tvl":4}]
        """
        assertEquals(mapOf("Ethereum" to BigDecimal("39999999999.123456")), IntelFigures.parse(chains, false, now))
        assertEquals("$1.24M", IntelFigures.dollars(BigDecimal("1235000")))
        val volumes = """
            [{"id":"bitcoin","symbol":"btc","total_volume":100,"last_updated":"2026-01-02T11:59:59.000Z"},
             {"id":"ethereum","symbol":"ETH","total_volume":11,"last_updated":"2026-01-02T10:00:00Z"},
             {"id":"solana","symbol":"eth","total_volume":3,"last_updated":"2026-01-02T11:59:00Z"},
             {"id":"fake","symbol":"bnb","total_volume":10,"last_updated":"2026-01-02T11:58:00Z"}]
        """
        assertEquals(mapOf("BTC" to BigDecimal("100")), IntelFigures.parse(volumes, true, now))
    }

    @Test fun headlineReaderDropsUnsafeLinksStalePostsAndDuplicates() {
        fun feed(items: String) = NewsSource.Decrypt.headlines("<rss><channel>$items</channel></rss>", now)
        val news = MarketHeadline.latest(feed(item + item)).single()
        assertEquals("Bitcoin & ETH updates", news.title)
        assertTrue(news.mentions(listOf(Asset.Bitcoin)))
        assertFalse(news.mentions(listOf(Asset.Sol)))
        for ((before, after) in listOf("https:" to "swapper-ios:", "decrypt.co" to "decrypt.co.example.org",
            "decrypt.co" to "decrypt.co@other.test", "market" to "market?redirect=foo",
            "2026" to "2027", "2026" to "2024", "Bitcoin & ETH" to "<script>"))
            assertTrue(after, feed(item.replace(before, after)).isEmpty())
        assertThrows(IllegalArgumentException::class.java) { feed("<!DOCTYPE rss>$item") }
    }

    @Test fun feedsFailIndependentlyAndDoNotCacheAnErrorAsMarketData() = runBlocking {
        var time = now
        var calls = 0
        var deskAvailable = false
        val client = IntelClient(fetch = { url ->
            when (URI(url).host) {
                "decrypt.co" -> {
                    check(!deskAvailable)
                    "<rss><channel>$item</channel></rss>"
                }
                "www.coindesk.com" -> {
                    check(deskAvailable)
                    val story = item.replace("decrypt.co/12345", "www.coindesk.com/markets/2026/01/02").replace("Bitcoin & ETH", "Solana")
                    "<rss><channel>$story</channel></rss>"
                }
                "api.alternative.me" -> {
                    check(++calls != 1)
                    mood
                }
                else -> error("timeout")
            }
        }, now = { time })
        val news = client.load(BoardSection.News)?.content as IntelContent.News
        assertEquals(listOf(NewsSource.CoinDesk), news.missing)
        assertEquals(1, news.items.size)
        deskAvailable = true
        time = time.plusSeconds(60)
        val recovered = client.load(BoardSection.News)?.content as IntelContent.News
        assertTrue(recovered.missing.isEmpty())
        assertEquals(2, recovered.items.size)
        assertEquals(now, recovered.items.single { it.source == NewsSource.Decrypt }.checked)
        assertEquals(time, recovered.items.single { it.source == NewsSource.CoinDesk }.checked)
        assertNull(client.load(BoardSection.Sentiment))
        client.load(BoardSection.Sentiment)
        time = time.plusSeconds(292)
        val partial = client.load(BoardSection.News)?.content as IntelContent.News
        assertEquals(listOf(NewsSource.Decrypt), partial.missing)
        assertEquals(NewsSource.CoinDesk, partial.items.single().source)
        val cached = client.load(BoardSection.Sentiment)
        assertEquals(8_000L, cached?.millisToRefresh(time))
        assertEquals(2, calls)
        time = time.plusSeconds(8)
        client.load(BoardSection.Sentiment)
        assertEquals(3, calls)
    }

    @Test fun boardBriefNeverRanksAnIncompleteOrRoundedTie() {
        val board = MarketBoard()
        val rows = board.assets.zip(listOf("100.001", "100.002", "87")).map { (asset, last) ->
            val history = listOf(MarketPoint(now.minusSeconds(86_400), BigDecimal("100")), MarketPoint(now.minusSeconds(100), BigDecimal("90")))
            requireNotNull(PulseReading.create(asset, history, MarketPoint(now, BigDecimal(last)), PulsePeriod.Day, now))
        }
        assertTrue(PulseReading.boardBrief(board, rows.take(2)).contains("No comparison"))
        assertTrue(PulseReading.boardBrief(board, rows).startsWith("2 markets"))
        assertTrue(PulseReading.boardBrief(board.copy(lens = PulseLens.Dip), rows).startsWith("SOL"))
    }
}
