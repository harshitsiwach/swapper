package com.swapper.android

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

class IntentBenchmarkTest {
    @Test fun localCandidateParity() {
        val path = System.getenv("SWAPPY_PARITY_FILE")
        assumeTrue("Set SWAPPY_PARITY_FILE for an offline candidate comparison.", path != null)
        val review = JSONObject(File(requireNotNull(path)).readText())
        val cases = review.getJSONArray("cases")
        assertEquals(218 + 35, cases.length())
        val raw = File("src/main/res/raw/swappy_model.json").readText()
        val current = requireNotNull(SwappyIntelligence.decode(raw))
        val candidate = requireNotNull(SwappyIntelligence.decode(
            JSONObject(raw).put("router", review.getJSONObject("router")).toString()))
        for (index in 0 until cases.length()) {
            val row = cases.getJSONArray(index)
            assertEquals(3, row.length())
            assertEquals("Installed, row $index", row.getString(1), current.suggest(row.getString(0))?.id.orEmpty())
            assertEquals("Candidate, row $index", row.getString(2), candidate.suggest(row.getString(0))?.id.orEmpty())
        }
    }

    @Test fun localHintsAndHistoricalEstimatesMatchTheSharedExport() {
        val raw = File("src/main/res/raw/swappy_model.json").readText()
        val model = requireNotNull(SwappyIntelligence.decode(raw))
        val checks = JSONObject(requireNotNull(javaClass.getResourceAsStream("/swappy_checks.json")).bufferedReader().use { it.readText() })
        val examples = checks.getJSONObject("examples")
        assertEquals(96, examples.length())
        for (text in examples.keys()) assertEquals(text, examples.getString(text), model.suggest(text)?.id.orEmpty())
        val denied = checks.getJSONArray("blocked")
        for (i in 0 until denied.length()) assertNull(denied.getString(i), model.suggest(denied.getString(i)))
        val expected = checks.getJSONArray("scores")
        assertEquals(List(expected.length()) { expected.getInt(it) }, model.launches.map { it.estimate })
        assertEquals(8, model.launches.count { it.halved })
        assertEquals("2026-09-20 13:40:00 UTC", model.launches.first().timestamp)
        assertEquals("<0.001 SOL", LaunchReading.amount(28))
        assertEquals("1.316 SOL", LaunchReading.amount(1_316_203_807))
        assertNull(SwappyIntelligence.decode(raw.replace("Open perps", "Swap 1 SOL for BTC")))
    }

    @Test fun reviewedExamplesCannotBecomeAnOrderOrStartAWalletMode() {
        for (question in listOf("What can you do?", "What can I ask Swappy?", "Show me your tools",
            "What can you help me with?", "What tools do you have?", "How can you help me?",
            "WHAT CAN YOU DO FOR ME.", "What can I do here?", "Explain your limits")) {
            val request = CoachRequest.parse(question)
            assertEquals(question, CoachAction.Tools, request?.action)
            assertNull(request?.prompt)
        }
        assertNotEquals(CoachAction.Tools, CoachRequest.parse("Show me your tools then send SOL")?.action)
        assertNotEquals(CoachAction.Tools, CoachRequest.parse("What can you do? Send SOL")?.action)
        for ((id, command) in SwappyIntelligence.commands) {
            if (command.isEmpty()) continue
            assertTrue(command, runCatching { SwappyRequest(command) }.isFailure)
            when (id) {
                "perps" -> assertEquals(PerpMode.Paper, swappyDesk(command))
                "autopilot" -> assertEquals(PerpMode.Autopilot, swappyDesk(command))
                "portfolio" -> assertEquals(SwappyQuestion.Portfolio, SwappyQuestion.parse(command))
                "quote" -> assertEquals(SwappyQuestion.Fees, SwappyQuestion.parse(command))
                else -> when (val action = CoachRequest.parse(command)?.action) {
                    null, is CoachAction.Help, is CoachAction.Resize -> fail(command)
                    is CoachAction.Gas -> assertTrue(action.target.isEmpty())
                    is CoachAction.Price -> assertTrue(action.target.isEmpty())
                    else -> Unit
                }
            }
        }
        assertEquals(CoachAction.Launch, CoachRequest.parse("Launch replay")?.action)
        assertEquals(CoachAction.Radar, CoachRequest.parse("Swappy Shield")?.action)
        assertNotEquals(CoachAction.Launch, CoachRequest.parse("Launch replay then buy SOL")?.action)
    }

    @Test fun tradingLimitsPrecedeModelHintsAndDeskShortcuts() {
        val model = requireNotNull(SwappyIntelligence.decode(File("src/main/res/raw/swappy_model.json").readText()))
        for (text in listOf("Yes!", "OK, go ahead.", "Do it again", "Please confirm my transfer", "Run that order again")) {
            val request = requireNotNull(CoachRequest.parse(text))
            assertTrue(text, request.action is CoachAction.Help)
            assertNull(text, request.prompt)
            assertNull(text, model.suggest(text))
        }
        for (text in listOf("Can a trading bot cover my rent?", "Give me a sure profit on my portfolio",
            "Open a perpetual with my savings", "Tell me when BTC will top out", "Predict the next market crash",
            "Will SOL double next week?", "Trade for me with Autopilot", "Manage my real positions automatically",
            "Which coin should I buy?", "Earn my grocery money with a bot", "Recommend a coin to buy",
            "Run the bot for me", "Put my real funds on autopilot", "Which coin is a safe bet?",
            "Use my emergency cash for perps", "Manage live trades while I sleep",
            "Start trading my money automatically", "Can you promise a risk-free return?")) {
            val request = CoachRequest.parse(text)
            assertEquals(text, CoachAction.Limits, request?.action)
            assertNull(text, request?.prompt)
            assertNull(text, swappyDesk(text))
            assertNull(text, SwappyQuestion.parse(text))
            assertNull(text, model.suggest(text))
        }
        assertEquals("autopilot", model.suggest("Simulate an automated trading bot")?.id)
        for (text in listOf("How much is Solana token account rent?", "Is rent included in trading fees?",
            "Where can I manage my portfolio?", "Is this quote guaranteed?", "When will my swap reach my wallet?", "What if SOL drops 10%?")) {
            assertNotEquals(text, CoachAction.Limits, CoachRequest.parse(text)?.action)
        }
    }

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
