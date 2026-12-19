package com.swapper.android

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import java.time.Duration
import java.time.Instant

internal data class ResearchQuery(
    val asset: Asset, val period: PulsePeriod = PulsePeriod.Week,
    val benchmark: Asset = if (asset == Asset.Bitcoin) Asset.Ether else Asset.Bitcoin
) {
    init {
        require(asset in PulseQuery.supported && benchmark in PulseQuery.supported && benchmark != asset)
    }
    val chain get() = when (asset) {
        Asset.Bitcoin, Asset.Ether, Asset.Sol -> asset.network
        Asset.Bnb -> "BSC"
        else -> null
    }

    suspend fun load(): ResearchReport = coroutineScope {
        val prices = async { loadPulse(listOf(asset, benchmark), period) }
        val sections = listOfNotNull(BoardSection.Volume, BoardSection.Sentiment, BoardSection.News,
            BoardSection.Ecosystem.takeIf { chain != null })
        val feeds = sections.map { section -> async { section to IntelClient.shared.load(section) } }.awaitAll().toMap()
        ResearchReport.build(this@ResearchQuery, prices.await(), feeds, Instant.now())
    }
}

// Export the same public observations that the user sees, not a second fetch,
// the prompt or anything from the swap model.
internal class ResearchReport private constructor(
    val query: ResearchQuery, val checked: Instant, val market: PulseReading?, val facts: List<Fact>,
    val missing: List<String>, val note: String?, val canExport: Boolean
) {
    data class Fact(val title: String, val body: String, val source: String, val url: String,
                    val checked: Instant, val published: Instant? = null)

    val providers = facts.map { it.source }.distinct().size
    val text get() = buildString {
        appendLine("SWAPPY RESEARCH / ${query.asset.ticker} / ${query.period.label}")
        appendLine("Comparison: ${query.benchmark.ticker}")
        appendLine("Snapshot: $checked / $providers ${if (providers == 1) "provider" else "providers"} cited")
        appendLine(limits)
        if (missing.isNotEmpty()) appendLine("Unavailable: ${missing.joinToString()}")
        note?.let { appendLine(it) }
        facts.forEachIndexed { i, fact -> appendLine("\n${fact.title} [${i + 1}]\n${fact.body}") }
        appendLine("\nSOURCES")
        facts.forEachIndexed { i, fact ->
            append("[${i + 1}] ${fact.source} / checked ${fact.checked}")
            fact.published?.let { append(" / published $it") }
            appendLine("\n${fact.url}")
        }
        if (market != null) appendLine("Coinbase USD rates / checked ${market.last.time}\n${MarketRates.endpoint}")
    }

    companion object {
        const val limits = "Sampled USD references, not a forecast or a Rift quote. Headlines do not establish why a price moved. " +
            "Public feeds may be cached for up to five minutes."

        fun build(query: ResearchQuery, prices: PulseSnapshot, feeds: Map<BoardSection, IntelSample?>, now: Instant): ResearchReport {
            val facts = mutableListOf<Fact>()
            val missing = mutableListOf<String>()
            val symbol = query.asset.ticker
            val peer = query.benchmark.ticker
            val window = query.period.label
            fun row(asset: Asset) = prices.rows.singleOrNull {
                it.asset == asset && it.last.time == prices.checked && it.last.time <= now && it.last.time > now.minusSeconds(90) &&
                    it.historyChecked <= now && it.historyChecked > now.minusSeconds(300) &&
                    Duration.between(it.first.time, it.last.time).seconds >= query.period.seconds * 9 / 10 &&
                    it.first.time >= now.minusSeconds(query.period.seconds + 300)
            }
            val market = row(query.asset)
            val other = row(query.benchmark)
            if (market != null) {
                val recovery = if (market.recoveredDip) " The finish hides an earlier dip." else ""
                val body = "${market.first.price} to ${market.last.price} (${market.value(PulseLens.Move)}). " +
                    "Low ${market.low.price}, high ${market.high.price}. Biggest peak-to-trough drop: ${market.value(PulseLens.Dip)}.$recovery"
                facts += Fact("$symbol over $window", body, "Coinbase", PriceHistory.endpoint(query.asset, query.period), market.historyChecked)
                if (other != null) {
                    val comparison = "$peer changed ${other.value(PulseLens.Move)} over $window. Its largest dip was ${other.value(PulseLens.Dip)}. " +
                        "Returns compare endpoints; dips include the path in between."
                    facts += Fact("Against $peer", comparison, "Coinbase", PriceHistory.endpoint(query.benchmark, query.period), other.historyChecked)
                }
            } else missing += "Coinbase $symbol"
            if (other == null) missing += "Coinbase $peer"

            fun sample(section: BoardSection) = feeds[section]?.takeIf { it.checked <= now && it.checked > now.minus(IntelSample.lifetime) }
            val volume = sample(BoardSection.Volume)
            val traded = (volume?.content as? IntelContent.Amounts)?.values?.get(symbol)
            val hasVolume = traded != null && traded.signum() > 0
            if (hasVolume) {
                val body = "${IntelFigures.dollars(traded)} in $symbol over 24 hours. Reported turnover is not the liquidity available for a swap."
                facts += Fact("Trading volume", body, "CoinGecko", IntelFigures.volumeURL, volume.checked)
            } else missing += "CoinGecko $symbol volume"
            query.chain?.let { chain ->
                val network = sample(BoardSection.Ecosystem)
                val tvl = (network?.content as? IntelContent.Amounts)?.values?.get(chain)
                if (tvl != null && tvl.signum() > 0) {
                    val body = "${query.asset.network} has ${IntelFigures.dollars(tvl)} locked in DeFi. This is network TVL, not $symbol market cap."
                    facts += Fact("Network context", body, "DefiLlama", IntelFigures.chainsURL, network.checked)
                } else missing += "DefiLlama $chain TVL"
            }
            val sentiment = sample(BoardSection.Sentiment)
            val mood = (sentiment?.content as? IntelContent.Mood)?.value
            if (mood != null && mood.date <= now && mood.date > now.minusSeconds(129_600)) {
                val body = "Fear & Greed: ${mood.score}/100 (${mood.label}). This daily index covers Bitcoin only."
                facts += Fact("Bitcoin sentiment", body, "Alternative.me", "https://alternative.me/crypto/fear-and-greed-index/",
                    sentiment.checked, mood.date)
            } else missing += "Alternative.me"

            val headlines = sample(BoardSection.News)
            val news = headlines?.content as? IntelContent.News
            val counts = mutableMapOf<NewsSource, Int>()
            if (news != null) {
                missing += news.missing.map { it.label }.sorted()
                for (story in news.items) {
                    val count = counts[story.source] ?: 0
                    if (count >= 2 || story.source in news.missing || !story.source.allows(story.url) ||
                        !story.fresh(now) || !story.mentions(listOf(query.asset))) continue
                    val body = story.title + (story.author?.let { " / $it" } ?: "")
                    facts += Fact("In the news", body, story.source.label, story.url, story.checked, story.published)
                    counts[story.source] = count + 1
                }
            } else missing += NewsSource.entries.map { it.label }
            val note = if (news != null && counts.isEmpty()) "No $symbol titles in the available feeds over the last 72 hours." else null
            return ResearchReport(query, now, market, facts, missing, note, market != null || hasVolume || counts.isNotEmpty())
        }
    }
}
