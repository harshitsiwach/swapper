package com.swapper.android

import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.ZonedDateTime

class BriefTest {
    @Test fun noMissingPricesOrWalletAmountsBecomeZero() {
        val now = Instant.now()
        fun point(hours: Long, price: Int) = MarketPoint(now.minusSeconds(hours * 3600), price.toBigDecimal())
        val row = requireNotNull(PulseReading.create(Asset.Sol, listOf(point(24, 100), point(12, 80), point(1, 99)),
            point(0, 110), PulsePeriod.Day, now))
        val holding = Holding(Asset.Sol, BigDecimal("1.25"))
        val move = requireNotNull(BriefMove.estimate(holding, listOf(row)))
        assertEquals(13750.toBigInteger(), move.current)
        assertEquals(12500.toBigInteger(), move.previous)
        assertNull(BriefMove.estimate(holding.copy(amount = null), listOf(row)))
        assertNull(BriefMove.estimate(holding, emptyList()))
        val lesson = CoachRequest.briefingLesson(listOf(row))
        assertEquals(CoachAction.Pulse(PulseQuery(listOf(Asset.Sol), lens = PulseLens.Dip)), lesson.action)
        assertNull(lesson.focused("payment"))
        assertFalse(requireNotNull(lesson.prompt).contains("SOL"))
    }

    @Test fun briefingCommandsCannotSaveRemindersAndSchedulesUseLocalTime() {
        for (text in listOf("Daily brief", "Show my morning briefing", "Give me today's brief")) {
            val command = requireNotNull(CoachRequest.parse(text))
            assertEquals(CoachAction.Brief, command.action)
            assertNull(command.prompt)
        }
        assertNotEquals(CoachAction.Brief, CoachRequest.parse("brief and buy SOL")?.action)
        val saturday = ZonedDateTime.parse("2026-03-07T09:00:00-05:00[America/New_York]")
        assertEquals(saturday.plusDays(1), BriefReminder.next(saturday))
        assertEquals(saturday, BriefReminder.next(saturday.minusMinutes(1)))
    }
}
