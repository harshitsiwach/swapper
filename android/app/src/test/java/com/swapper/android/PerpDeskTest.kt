package com.swapper.android

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class PerpDeskTest {
    private val records = mutableMapOf<String, String>()
    private val storage = object : DeskStorage {
        override suspend fun read(key: String) = records[key]
        override suspend fun write(key: String, previous: String?, next: String) {
            perpCheck(previous == records[key], invalidHistory)
            records[key] = next
        }
    }
    private val now = perpStart + 1000
    private val reads = mutableSetOf<String>()
    private val feed = PerpFeed { net, body ->
        assertEquals(PerpNet.Mainnet, net)
        assertFalse(body.containsKey("user"))
        val type = body.text("type")
        synchronized(reads) { reads.add(type) }
        Json.parseToJsonElement(when (type) {
            "metaAndAssetCtxs" -> """[{"collateralToken":0,"universe":[
                {"name":"SOL","szDecimals":2,"maxLeverage":20,"marginTableId":20}]},
                [{"midPx":"100","markPx":"100","oraclePx":"100","funding":"0.00001",
                "dayNtlVlm":"2000","openInterest":"5","prevDayPx":"100"}]]"""
            "l2Book" -> """{"coin":"SOL","time":$now,"levels":[[{"px":"99.99","sz":"2"}],[{"px":"100.02","sz":"2"}]]}"""
            else -> throw AssertionError("Unexpected network request")
        })
    }

    private suspend fun open(mode: PerpMode) = PaperDesk(mode, storage, feed, { true }, { now }).also { it.restore() }

    @Test fun onlyConfirmedOrdersReadNewPublicDepthAndOlderScreensCannotOverwriteHistory() = runBlocking {
        val first = open(PerpMode.Paper)
        val second = open(PerpMode.Paper)
        val s = paperTick()
        val snap = s.copy(markets = mapOf("SOL" to s.row.copy(id = 0)))
        val order = snap.ticket(PerpInput(), perpStart)
        first.review(order)
        first.review(null)
        first.confirm(order)
        assertTrue(reads.isEmpty() && records.isEmpty())
        first.review(order)
        first.confirm(order)
        assertEquals(setOf("metaAndAssetCtxs", "l2Book"), reads)
        val restored = open(PerpMode.Paper)
        assertEquals("100.02", restored.book.positions.single().entry.wire())
        assertTrue(runCatching { second.reset() }.isFailure)
        assertFalse(second.ready)
        val pilot = open(PerpMode.Autopilot)
        pilot.changePilot { PilotRun.start(PilotPlan(coin = "SOL"), s, perpStart) }
        assertEquals(PilotStatus.Paused, open(PerpMode.Autopilot).pilot?.status)
        assertEquals(restored.book, open(PerpMode.Paper).book)
        records[perpBookKey] = "not-json"
        assertFalse(open(PerpMode.Paper).ready)
        assertEquals("not-json", records[perpBookKey])
    }
}
