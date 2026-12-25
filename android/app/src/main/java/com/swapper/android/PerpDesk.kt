package com.swapper.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonNull

internal enum class PerpMode {
    Paper, Autopilot, Testnet, Live;
    val wallet get() = this == Testnet || this == Live
    val net get() = if (this == Testnet) PerpNet.Testnet else PerpNet.Mainnet
}

// Scoped to one visible screen. The virtual ledgers have no access to a signer
// or the exchange endpoint, and no pending signal is re-armed by a restore.
internal class PaperDesk(
    private val mode: PerpMode, private val storage: DeskStorage, private val feed: PerpFeed,
    private val active: () -> Boolean, private val now: () -> Long = System::currentTimeMillis
) {
    private val key = if (mode == PerpMode.Paper) perpBookKey else pilotKey
    private val lock = Mutex()
    private var raw: String? = null
    var ready by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var book by mutableStateOf(VirtualBook())
        private set
    var pilot by mutableStateOf<PilotRun?>(null)
        private set
    var review by mutableStateOf<PerpQuote?>(null)
        private set
    var filling by mutableStateOf(false)
        private set

    suspend fun restore() {
        require(!mode.wallet)
        try {
            raw = storage.read(key)
            currentCoroutineContext().ensureActive()
            raw?.takeUnless { it == JsonNull.toString() && mode == PerpMode.Autopilot }?.let {
                if (mode == PerpMode.Paper) book = VirtualBook.decode(perpDocument(it))
                else pilot = PilotRun.decode(perpDocument(it))
            }
            ready = true
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            error = invalidHistory
        }
    }

    suspend fun savedRules(): List<PracticeStrategy> {
        require(mode == PerpMode.Autopilot)
        val raw = storage.read(strategyKey)
        return withContext(Dispatchers.Default) {
            StrategyLibrary.decode(raw).map { it.plan }
        }
    }

    private suspend fun commit(next: VirtualBook = book, run: PilotRun? = pilot) {
        currentCoroutineContext().ensureActive()
        perpCheck(ready && active(), invalidHistory)
        val text = if (mode == PerpMode.Paper) next.encode().toString() else (run?.encode() ?: JsonNull).toString()
        try {
            if (text != raw) storage.write(key, raw, text)
        } catch (e: Exception) {
            currentCoroutineContext().ensureActive()
            ready = false
            error = invalidHistory
            throw PerpError(invalidHistory)
        }
        raw = text
        book = next
        pilot = run
    }

    suspend fun observe(s: PerpSnapshot?) = lock.withLock {
        if (!ready || !active() || review != null || filling) return@withLock
        if (mode == PerpMode.Paper) {
            if (s != null && book.positions.isNotEmpty()) {
                val next = book.settle(s.markets, now())
                if (next != book) commit(next)
            }
        } else pilot?.takeIf { it.status == PilotStatus.Watching }?.let {
            val next = if (s == null) it.pause(now(), "Prices interrupted. Resume on a fresh book.") else it.advance(s, now())
            if (next !== it) commit(run = next)
        }
    }

    suspend fun changePilot(update: (PilotRun?) -> PilotRun?) = lock.withLock {
        require(mode == PerpMode.Autopilot)
        commit(run = update(pilot))
    }

    suspend fun reset() = lock.withLock {
        require(mode == PerpMode.Paper && !filling && review == null)
        commit(VirtualBook())
    }

    fun review(quote: PerpQuote?) {
        if (ready && mode == PerpMode.Paper && !filling && active()) review = quote
    }

    suspend fun confirm(quote: PerpQuote) = lock.withLock {
        if (!ready || review !== quote || filling || !active()) return@withLock
        review = null
        filling = true
        try {
            var next = book
            try {
                delay(500)
                val fresh = feed.snapshot(PerpNet.Mainnet, quote.row.coin, now)
                val time = now()
                next = next.settle(fresh.markets, time)
                perpCheck(fresh.depth.time > quote.time, "No newer book. Review again.")
                next = next.fill(quote.reprice(fresh, time), time)
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                next = next.note(now(), "Paper order skipped. ${e.perpMessage()}")
            }
            commit(next)
        } finally { filling = false }
    }
}
