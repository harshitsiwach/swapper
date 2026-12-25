package com.swapper.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.time.Instant
import java.time.temporal.ChronoUnit

internal const val strategyKey = "strategies-v1"
internal const val strategyFile = "swappy-$strategyKey.json"
internal const val strategyStorageLimit = 512 * 1024

internal interface StrategyPrices {
    suspend fun history(asset: Asset, period: PulsePeriod): List<MarketPoint>
    suspend fun rates(): MarketRates
}

internal object CoinbaseStrategyPrices : StrategyPrices {
    override suspend fun history(asset: Asset, period: PulsePeriod) = PriceHistory.series(asset, period).points
    override suspend fun rates() = MarketRates.fetch()
}

internal class StrategyLibrary(
    private val files: DeskStorage, private val prices: StrategyPrices,
    private val now: () -> Instant = Instant::now
) {
    private val lock = Mutex()
    private var raw: String? = null
    var tracks by mutableStateOf<List<StrategyTrack>?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    suspend fun restore() = lock.withLock {
        try {
            val saved = files.read(strategyKey)
            tracks = withContext(Dispatchers.Default) { decode(saved) }
            raw = saved
            error = null
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            error = "Cannot verify My copies. Check storage and reopen. No records were replaced."
        }
    }

    private fun newTrack(plan: PracticeStrategy) = StrategyTrack(plan, now().truncatedTo(ChronoUnit.MILLIS))

    suspend fun save(plan: PracticeStrategy, replacing: String? = null): Boolean {
        val current = tracks ?: return false
        if (current.any { it.plan.code == plan.code } || (replacing == null && current.size >= limit) ||
            (replacing != null && current.none { it.plan.code == replacing })) return false
        return write(current, listOf(newTrack(plan)) + current.filterNot { it.plan.code == replacing })
    }

    suspend fun begin(code: String): Boolean {
        val current = tracks ?: return false
        val older = current.singleOrNull { it.plan.code == code && it.since == null } ?: return false
        return write(current, current.map { if (it == older) newTrack(it.plan) else it })
    }

    suspend fun remove(code: String): Boolean {
        val current = tracks ?: return false
        if (current.none { it.plan.code == code }) return false
        return write(current, current.filterNot { it.plan.code == code })
    }

    private suspend fun write(previous: List<StrategyTrack>, next: List<StrategyTrack>): Boolean = lock.withLock {
        if (previous !== tracks || error != null) return@withLock false
        try {
            val encoded = withContext(Dispatchers.Default) { encode(next) }
            files.write(strategyKey, raw, encoded)
            raw = encoded
            tracks = next
            true
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            error = "Copies changed or could not be saved. Check storage and reopen My copies."
            false
        }
    }

    // Fetch outside the write lock so a slow response cannot undo an edit or deletion.
    suspend fun refresh(only: String? = null): Boolean = coroutineScope {
        val previous = tracks ?: return@coroutineScope false
        val rows = previous.filter { it.since != null && (only == null || only == it.plan.code) }
        if (rows.isEmpty() || error != null) return@coroutineScope true
        val checked = now()
        val rates = async { if (rows.any { checked < it.end }) available { prices.rates() } else null }
        val histories = rows.filter {
            checked >= (it.samples.lastOrNull()?.time ?: it.since!!).plus(it.plan.spacing)
        }.map { it.plan.asset to it.plan.period }.distinct().associateWith { (asset, period) ->
            async { available { prices.history(asset, period) } }
        }
        val snapshot = rates.await()
        val series = histories.mapValues { it.value.await() }
        // Compare the feed and clock at full precision before storing millisecond timestamps.
        val received = now()
        val time = received.truncatedTo(ChronoUnit.MILLIS)
        var complete = series.values.none { it.isNullOrEmpty() }
        val next = previous.map { item ->
            if (item !in rows) return@map item
            val points = series[item.plan.asset to item.plan.period].orEmpty()
            val spot = snapshot?.point(item.plan.asset, received)?.takeIf { it.time >= received.minusSeconds(60) }
                ?.let { it.copy(time = it.time.truncatedTo(ChronoUnit.MILLIS)) }
            if (time < item.end && spot == null) complete = false
            item.updated(points, spot, time)
        }
        ensureActive()
        if (previous === tracks && next != previous && !write(previous, next)) return@coroutineScope false
        complete
    }

    companion object {
        const val limit = 12

        private fun MarketPoint.encodePoint() = buildJsonObject {
            put("time", time.toEpochMilli())
            put("value", value.wire())
        }

        private fun encode(items: List<StrategyTrack>) = buildJsonArray {
            for (item in items) {
                if (item.since == null) add(item.plan.code)
                else addJsonObject {
                    put("code", item.plan.code)
                    put("since", item.since.toEpochMilli())
                    putJsonArray("samples") { item.samples.forEach { add(it.encodePoint()) } }
                    put("mark", item.mark?.encodePoint() ?: JsonNull)
                }
            }
        }.toString()

        fun decode(raw: String?): List<StrategyTrack> {
            if (raw == null) return emptyList()
            require(raw.toByteArray().size in 1..strategyStorageLimit)
            val rows = Json.parseToJsonElement(raw).jsonArray
            require(rows.size <= limit)
            val seen = mutableSetOf<String>()
            fun point(p: JsonElement) = p.jsonObject.run { MarketPoint(Instant.ofEpochMilli(long("time")), positive("value")) }
            return rows.map { row ->
                val code = if (row is JsonPrimitive) row.strictText() else row.jsonObject.text("code")
                val plan = PracticeStrategy.parse(code)
                require(plan.code == code && seen.add(code))
                // Code-only copies have no trustworthy date. Wait for an explicit start.
                if (row is JsonPrimitive) StrategyTrack(plan, null)
                else row.jsonObject.run {
                    val samples = array("samples")
                    require(samples.size <= 400)
                    StrategyTrack(plan, Instant.ofEpochMilli(long("since")), samples.map(::point),
                        getValue("mark").takeUnless { it == JsonNull }?.let(::point))
                }
            }
        }
    }
}
