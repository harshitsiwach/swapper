package com.swapper.android

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.io.ByteArrayOutputStream
import java.math.BigDecimal
import java.math.RoundingMode
import java.net.URL
import java.time.Duration
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import javax.net.ssl.HttpsURLConnection

internal fun String.intelLabel(limit: Int) = trim().replace(Regex("\\s+"), " ").takeIf { label ->
    label.length in 1..limit && label.none { it.isISOControl() || it.category == CharCategory.FORMAT || it == '<' || it == '>' }
}

private fun JsonObject.string(key: String) = (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content

internal data class BitcoinMood(val score: Int, val label: String, val date: Instant, val previous: Int?) {
    companion object {
        private fun JsonObject.score() = string("value")?.toIntOrNull()?.takeIf { it in 0..100 }
        private fun JsonObject.date() = string("timestamp")?.toLongOrNull()?.let(Instant::ofEpochSecond)

        fun parse(raw: String, now: Instant): BitcoinMood {
            val rows = Json.parseToJsonElement(raw).jsonObject.getValue("data").jsonArray
            val row = rows.first().jsonObject
            val score = requireNotNull(row.score())
            val date = requireNotNull(row.date())
            val label = requireNotNull(row.string("value_classification"))
            require(date <= now && date >= now.minusSeconds(129_600))
            require(label in listOf("Extreme Fear", "Fear", "Neutral", "Greed", "Extreme Greed"))
            val previous = (rows.getOrNull(1) as? JsonObject)?.takeIf { it.date() == date.minusSeconds(86_400) }
            return BitcoinMood(score, label, date, previous?.score())
        }
    }
}

// Search results are display-only. An external ticker cannot add a token to the registry.
internal data class SearchTrend(val id: String, val rank: Int, val name: String, val symbol: String) {
    companion object {
        fun parse(raw: String): List<SearchTrend> {
            val coins = Json.parseToJsonElement(raw).jsonObject.getValue("coins").jsonArray
            val trends = coins.mapNotNull { coin ->
                val item = coin.jsonObject.getValue("item").jsonObject
                val score = item.getValue("score").jsonPrimitive.takeUnless { it.isString }?.intOrNull
                    ?.takeIf { it in 0..4 } ?: return@mapNotNull null
                val id = item.string("id")?.takeIf { it.matches(Regex("[a-z0-9_-]{1,100}")) } ?: return@mapNotNull null
                val name = item.string("name")?.intelLabel(52) ?: return@mapNotNull null
                val symbol = item.string("symbol")?.intelLabel(14) ?: return@mapNotNull null
                SearchTrend(id, score + 1, name, symbol)
            }.sortedBy { it.rank }
            require(trends.isNotEmpty() && trends.distinctBy { it.id } == trends && trends.distinctBy { it.rank } == trends)
            return trends
        }
    }
}

internal object IntelFigures {
    const val volumeURL = "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&ids=bitcoin,ethereum,solana,binancecoin,usd-coin,tether"
    const val chainsURL = "https://api.llama.fi/v2/chains"
    val networks = listOf("Ethereum", "Solana", "BSC", "Base", "Arbitrum", "Bitcoin")
    private val coins = mapOf("bitcoin" to "BTC", "ethereum" to "ETH", "solana" to "SOL", "binancecoin" to "BNB",
        "usd-coin" to "USDC", "tether" to "USDT")
    private val scales = listOf(12 to "T", 9 to "B", 6 to "M", 3 to "K", 0 to "")

    // Use the original JSON number lexeme, not Android JSONObject's lossy Double.
    fun parse(raw: String, volume: Boolean, now: Instant): Map<String, BigDecimal> {
        val result = mutableMapOf<String, BigDecimal>()
        val seen = mutableSetOf<String>()
        for (element in Json.parseToJsonElement(raw).jsonArray) {
            val row = element as? JsonObject ?: continue
            val key = if (volume) {
                val ticker = coins[row.string("id")] ?: continue
                if (row.string("symbol")?.uppercase() != ticker) continue
                val date = runCatching { Instant.parse(row.string("last_updated")) }.getOrNull() ?: continue
                if (date > now || date < now.minusSeconds(1_800)) continue
                ticker
            } else row.string("name")?.takeIf { it in networks } ?: continue
            val rawValue = row[if (volume) "total_volume" else "tvl"] as? JsonPrimitive ?: continue
            if (rawValue.isString || rawValue.content.length > 48) continue
            val value = rawValue.content.toBigDecimalOrNull() ?: continue
            if (value.scale() !in -15..24 || value.signum() <= 0 || value > BigDecimal("1E15")) continue
            if (seen.add(key)) result[key] = value else result.remove(key)
        }
        require(result.isNotEmpty())
        return result
    }

    fun dollars(amount: BigDecimal): String {
        val (power, suffix) = scales.first { it.first == 0 || amount >= BigDecimal.ONE.scaleByPowerOfTen(it.first) }
        val rounded = amount.movePointLeft(power).setScale(2, RoundingMode.HALF_UP)
        return if (rounded.signum() == 0 && amount.signum() > 0) "<$0.01" else "$${rounded.stripTrailingZeros().toPlainString()}$suffix"
    }
}

internal sealed interface IntelContent {
    data class Mood(val value: BitcoinMood) : IntelContent
    data class Trends(val items: List<SearchTrend>) : IntelContent
    data class Amounts(val values: Map<String, BigDecimal>) : IntelContent
    data class News(val items: List<MarketHeadline>, val missing: List<NewsSource>) : IntelContent
}

internal data class IntelSample(val content: IntelContent, val checked: Instant) {
    fun isComplete(section: BoardSection, assets: List<Asset> = PulseQuery.supported): Boolean = when (content) {
        is IntelContent.Mood -> true
        is IntelContent.News -> content.items.isNotEmpty() && content.missing.isEmpty()
        is IntelContent.Trends -> content.items.size == 5
        is IntelContent.Amounts -> {
            val keys = if (section == BoardSection.Volume) assets.map { it.ticker } else IntelFigures.networks
            keys.all { it in content.values }
        }
    }

    // Switching boards must not restart the lifetime of a cached response.
    fun millisToRefresh(now: Instant) = Duration.between(now, checked.plus(lifetime)).toMillis()
        .coerceIn(1_000, lifetime.toMillis())

    companion object {
        val lifetime: Duration = Duration.ofMinutes(5)
    }
}

internal class IntelClient(
    private val fetch: suspend (String) -> String = ::readIntel,
    private val now: () -> Instant = Instant::now
) {
    private val cache = ConcurrentHashMap<BoardSection, IntelSample>()
    private var headlines = emptyMap<NewsSource, List<MarketHeadline>>()
    private val locks = BoardSection.entries.associateWith { Mutex() }

    suspend fun load(section: BoardSection): IntelSample? = locks.getValue(section).withLock {
        val time = now()
        cache[section]?.let { if (it.checked <= time && it.checked > time.minus(IntelSample.lifetime)) return@withLock it }
        cache.remove(section)
        val content = available { withContext(Dispatchers.Default) { read(section) } } ?: return@withLock null
        if (content is IntelContent.News) return@withLock IntelSample(content, headlines.values.flatten().minOf { it.checked })
        IntelSample(content, now()).also { if (it.isComplete(section)) cache[section] = it }
    }

    private suspend fun read(section: BoardSection): IntelContent = when (section) {
        BoardSection.Sentiment -> IntelContent.Mood(BitcoinMood.parse(fetch("https://api.alternative.me/fng/?limit=2"), now()))
        BoardSection.Trending -> IntelContent.Trends(SearchTrend.parse(fetch("https://api.coingecko.com/api/v3/search/trending")))
        BoardSection.Volume, BoardSection.Ecosystem -> {
            // The public request is identical for every board. Filter selections on device.
            val url = if (section == BoardSection.Volume) IntelFigures.volumeURL else IntelFigures.chainsURL
            IntelContent.Amounts(IntelFigures.parse(fetch(url), section == BoardSection.Volume, now()))
        }
        BoardSection.News -> coroutineScope {
            // Only refetch missing or expired publishers under the news section lock.
            val start = now()
            val results = NewsSource.entries.map { source ->
                async {
                    headlines[source]?.takeIf { items -> items.any { it.fresh(start) } }
                        ?: available { source.headlines(fetch(source.feed), now()) }.orEmpty()
                }
            }.awaitAll()
            val end = now()
            val stories = results.flatten().filter { it.fresh(end) }
            headlines = stories.groupBy { it.source }
            require(stories.isNotEmpty())
            IntelContent.News(MarketHeadline.latest(stories), NewsSource.entries.filterNot { it in headlines })
        }
    }

    companion object {
        val shared = IntelClient()
    }
}

private suspend fun readIntel(endpoint: String): String = withContext(Dispatchers.IO) {
    val connection = URL(endpoint).openConnection() as HttpsURLConnection
    try {
        connection.instanceFollowRedirects = false
        connection.useCaches = false
        connection.connectTimeout = 6_000
        connection.readTimeout = 8_000
        require(connection.responseCode == 200 && connection.contentLengthLong <= 256_000)
        connection.inputStream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                currentCoroutineContext().ensureActive()
                val count = input.read(buffer)
                if (count < 0) break
                require(output.size() + count <= 256_000)
                output.write(buffer, 0, count)
            }
            output.toByteArray().decodeToString(throwOnInvalidSequence = true)
        }
    } finally {
        connection.disconnect()
    }
}
