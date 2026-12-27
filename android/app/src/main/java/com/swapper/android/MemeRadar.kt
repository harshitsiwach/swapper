package com.swapper.android

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.*
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Duration
import java.time.Instant
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Mints are public identifiers. Discovery never extends the swap asset registry.
internal object Radar {
    const val KEY = "swapper.radar.v1"
    const val LIMIT = 12
    val sizes = listOf(10, 25, 100)
    val usd = WalletBalances.token(Asset.SolUSD)
    val programs = mapOf(
        "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA" to "spl-token",
        "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb" to "spl-token-2022"
    )
    private val ticker = Regex("""\$?[a-zA-Z][a-zA-Z0-9._-]{0,11}""")
    private val tokenName = Regex("""[a-zA-Z0-9._-]+(?: [a-zA-Z0-9._-]+){0,3}""")

    fun mint(id: String): Boolean {
        if (id == usd || id.length !in 32..44) return false
        val decoded = AddressQR.base58(id) ?: return false
        return decoded.size == 32 && decoded.any { it != 0.toByte() } && base58String(decoded) == id
    }

    fun query(raw: String): String? {
        val value = raw.trim()
        if (mint(value)) return value
        if (value.startsWith("name:", ignoreCase = true)) {
            val name = value.drop(5).trim()
            return if (name.length <= 31 && tokenName.matches(name)) "name:$name" else null
        }
        return value.takeIf(ticker::matches)?.removePrefix("$")?.uppercase()
    }

    fun valid(ids: List<String>) = ids.size <= LIMIT && ids.all(::mint) && ids.distinct().size == ids.size

    fun validUnits(value: String) = value.length in 1..20 && value != "0" && value.toULongOrNull()?.toString() == value

    fun saved(raw: String?): List<String>? {
        if (raw == null) return emptyList()
        if (raw.length > 1024) return null
        return runCatching { Json.parseToJsonElement(raw).jsonArray.map { it.strictText() }.takeIf(::valid) }.getOrNull()
    }

    fun percent(value: BigDecimal?, signed: Boolean = true): String {
        if (value == null) return "Unknown"
        val sign = if (value.signum() < 0) "-" else if (value.signum() > 0 && signed) "+" else ""
        val magnitude = value.abs().setScale(2, RoundingMode.HALF_UP)
        return sign + if (value.signum() != 0 && magnitude.signum() == 0) "<0.01%" else "${magnitude.wire()}%"
    }
}

internal sealed class RadarFeed(val title: String, val tab: Int) {
    data object Recent : RadarFeed("Newest pools", 0)
    data object Graduated : RadarFeed("Graduated in 7d", 1)
    data object Older : RadarFeed("Pools 30 days or older", 2)
    data object Trending : RadarFeed("Trending over 1h", 3)
    data class Saved(val ids: List<String>) : RadarFeed("Saved mints", 4)
    data object Paper : RadarFeed("Paper exit watch", 5)
    data class Search(val query: String) : RadarFeed("Exact matches", -1)

    val discovery get() = this == Recent || this == Graduated || this == Older || this == Trending

    val path: String? get() = when (this) {
        Paper -> null
        Recent -> "/tokens/v2/recent?limit=30"
        Graduated, Older -> "/tokens/v2/toptraded/24h?limit=100"
        Trending -> "/tokens/v2/toptrending/1h?limit=60"
        is Saved -> if (ids.isNotEmpty() && Radar.valid(ids)) "/tokens/v2/search?query=${ids.joinToString(",")}" else null
        is Search -> if (Radar.query(query) == query) {
            "/tokens/v2/search?query=${query.removePrefix("name:").replace(" ", "%20")}"
        } else null
    }

