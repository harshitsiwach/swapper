package com.swapper.android

import android.util.AtomicFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.io.File
import java.math.BigDecimal
import java.math.RoundingMode

internal const val perpBookKey = "paper-v1"
internal const val pilotKey = "pilot-v1"
internal const val perpStorageLimit = 96 * 1024
internal const val invalidHistory = "Cannot verify local history. Check device storage and reopen Perps."

internal interface DeskStorage {
    suspend fun read(key: String): String?
    suspend fun write(key: String, previous: String?, next: String)
}

// Separate, bounded files under noBackupFilesDir. A stale screen must not replace
// another screen's newer ledger or clear an uncertain wallet action.
internal class DeskFiles(private val directory: File) : DeskStorage {
    private companion object { val lock = Mutex() }

    private fun file(key: String): AtomicFile {
        require(key.matches(Regex("[a-z0-9-]{1,80}")))
        return AtomicFile(File(directory, if (key == strategyKey) strategyFile else "perps-$key.json"))
    }

    private fun limit(file: AtomicFile) = if (file.baseFile.name == strategyFile) strategyStorageLimit else perpStorageLimit

    private fun load(file: AtomicFile): String? {
        if (!file.baseFile.exists()) return null
        perpCheck(file.baseFile.length() in 1..limit(file).toLong(), invalidHistory)
        return file.readFully().decodeToString(throwOnInvalidSequence = true)
    }

    override suspend fun read(key: String) = withContext(Dispatchers.IO) {
        lock.withLock { load(file(key)) }
    }

    override suspend fun write(key: String, previous: String?, next: String) = withContext(Dispatchers.IO) {
        lock.withLock {
            val file = file(key)
            val bytes = next.toByteArray()
            perpCheck(bytes.size in 1..limit(file) && load(file) == previous, invalidHistory)
            val out = file.startWrite()
            try {
                out.write(bytes)
                out.fd.sync()
                file.finishWrite(out)
            } catch (e: Exception) {
                file.failWrite(out)
                throw PerpError(invalidHistory)
            }
            perpCheck(load(file) == next, invalidHistory)
        }
    }
}

internal fun perpDocument(raw: String): JsonObject {
    require(raw.toByteArray().size in 1..perpStorageLimit)
    return Json.parseToJsonElement(raw).jsonObject
}

internal data class PaperPosition(
    val coin: String, val side: PerpSide, val leverage: Int, val max: Int, val opened: Long, val last: Long,
    val size: BigDecimal, val entry: BigDecimal, val margin: BigDecimal, val funding: BigDecimal, val fees: BigDecimal
) {
    val collateral get() = margin + funding
    private val sign get() = if (side == PerpSide.Long) BigDecimal.ONE else -BigDecimal.ONE
    fun pnl(mark: BigDecimal) = ((mark - entry) * size * sign).down()
    val liquidation: BigDecimal get() {
        val m = (2 * max).toBigDecimal()
        return ((entry * size - sign * collateral) * m).divide((m - sign) * size, 18, RoundingMode.DOWN).max(BigDecimal.ZERO)
    }
    fun near(mark: BigDecimal) = if (side == PerpSide.Long) mark <= liquidation * BigDecimal("1.05")
        else mark >= liquidation * BigDecimal("0.95")
    fun close(snapshot: PerpSnapshot, now: Long): PerpQuote {
        require(coin == snapshot.row.coin && snapshot.row.net == PerpNet.Mainnet)
        return snapshot.ticket(PerpInput(side, leverage = leverage), now, size)
    }
    fun encode() = buildJsonObject {
        put("coin", coin); put("side", side.name); put("leverage", leverage); put("max", max)
        put("opened", opened); put("last", last); put("size", size.wire()); put("entry", entry.wire())
        put("margin", margin.wire()); put("funding", funding.wire()); put("fees", fees.wire())
    }
    companion object {
        fun decode(data: JsonObject) = data.run {
            PaperPosition(text("coin"), PerpSide.valueOf(text("side")), int("leverage"), int("max"), long("opened"),
                long("last"), positive("size"), positive("entry"), positive("margin"), num("funding"), num("fees"))
        }.also {
            require(it.coin.matches(perpName) && it.leverage in perpLeverage && it.max in it.leverage..100 &&
                it.opened in 1..it.last && it.last < 8_640_000_000_000_000L && it.collateral.signum() > 0 &&
                it.fees.signum() >= 0 && it.size.scale() <= 6)
        }
    }
}

internal fun PerpQuote.position(now: Long) = PaperPosition(row.coin, side, leverage, row.max, now, now,
    size, price, margin, BigDecimal.ZERO, fee)

