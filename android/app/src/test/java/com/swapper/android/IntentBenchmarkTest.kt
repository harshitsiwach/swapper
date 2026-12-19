package com.swapper.android

import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test

class IntentBenchmarkTest {
    @Test fun sharedDraftCases() {
        val input = requireNotNull(javaClass.getResourceAsStream("/draft-cases.json"))
        val cases = JSONArray(input.bufferedReader().use { it.readText() })
        assertEquals(24, cases.length())
        for (index in 0 until cases.length()) {
            val row = cases.getJSONArray(index)
            val text = row.getString(0)
            if (row.length() == 1) {
                assertTrue(text, runCatching { SwappyRequest(text) }.isFailure)
            } else {
                assertNull(text, CoachRequest.parse(text))
                assertNull(text, SwappyQuestion.parse(text))
                val draft = SwappyRequest(text).fallback()
                assertEquals(text, listOf(row.getString(1), row.getString(2), row.getString(3)),
                    listOf(draft.pair.from.id, draft.pair.to.id, draft.amount))
            }
        }
    }
}
