package com.swapper.android

import org.junit.Assert.*
import org.junit.Test

class MemoryTest {
    @Test fun absenceAndInvalidPreferencesDisableMemory() {
        assertNull(SwappyMemory.restore(null))
        assertNull(SwappyMemory.restore("{}"))
        val input = SwappyMemory(listOf(Asset.Sol, Asset.Bitcoin), false).completed(TradeLesson.Costs)
        val stored = input.completed(TradeLesson.Costs).encode()
        assertEquals(input, SwappyMemory.restore(stored))
        assertEquals(TradeLesson.Gas, input.next)
        assertNull(SwappyMemory.restore(stored.replace("bitcoin.btc", "unknown")))
        assertNull(SwappyMemory.restore(stored.replace("bitcoin.btc", "solana.sol")))
        assertNull(SwappyMemory.restore(stored.replace("Costs", "Sign")))
        assertFalse(SwappyMemory(emptyList()).valid)
    }

    @Test fun commandsOnlyOpenMemorySettings() {
        for (input in listOf("Memory", "Show my memory", "Forget my preferences")) {
            val command = requireNotNull(CoachRequest.parse(input))
            assertEquals(CoachAction.Memory, command.action)
            assertNull(command.prompt)
        }
    }
}
