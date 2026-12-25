package com.swapper.android

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.time.Instant

class StrategyFlowTest {
    @get:Rule val ui = createComposeRule()
    private var saved: String? = null
    private var online by mutableStateOf(true)
    private var rateCalls = 0
    private var historyCalls = 0
    private val files = object : DeskStorage {
        override suspend fun read(key: String) = when (key) {
            strategyKey -> saved
            pilotKey -> null
            else -> throw AssertionError("Unexpected ledger: $key")
        }

        override suspend fun write(key: String, previous: String?, next: String) {
            assertEquals(strategyKey, key)
            assertEquals(saved, previous)
            saved = next
        }
    }
    private val prices = object : StrategyPrices {
        override suspend fun rates(): MarketRates {
            assertTrue(online)
            rateCalls++
            return MarketRates(Instant.now(), mapOf("SOL" to "0.02".toBigDecimal()))
        }

        override suspend fun history(asset: Asset, period: PulsePeriod): List<MarketPoint> {
            assertTrue(online)
            historyCalls++
            val end = Instant.now().minusSeconds(60)
            return (0..32).map { MarketPoint(end.minusSeconds((32 - it) * period.seconds / 32), 50.toBigDecimal()) }
        }
    }

    private fun open(page: StrategyPage) {
        ui.setContent {
            MaterialTheme {
                StrategyPanel(CoachAction.Strategies(page), files, prices, online,
                    openPilot = { fail("Unexpected Autopilot") }, close = { fail("Unexpected exit") })
            }
        }
    }

    private fun await(text: String) {
        ui.waitUntil(5_000) { ui.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun tap(label: String) {
        val target = hasText(label) and hasClickAction() and isEnabled()
        ui.waitUntil(5_000) { ui.onAllNodes(target).fetchSemanticsNodes().isNotEmpty() }
        ui.onNode(target).performScrollTo().performClick()
    }

    @Test fun copyEditAndReopenOfflineWithoutImportingTheHistoricalReplay() {
        open(StrategyPage.Explore)
        await("Buy once: ")
        tap("Review Dip and rebound")
        tap("3%")
        ui.runOnIdle { assertNull(saved) }
        tap("Copy strategy")
        await("Saved in My copies.")
        tap("$500")
        tap("Save changes")
        await("Saved in My copies.")
        ui.onNodeWithText("SWAPPY1:SOL:1W:500:DIP:3").assertExists()
        tap("View performance")
        await("Decision samples: 1 /")
        await("The chart starts with the next scheduled price")
        ui.onNodeWithText("$499.50").assertExists()
        ui.onNodeWithText("No exits").assertExists()
        ui.onNodeWithContentDescription("Refresh dashboard").performClick()
        ui.waitUntil(5_000) {
            ui.onAllNodes(hasContentDescription("Refresh dashboard") and isEnabled()).fetchSemanticsNodes().isNotEmpty()
        }
        val before = ui.runOnIdle {
            online = false
            assertEquals(1, StrategyLibrary.decode(saved).single().samples.size)
            saved
        }
        await("Offline. Showing saved checks only.")
        tap("Risk & decisions")
        await("No fills yet.")
        tap("Manage copies")
        tap("Open copy")
        ui.onNodeWithText("3%").assertIsSelected()
        ui.onNodeWithText("$500").assertIsSelected()
        tap("My copies")
        tap("Remove")
        tap("Go back")
        ui.runOnIdle { assertEquals(before, saved) }
        tap("Remove")
        tap("Remove copy")
        await("No copies yet")
        ui.runOnIdle { assertTrue(StrategyLibrary.decode(saved).isEmpty()) }
        ui.onNodeWithText("Continue with Privy").assertDoesNotExist()
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
    }

    @Test fun codeOnlyPreviewsAndAnOfflineSaveWaitsForTheFirstConnectedCheck() {
        online = false
        open(StrategyPage.Code)
        val code = "SWAPPY1:SOL:1W:100:DIP:5"
        ui.onNode(hasSetTextAction()).performTextReplacement("$code:LIVE")
        tap("Preview code")
        await("Paste only a supported")
        ui.onNode(hasSetTextAction()).performTextReplacement(code)
        tap("Preview code")
        ui.onNodeWithText(code).assertExists()
        ui.runOnIdle { assertNull(saved) }
        tap("Copy strategy")
        tap("View performance")
        await("Waiting for the first post-copy price")
        ui.onNodeWithContentDescription("Refresh dashboard").assertIsNotEnabled()
        ui.runOnIdle {
            assertTrue(StrategyLibrary.decode(saved).single().samples.isEmpty())
            assertEquals(0, historyCalls + rateCalls)
            online = true
        }
        await("Decision samples: 1 /")
        ui.runOnIdle { assertEquals(1, rateCalls); assertEquals(0, historyCalls) }
        ui.onNodeWithText("Start paper Autopilot").assertDoesNotExist()
    }

    @Test fun savedDecisionsHaveNetFeesAndNoNetworkDependency() {
        val start = System.currentTimeMillis() - 4 * 1_800_000L
        val points = listOf(50, 45, 40, 50, 60).mapIndexed { i, price ->
            """{"time":${start + i * 1_800_000L},"value":"$price"}"""
        }
        saved = """[{"code":"SWAPPY1:SOL:1W:100:DIP:10","since":$start,"samples":$points,"mark":null}]"""
        val before = saved
        online = false
        open(StrategyPage.Agents)
        await("1/1 (100%)")
        ui.onNodeWithText("$123.75").assertExists()
        ui.onNodeWithText("$119.40").assertExists()
        tap("Risk & decisions")
        ui.onNodeWithText("-0.50%").assertExists()
        ui.onNodeWithText("$1.00").assertExists()
        ui.onNodeWithText("Paper exit").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Paper buy").performScrollTo().assertIsDisplayed()
        ui.runOnIdle { assertEquals(0, historyCalls + rateCalls); assertEquals(before, saved) }
    }
}