    fun rows(raw: String, checked: Instant): List<RadarToken> {
        require(path != null)
        val rows = Json.parseToJsonElement(raw).jsonArray
        require(rows.size <= 100)
        val matches = linkedMapOf<String, RadarToken>()
        for (row in rows) {
            if (row !is JsonObject) continue
            val token = RadarToken.parse(row, checked) ?: continue
            val keep = when (this) {
                is Saved -> token.id in ids
                is Search -> when {
                    Radar.mint(query) -> token.id == query
                    query.startsWith("name:") -> token.name?.uppercase() == query.drop(5).uppercase()
                    else -> token.symbol.removePrefix("$").uppercase() == query
                }
                else -> token.launchpad != null || (row["tags"] as? JsonArray)?.contains(JsonPrimitive("meme")) == true
            }
            if (!keep) continue
            if (this == Older && (token.stale(checked) || token.pool == null ||
                    token.pool > checked.minus(Duration.ofDays(30)))) continue
            if (this == Graduated && (token.stale(checked) || token.graduated == null ||
                    token.graduated < checked.minus(Duration.ofDays(7)))) continue
            matches.putIfAbsent(token.id, token)
        }
        return when (this) {
            is Saved -> ids.mapNotNull(matches::get)
            Graduated -> matches.values.sortedByDescending { it.graduated }
            else -> matches.values.toList()
        }
    }
}

