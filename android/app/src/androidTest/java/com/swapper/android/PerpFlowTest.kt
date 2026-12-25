package com.swapper.android

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class PerpFlowTest {
    @get:Rule val ui = createComposeRule()
    private val memory = mutableMapOf<String, String>()
    private val files = object : DeskStorage {
        override suspend fun read(key: String) = memory[key]
        override suspend fun write(key: String, previous: String?, next: String) {
            assertEquals(previous, memory[key])
            memory[key] = next
        }
    }
    private val feed = PerpFeed { net, request ->
        assertEquals(PerpNet.Mainnet, net)
        assertFalse("user" in request)
        val now = System.currentTimeMillis()
        Json.parseToJsonElement(when (request.text("type")) {
            "metaAndAssetCtxs" -> {
                val coins = listOf("BTC", "kPEPE", "NEWCOIN")
                val assets = coins.joinToString { """{"name":"$it","szDecimals":5,"maxLeverage":40,"marginTableId":40}""" }
                val prices = coins.joinToString { """{"markPx":"50000","midPx":"50000","oraclePx":"50000","prevDayPx":"49000",
                    "funding":"0.00001","openInterest":"1","dayNtlVlm":"1"}""" }
                """[{"universe":[$assets],"collateralToken":0},[$prices]]"""
            }
            "l2Book" -> """{"coin":"${request.text("coin")}","time":$now,"levels":[[{"px":"49999","sz":"1"}],[{"px":"50001","sz":"1"}]]}"""
            "candleSnapshot" -> listOf(1, 0).joinToString(",", "[", "]") {
                """{"s":"${request.obj("req").text("coin")}","i":"15m","t":${now - 10 - it * 900000},"l":"49000","h":"50100","o":"49200","c":"50000","v":"1"}"""
            }
            else -> throw AssertionError("Unexpected request")
        })
    }

    private fun tap(label: String) {
        ui.waitUntil(5_000) { ui.onAllNodes(hasText(label) and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText(label).performScrollTo().performClick()
    }

    @Test fun contractArtworkAndSearchPreserveTheExactReviewSymbol() {
        val icons = perpIcons(InstrumentationRegistry.getInstrumentation().targetContext.resources)
        assertTrue(icons.keys.containsAll(featuredPerps + listOf("0G", "2Z", "LINK", "kPEPE", "kSHIB")))
        assertFalse("KPEPE" in icons || "NEWCOIN" in icons)
        ui.setContent { MaterialTheme { PerpsPanel(PerpMode.Paper, null, false, feed, files, online = true) {} } }
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Position value").fetchSemanticsNodes().isNotEmpty() }
        tap("BTC-PERP")
        ui.onNodeWithText("NEWCOIN").assertIsDisplayed()
        ui.onNodeWithText("Search markets").performTextInput("pepe")
        ui.onNodeWithText("kPEPE").performClick()
        ui.onNodeWithText("kPEPE-PERP").assertExists()
        ui.onNodeWithText("kPEPE order ticket").assertExists()
        tap("Review paper long")
        ui.onNodeWithText("kPEPE / Long /", substring = true).assertExists()
        ui.runOnIdle { assertTrue(memory.isEmpty()) }
    }

    @Test fun strategyCodeOnlyPreviewsPaperSettings() {
        ui.setContent { MaterialTheme { PerpsPanel(PerpMode.Autopilot, null, false, feed, files, online = true) {} } }
        tap("Use words or a strategy code")
        val code = "SWAPPY1:BTC:1W:100:DIP:5"
        ui.onNode(hasSetTextAction()).performTextReplacement("$code:LIVE")
        tap("Preview rules")
        ui.onNodeWithText("paste only a SWAPPY1 code", substring = true).assertExists()
        ui.onNode(hasSetTextAction()).performTextReplacement(code)
        tap("Preview rules")
        tap("Review paper run")
        ui.onNodeWithText("BTC long / 1x isolated / 1W.", substring = true).assertExists()
        ui.onNodeWithText("$100 virtual budget. Stop at $10 loss.", substring = true).assertExists()
        ui.onNodeWithText("Continue with Privy").assertDoesNotExist()
        ui.runOnIdle { assertTrue(memory.isEmpty()) }
    }

    @Test fun savedRuleResetsLeverageAndAnOfflineRunCannotResumeItself() {
        val copies = """["SWAPPY1:BTC:1W:100:DIP:5"]"""
        memory[strategyKey] = copies
        var online by mutableStateOf(true)
        ui.setContent { MaterialTheme { PerpsPanel(PerpMode.Autopilot, null, false, feed, files, online) {} } }
        tap("3x")
        tap("Use a saved rule")
        ui.onNodeWithText("BTC:1W:100:DIP:5").performClick()
        ui.onNodeWithText("1x").assertIsSelected()
        tap("Review paper run")
        ui.onNodeWithText("$100 virtual budget. Stop at $10 loss.", substring = true).assertExists()
        ui.runOnIdle { assertEquals(mapOf(strategyKey to copies), memory) }
        ui.onNode(hasText("Start paper Autopilot") and hasClickAction()).performScrollTo().performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Pause Autopilot").fetchSemanticsNodes().isNotEmpty() }
        ui.runOnIdle { online = false }
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Review resume").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText("Review resume").assertIsNotEnabled()
        ui.runOnIdle { online = true }
        tap("Review resume")
        ui.onNode(hasText("Resume paper run") and hasClickAction()).assertExists()
        ui.onNodeWithText("Pause Autopilot").assertDoesNotExist()
        ui.runOnIdle {
            assertEquals(copies, memory[strategyKey])
            assertEquals(setOf(strategyKey, pilotKey), memory.keys)
        }
    }

    @Test fun paperAndAutopilotNeverSelectAWalletOrShareBalances() {
        ui.setContent { MaterialTheme { PerpsPanel(PerpMode.Paper, null, false, feed, files, online = true) {} } }
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Position value").fetchSemanticsNodes().isNotEmpty() }
        tap("Review paper long")
        tap("Go back")
        ui.runOnIdle { assertTrue(memory.isEmpty()) }
        tap("Review paper long")
        tap("Confirm paper fill")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Positions (1)").fetchSemanticsNodes().isNotEmpty() }
        tap("Autopilot")
        tap("Review paper run")
        ui.onNode(hasText("Start paper Autopilot") and hasClickAction()).performScrollTo().performClick()
        tap("Pause Autopilot")
        tap("Paper")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("Positions (1)").fetchSemanticsNodes().isNotEmpty() }
        ui.runOnIdle { assertEquals(setOf(perpBookKey, pilotKey), memory.keys) }
        ui.onNodeWithText("Continue with Privy").assertDoesNotExist()
        if (BuildConfig.PERPS_LIVE_HOST.isEmpty()) {
            tap("Live")
            ui.onNodeWithText("Live trading locked").assertExists()
        }
    }
}