internal data class PerpNote(val time: Long, val text: String)
internal data class VirtualBook(
    val cash: BigDecimal = 10000.toBigDecimal(), val positions: List<PaperPosition> = emptyList(),
    val log: List<PerpNote> = emptyList()
) {
    fun note(time: Long, text: String) = copy(log = listOf(PerpNote(time, text)) + log.take(79))
    fun held(coin: String) = positions.firstOrNull { it.coin == coin }
    fun equity(markets: Map<String, PerpMarket>, now: Long): BigDecimal? {
        var value = cash
        for (p in positions) {
            val row = markets[p.coin] ?: return null
            if (row.net != PerpNet.Mainnet || !freshPerp(row.checked, now)) return null
            value += maxOf(BigDecimal.ZERO, p.collateral + p.pnl(row.mark))
        }
        return value
    }

    fun settle(markets: Map<String, PerpMarket>, now: Long, includeFunding: Boolean = true): VirtualBook {
        var book = this
        for (p in positions) {
            val row = markets[p.coin] ?: continue
            val t = row.checked
            if (row.net != PerpNet.Mainnet || !freshPerp(t, now) || t <= p.last) continue
            var funding = p.funding
            if (includeFunding && t / 3_600_000 > p.last / 3_600_000) {
                if (t - p.last <= 30_000) {
                    val cost = (p.size * row.oracle * row.funding).down()
                    val payment = if (p.side == PerpSide.Long) -cost else cost
                    funding += payment
                    book = book.note(t, "${p.coin} hourly funding estimate ${payment.usd()}.")
                } else book = book.note(t, "${p.coin} funding skipped across a price gap.")
            }
            val updated = p.copy(last = t, funding = funding, max = row.max)
            val maintenance = (p.size * row.mark).divide((2 * row.max).toBigDecimal(), 18, RoundingMode.CEILING)
            book = if (updated.collateral.signum() <= 0 || updated.collateral + p.pnl(row.mark) <= maintenance) {
                book.copy(positions = book.positions - p).note(t,
                    "${p.coin} ${p.side} liquidated at ${row.mark.price()}. Lost ${p.margin.usd()} isolated margin.")
            } else book.copy(positions = book.positions.map { if (it.coin == p.coin) updated else it })
        }
        return book
    }

    fun fill(q: PerpQuote, now: Long, installment: Boolean = false): VirtualBook {
        perpCheck(q.row.net == PerpNet.Mainnet && freshPerp(q.time, now) && q.expires > now && q.rate == paperRate,
            "Paper price expired. Review again.")
        val coin = q.row.coin
        val p = held(coin)
        if (q.closing) {
            if (p == null || p.side != q.side || p.size != q.size || p.leverage != q.leverage)
                throw PerpError("Position changed. Review the close again.")
            val proceeds = maxOf(BigDecimal.ZERO, p.collateral + p.pnl(q.price) - q.fee)
            val net = proceeds - p.margin - p.fees
            return copy(cash = cash + proceeds, positions = positions - p)
                .note(now, "Closed $coin ${q.side} at ${q.price.price()}. Net ${net.usd()} after fees and observed funding.")
        }
        perpCheck(p == null || (installment && p.side == q.side && p.leverage == q.leverage), "Close the existing position first.")
        perpCheck(p != null || positions.size < 16, "Close a position to make space.")
        perpCheck(q.margin + q.fee <= cash, "Not enough free paper cash for margin and fees.")
        val added = q.position(now)
        val position = if (p == null) added else {
            val size = p.size + q.size
            val entry = (p.entry * p.size + q.price * q.size).divide(size, 18, RoundingMode.DOWN).stripTrailingZeros()
            added.copy(opened = p.opened, size = size.stripTrailingZeros(), entry = entry, margin = p.margin + q.margin,
                fees = p.fees + q.fee, funding = p.funding)
        }
        return copy(cash = cash - q.margin - q.fee, positions = listOf(position) + positions.filterNot { it.coin == coin })
            .note(now, "${if (p == null) "Opened" else "Added"} ${q.size.wire()} $coin ${q.side} at ${q.price.price()}. " +
                "${q.leverage}x isolated, ${q.fee.usd()} fee.")
    }

    fun encode() = buildJsonObject {
        put("cash", cash.wire())
        putJsonArray("positions") { positions.forEach { add(it.encode()) } }
        putJsonArray("log") { log.forEach { addJsonObject { put("time", it.time); put("text", it.text) } } }
    }

    companion object {
        fun decode(data: JsonObject): VirtualBook {
            val cash = data.num("cash")
            require(cash.signum() >= 0 && data.array("positions").size <= 16 && data.array("log").size <= 80)
            val positions = data.array("positions").map { PaperPosition.decode(it.jsonObject) }
            require(positions.distinctBy { it.coin }.size == positions.size)
            val log = data.array("log").map { item ->
                val json = item.jsonObject
                val text = json.text("text")
                val time = json.long("time")
                require(text.length in 1..360 && time in 1 until 8_640_000_000_000_000L)
                PerpNote(time, text)
            }
            return VirtualBook(cash, positions, log)
        }
    }
}