internal data class RadarToken(
    val id: String, val program: String, val symbol: String, val name: String?, val launchpad: String?, val decimals: Int,
    val checked: Instant, val updated: Instant?, val pool: Instant?, val created: Instant?, val graduated: Instant?,
    val firstPoolId: String?, val graduatedPoolId: String?,
    val price: BigDecimal?, val liquidity: BigDecimal?, val move: BigDecimal?, val volume: BigDecimal?,
    val concentration: BigDecimal?, val score: BigDecimal?, val holders: Long?, val buys: Long?, val sells: Long?,
    val mintControl: String, val freezeControl: String, val verified: Boolean?, val flagged: Boolean,
    val cap: BigDecimal?, val creator: BigDecimal?
) {
    fun stale(now: Instant) = updated == null || updated > now || updated <= now.minusSeconds(300)

    fun current(now: Instant) = if (!stale(now)) this else copy(
        pool = null, created = null, graduated = null, firstPoolId = null, graduatedPoolId = null, cap = null, creator = null,
        price = null, liquidity = null, move = null, volume = null, buys = null, sells = null,
        holders = null, concentration = null, score = null, mintControl = "Unknown", freezeControl = "Unknown", verified = null
    )

    fun age(now: Instant, date: Instant? = pool): String {
        val minutes = Duration.between(date ?: return "Unknown", now).toMinutes()
        return when {
            minutes < 1 -> "<1m"
            minutes < 60 -> "${minutes}m"
            minutes < 1440 -> "${minutes / 60}h"
            else -> "${minutes / 1440}d"
        }
    }

    companion object {
        private val maximum = BigDecimal("1E18")
        private val hundred = BigDecimal("100")
        private val decimal = Regex("""-?\d{1,18}(?:\.\d{1,36})?(?:[eE][+-]?\d{1,2})?""")
        private fun JsonObject.string(key: String) = (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content
        private fun JsonObject.numeric(key: String) = (get(key) as? JsonPrimitive)?.takeUnless { it.isString }?.content
        private fun JsonObject.count(key: String) = numeric(key)?.toLongOrNull()?.takeIf { it in 0..999_999_999_999L }
        private fun JsonObject.number(key: String, signed: Boolean = false): BigDecimal? {
            val text = numeric(key)?.takeIf(decimal::matches) ?: return null
            return text.toBigDecimalOrNull()?.takeIf { (signed || it.signum() >= 0) && it.abs() < maximum }
        }

        fun parse(row: JsonObject, checked: Instant): RadarToken? {
            val id = row.string("id")?.takeIf(Radar::mint) ?: return null
            val program = row.string("tokenProgram")?.takeIf { it in Radar.programs } ?: return null
            val symbol = row.string("symbol")?.intelLabel(18) ?: return null
            val decimals = row.count("decimals")?.takeIf { it <= 18 }?.toInt() ?: return null
            val hour = row["stats1h"] as? JsonObject
            val audit = row["audit"] as? JsonObject
            fun time(text: String?, limit: Instant?): Instant? {
                if (limit == null || text == null || text.length !in 20..30 || !text.endsWith("Z")) return null
                return runCatching { Instant.parse(text) }.getOrNull()?.takeIf {
                    it > Instant.EPOCH && it <= limit && it.toString().take(19) == text.take(19)
                }
            }
            fun authority(key: String): String {
                val disabled = audit?.get(key + "Disabled")
                if (!row.string(key).isNullOrEmpty() || disabled == JsonPrimitive(false)) return "Active"
                return if (disabled == JsonPrimitive(true)) "Disabled" else "Unknown"
            }
            val buy = hour?.number("buyVolume")
            val sell = hour?.number("sellVolume")
            val launchpad = row.string("launchpad")?.intelLabel(32)
            val updated = time(row.string("updatedAt"), checked)
            val first = row["firstPool"] as? JsonObject
            val pool = time(first?.string("createdAt"), updated)
            fun poolId(value: String?) = value?.takeIf { it != id && Radar.mint(it) }
            val address = poolId(row.string("graduatedPool"))
            val graduated = time(row.string("graduatedAt"), updated)?.takeIf {
                launchpad != null && pool != null && it >= pool && address != null
            }
            return RadarToken(id, program, symbol, row.string("name")?.intelLabel(64),
                launchpad, decimals, checked, updated, pool, time(row.string("createdAt"), updated), graduated,
                poolId(first?.string("id")).takeIf { pool != null }, address.takeIf { graduated != null },
                row.number("usdPrice"), row.number("liquidity"), hour?.number("priceChange", signed = true),
                if (buy != null && sell != null) buy + sell else null,
                audit?.number("topHoldersPercentage")?.takeIf { it <= hundred },
                row.number("organicScore")?.takeIf { it <= hundred }, row.count("holderCount"),
                hour?.count("numBuys"), hour?.count("numSells"), authority("mintAuthority"), authority("freezeAuthority"),
                row.numeric("isVerified")?.toBooleanStrictOrNull(), audit?.containsKey("isSus") == true,
                row.number("mcap"), audit?.number("devBalancePercentage")?.takeIf { it <= hundred })
        }
    }
}

internal data class RadarExit(val mint: String, val size: Int, val units: String, val returned: String, val difference: String, val change: String,
                              val routes: String, val checked: Instant, val expires: Instant)

internal class RadarError(message: String) : IOException(message)
internal fun Throwable.radarMessage() = if (this is RadarError) message!! else
    "Could not load Jupiter data. Check your connection and retry."

private val radarHttp by lazy {
    OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
        .retryOnConnectionFailure(false).callTimeout(12, TimeUnit.SECONDS).build()
}

private suspend fun readRadar(request: Request.Builder, source: String, limit: Long): String = suspendCancellableCoroutine { result ->
    val call = radarHttp.newCall(request.header("Cache-Control", "no-store").build())
    result.invokeOnCancellation { call.cancel() }
    call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = result.resumeWithException(e)
        override fun onResponse(call: Call, response: Response) {
            try {
                val data = response.use {
                    if (it.code == 429) throw RadarError("$source is rate limiting requests. Wait a minute before retrying.")
                    val bytes = it.body.source()
                    require(it.code == 200 && it.body.contentLength() <= limit && !bytes.request(limit + 1))
                    bytes.readByteArray().decodeToString(throwOnInvalidSequence = true)
                }
                result.resume(data)
            } catch (e: Exception) { result.resumeWithException(e) }
        }
    })
}

private suspend fun readJupiter(url: String) = readRadar(Request.Builder().url(url), "Jupiter", 512_000)

private suspend fun readSolana(body: String) = readRadar(Request.Builder().url("https://api.mainnet-beta.solana.com/")
    .post(body.toRequestBody("application/json".toMediaType())), "Solana", 64_000)

