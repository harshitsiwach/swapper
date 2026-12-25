package com.swapper.android

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal

internal const val perpStart = 1_767_268_790_000L

internal fun paperTick(price: String = "100", time: Long = perpStart): PerpSnapshot {
    val net = PerpNet.Mainnet
    val mark = price.perpAmount()
    val row = PerpMarket(net, "SOL", 5, 2, 20, null, time, mark, mark, mark, "0.0001".perpAmount(),
        BigDecimal.ZERO, BigDecimal.ONE)
    fun level(delta: String) = PerpLevel(mark + delta.perpAmount(), 100.toBigDecimal())
    return PerpSnapshot(mapOf(row.coin to row), PerpDepth(net, row.coin, time, listOf(level("-0.01")), listOf(level("0.01"))))
}

class PerpMarketTest {
    @Test fun resolvesIdsBeforeFilteringAndUsesExactDepthAndFees() {
        assertEquals("$58.963", "58.963".perpAmount().price())
        assertEquals("$58.964", "58.964".perpAmount().price())
        assertEquals("$0.0123457", "0.01234565".perpAmount().price())
        assertEquals("$100.00", "100".perpAmount().price())
        val meta = """[{"collateralToken":0,"universe":[{"name":"OLD","isDelisted":true},
            {"name":"SOL","szDecimals":2,"maxLeverage":20,"marginTableId":20}]},
            [null,{"markPx":"100","midPx":"100","prevDayPx":"96","oraclePx":"100","funding":"0.0001",
            "openInterest":"1000","dayNtlVlm":"1000000"}]]"""
        val book = """{"coin":"SOL","time":$perpStart,"levels":[[{"px":"99.99","sz":"100"}],
            [{"px":"100.01","sz":"1"},{"px":"100.02","sz":"100"}]]}"""
        val net = PerpNet.Mainnet
        val rows = perpMarkets(net, Json.parseToJsonElement(meta).jsonArray, perpStart)
        assertEquals(1, rows.getValue("SOL").id)
        val raw = Json.parseToJsonElement(book).jsonObject
        val depth = PerpDepth.parse(net, "SOL", raw, perpStart)
        val snapshot = PerpSnapshot(rows, depth)
        val quote = snapshot.ticket(PerpInput(), perpStart)
        assertEquals("1.99", quote.size.wire())
        assertEquals("199.0298", quote.notional.wire())
        assertEquals("0.08956341", quote.fee.wire())
        assertThrows(PerpError::class.java) { PerpDepth.parse(net, "BTC", raw, perpStart) }
        assertThrows(PerpError::class.java) { snapshot.ticket(PerpInput(), perpStart + depthAge) }
        assertThrows(PerpError::class.java) {
            snapshot.copy(depth = depth.copy(asks = depth.asks.take(1))).ticket(PerpInput(), perpStart)
        }
        for (bad in listOf("1e2", "10.005", "0", "1000.01")) {
            assertThrows(PerpError::class.java) { snapshot.ticket(PerpInput(margin = bad), perpStart) }
        }
    }

    @Test fun collarRoundsInwardAndNeverChasesPrice() {
        for ((price, decimals, buy, sell) in listOf(listOf("123456", "5", "124073", "122839"),
            listOf("0.123456", "1", "0.12407", "0.12284"), listOf("65.4321", "5", "65.7", "65.2"))) {
            val row = paperTick(price).row.copy(decimals = decimals.toInt())
            assertEquals(buy, row.limit(true).wire())
            assertEquals(sell, row.limit(false).wire())
        }
        val q = paperTick().ticket(PerpInput(), perpStart)
        val time = perpStart + 1000
        assertEquals(q.size, q.reprice(paperTick("100.4", time), time).size)
        assertThrows(PerpError::class.java) { q.reprice(paperTick("100.5", time), time) }
    }
}
