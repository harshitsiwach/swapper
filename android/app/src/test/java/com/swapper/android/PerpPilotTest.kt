package com.swapper.android

import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal

class PerpPilotTest {
    private val start = paperTick()
    private val plan = PilotPlan.propose(pilotExample).copy(leverage = 2)
    private fun PilotRun.at(price: String, seconds: Long) =
        (perpStart + seconds * 1000).let { advance(paperTick(price, it), it) }

    @Test fun fundingUsesObservedHoursOnlyAndLossIsIsolated() {
        val initial = VirtualBook()
        val order = start.ticket(PerpInput(), perpStart)
        val open = initial.fill(order, perpStart)
        val time = perpStart + 15000
        val mark = paperTick("110", time)
        val settled = open.settle(mark.markets, time)
        val position = settled.positions.single()
        assertEquals("-0.02189", position.funding.wire())
        assertEquals(settled, settled.settle(mark.markets, time))
        val close = position.close(mark, time)
        val end = settled.fill(close, time)
        assertEquals((initial.cash - order.fee - close.fee + position.pnl(close.price) + position.funding).wire(), end.cash.wire())
        assertTrue(end.positions.isEmpty())
        val short = initial.fill(start.ticket(PerpInput(PerpSide.Short), perpStart), perpStart)
        assertEquals("0.022", short.settle(mark.markets, time).positions.single().funding.wire())
        val later = perpStart + 40000
        assertEquals("0", short.settle(paperTick("110", later).markets, later).positions.single().funding.wire())
        val wiped = short.settle(paperTick("190", time).markets, time)
        assertTrue(wiped.positions.isEmpty())
        assertEquals(short.cash, wiped.cash)
        assertTrue("liquidated" in wiped.log.first().text)
        assertThrows(PerpError::class.java) { open.fill(order, perpStart) }
    }

    @Test fun entryNeedsANewBookAndRestartNeverReplaysASignal() {
        val empty = PilotRun.start(plan, start, perpStart)
        val signal = empty.at("95", 10)
        assertEquals(PilotSignal.Enter, signal.pending)
        assertTrue(signal.book.positions.isEmpty())
        val resumed = PilotRun.decode(perpDocument(signal.encode().toString()))
        assertEquals(PilotStatus.Paused, resumed.status)
        assertNull(resumed.pending)
        assertEquals(resumed, resumed.at("90", 20))
        assertEquals(PilotStatus.Paused, signal.at("90", 26).status)
        val opened = signal.at("94", 20)
        assertEquals("94.01", opened.book.positions.single().entry.wire())
        val lost = opened.at("81", 30)
        assertEquals(PilotStatus.Finished, lost.status)
        assertTrue(lost.book.cash < 450.toBigDecimal())
        assertTrue(lost.book.positions.isEmpty())
        val back = PilotRun.decode(perpDocument(opened.encode().toString()))
        val later = perpStart + 300_000
        assertEquals(PilotStatus.Finished, back.resume(paperTick("81", later), later).status)
        val target = PilotRun.start(plan.copy(target = 10), start, perpStart).at("94", 5).at("90", 10).at("102", 15)
        assertTrue("Profit" in target.reason)
    }

    @Test fun lastCheckAndClosedWinsSurvivePausingWithoutRevivingSignals() {
        val opened = PilotRun.start(plan, start, perpStart).at("95", 5).at("94", 10)
        val held = opened.at("101", 15)
        assertEquals(0, held.score?.closed)
        assertTrue(held.lastNet!! > BigDecimal.ZERO)
        val restored = PilotRun.decode(held.encode())
        assertEquals(PilotStatus.Paused, restored.status)
        assertNull(restored.pending)
        assertEquals(0, restored.lastNet!!.compareTo(held.lastNet))
        val closed = held.at("100", 20)
        assertEquals(1, closed.score?.wins)
        assertEquals(1, closed.score?.closed)
        assertEquals(1, PilotRun.decode(closed.encode()).score?.wins)
        val loss = opened.at("81", 15)
        assertEquals(1, loss.score?.closed)
        assertEquals(0, loss.score?.wins)
        val wiped = opened.at("10", 15)
        assertEquals(1, wiped.score?.closed)
        assertEquals(0, wiped.score?.wins)
        val legacy = PilotRun.decode(opened.copy(score = null).encode())
        assertNull(legacy.score)
        assertNull(legacy.lastNet)
        assertTrue(runCatching { PilotRun.decode(held.copy(score = PilotScore(BigDecimal.ONE, 0, 1)).encode()) }.isFailure)
    }

    @Test fun strictRulesAndBoundedLedger() {
        assertEquals(PilotPlan("SOL", period = PulsePeriod.Week), PilotPlan.propose("SWAPPY1:SOL:1W:500:TREND:5:20:50"))
        val dip = "SWAPPY1:SOL:1W:100:DIP:5"
        assertEquals(PilotPlan("SOL", PilotRule.Dip, 100, PulsePeriod.Week), PilotPlan.propose(dip))
        assertEquals(PilotPlan.propose(dip), PilotPlan.propose(" ${dip.lowercase()}\n"))
        assertTrue(runCatching { PilotPlan.propose(dip.padEnd(81)) }.isFailure)
        assertTrue(runCatching { PilotPlan.propose("$dip:LIVE") }.isFailure)
        for (text in listOf(pilotExample + " sign now", "SWAPPY1:BTC:1W:500:TREND:0:20:25",
            pilotExample.replace("practice", "live"), pilotExample.replace("5%", "0%"))) {
            assertThrows(IllegalArgumentException::class.java) { PilotPlan.propose(text) }
        }
        val p = start.ticket(PerpInput(), perpStart).position(perpStart)
        val book = (1..90).fold(VirtualBook()) { b, i -> b.note(perpStart + i, "Event $i") }
        assertEquals(80, VirtualBook.decode(book.encode()).log.size)
        assertThrows(IllegalArgumentException::class.java) { VirtualBook.decode(book.copy(positions = listOf(p, p)).encode()) }
        assertThrows(IllegalArgumentException::class.java) { perpDocument(" ".repeat(perpStorageLimit + 1)) }
    }

    @Test fun splitSkipsPastSlotsAndReplayUsesOnlyConsecutiveClosedPrices() {
        val one = PilotRun.start(plan.copy(rule = PilotRule.Split), start, perpStart).at("100", 10)
        val later = perpStart + 50_000_000
        val next = one.pause(perpStart + 20000).resume(paperTick("105", later), later).at("105", 50_010)
        assertEquals(3, next.parts)
        assertEquals(2, next.book.log.count { "isolated" in it.text })
        val bars = (0..96).map { i ->
            val price = BigDecimal(listOf(100, 94, 90, 100).getOrElse(i) { 110 })
            PerpCandle(perpStart - (97 - i) * 900_000L, price, price, price, price)
        }
        val report = plan.copy(leverage = 1).replay(start.row, bars, perpStart)
        assertEquals(1, report.entries)
        assertTrue(report.end in 553.toBigDecimal()..556.toBigDecimal())
        assertThrows(PerpError::class.java) { plan.replay(start.row, bars - bars[3], perpStart) }
    }
}