internal class RadarClient(private val intervalMs: Long = 2100, private val now: () -> Instant = Instant::now,
                           private val solana: suspend (String) -> String = ::readSolana,
                           private val fetch: suspend (String) -> String = ::readJupiter) {
    private val gate = Mutex()
    private var next = 0L
    private var limited: RadarError? = null

    // Token feeds and both price legs share Jupiter's keyless allowance.
    private suspend fun read(path: String): String = gate.withLock {
        val wait = next - System.nanoTime() / 1_000_000
        if (wait > 0) limited?.let { throw it }
        delay(wait)
        currentCoroutineContext().ensureActive()
        limited = null
        next = System.nanoTime() / 1_000_000 + intervalMs
        try {
            fetch("https://api.jup.ag$path").also { currentCoroutineContext().ensureActive() }
        } catch (limit: RadarError) {
            limited = limit
            next = System.nanoTime() / 1_000_000 + 60_000
            throw limit
        }
    }

    suspend fun load(feed: RadarFeed) = withContext(Dispatchers.Default) {
        feed.rows(read(requireNotNull(feed.path)), now())
    }

    suspend fun shield(token: RadarToken) = withTimeout(12_000) {
        withContext(Dispatchers.Default) { RadarShield.check(token, now, solana) }
    }

    private suspend fun leg(from: String, to: String, units: String, label: String): Pair<String, String> {
        try {
            // Omit taker. Even an unsigned transaction is not a read-only quote.
            val raw = read("/swap/v2/order?inputMint=$from&outputMint=$to&amount=$units")
            val q = Json.parseToJsonElement(raw).jsonObject
            require(q.text("inputMint") == from && q.text("outputMint") == to && q.text("inAmount") == units)
            require(q.text("mode") == "ultra" && q.text("swapMode") == "ExactIn" && q["transaction"] == JsonNull)
            require(listOf("error", "errorCode").all { it !in q || q[it] == JsonNull })
            val out = q.text("outAmount")
            val router = q.text("router")
            require(Radar.validUnits(out))
            require(router in setOf("metis", "jupiterz", "dflow", "okx"))
            return out to router
        } catch (failure: Exception) {
            currentCoroutineContext().ensureActive()
            if (failure is RadarError) throw failure
            throw RadarError("No verified $label quote. The return is unknown, not zero.")
        }
    }

    suspend fun preview(mint: String, size: Int): RadarExit {
        require(Radar.mint(mint) && size in Radar.sizes)
        val start = now()
        val places = Asset.SolUSD.decimals
        val input = size.toBigDecimal()
        val (tokens, first) = leg(Radar.usd, mint, input.movePointRight(places).toPlainString(), "entry")
        return quoteReturn(mint, size, tokens, start, start.plusSeconds(30), first)
    }

    suspend fun paperExit(position: RadarPosition): RadarExit {
        val start = now()
        require(position.valid && position.opened <= start)
        val token = load(RadarFeed.Search(position.mint)).singleOrNull()
        if (token == null || token.id != position.mint || token.program != position.program ||
            token.decimals != position.decimals || token.flagged || token.updated == null || token.stale(now())) {
            throw RadarError("Mint data is missing, changed, stale or flagged. Exit unknown.")
        }
        val reading = shield(token)
        val current = now()
        val expires = minOf(start.plusSeconds(30), token.updated.plusSeconds(300), reading.at.plusSeconds(300))
        if (reading.blocked != null || reading.conflict(token) || reading.stale(current) ||
            token.stale(current) || current < start || current >= expires) {
            throw RadarError("Shield could not confirm the mint for this paper position. Exit unknown.")
        }
        return quoteReturn(position.mint, position.size, position.units, current, expires)
    }

    private suspend fun quoteReturn(mint: String, size: Int, tokens: String, start: Instant, expires: Instant,
                                    first: String? = null): RadarExit {
        val (back, last) = leg(mint, Radar.usd, tokens, "return")
        val checked = now()
        if (checked < start || checked >= expires) throw RadarError("Preview expired. Check again for new prices.")
        val returned = back.toBigDecimal().movePointLeft(Asset.SolUSD.decimals)
        val input = size.toBigDecimal()
        val diff = returned - input
        return RadarExit(mint, size, tokens, returned.wire(), (if (diff.signum() > 0) "+" else "") + diff.wire(),
            Radar.percent(diff.movePointRight(2).divide(input)), if (first == null) last else "$first / $last", checked, expires)
    }

    companion object { val shared = RadarClient() }
}
