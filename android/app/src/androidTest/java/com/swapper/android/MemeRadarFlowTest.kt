package com.swapper.android

import android.graphics.Bitmap
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.IOException
import java.time.Instant
import java.util.UUID

// No swap model, wallet or order gateway in this host.
class MemeRadarFlowTest {
    @get:Rule val ui = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val storage = instrumentation.targetContext.getSharedPreferences("radar.test.${UUID.randomUUID()}", 0)
    private fun tap(label: String) = ui.onNodeWithText(label).performScrollTo().performClick()
    private fun await(label: String) {
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun capture(name: String) {
        if (InstrumentationRegistry.getArguments().getString("radarShots") != "yes") return
        ui.waitForIdle()
        val screenshot = instrumentation.uiAutomation.takeScreenshot()
        instrumentation.targetContext.cacheDir.resolve("radar-$name.png").outputStream().use {
            screenshot.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        screenshot.recycle()
    }

    @Test fun watchlistRoundTripAndOfflineRemovalStayReadOnly() {
        var online by mutableStateOf(true)
        val mint = "8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR"
        val usd = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
        val rows = """
            [{"id":"$mint","symbol":"BEAN","name":"Test token","decimals":6,"launchpad":"pump.fun",
             "tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","liquidity":12345.67,
             "updatedAt":"${Instant.now()}","firstPool":{"createdAt":"${Instant.now().minusSeconds(31 * 86400L)}"},
             "graduatedPool":"CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8","graduatedAt":"${Instant.now().minusSeconds(600)}",
             "stats1h":{"priceChange":12.83,"numBuys":23,"numSells":15,"buyVolume":300,"sellVolume":440},
             "audit":{"mintAuthorityDisabled":true,"freezeAuthorityDisabled":false,"topHoldersPercentage":27.5},
             "usdPrice":1.6e-7,"organicScore":54.29,"holderCount":147}]
        """
        val paths = mutableListOf<String>()
        val checks = mutableListOf<String>()
        val client = RadarClient(0, solana = { body ->
            checks.add(body)
            if (checks.size == 1) throw IOException()
            if ("getBlockTime" in body) """{"jsonrpc":"2.0","id":"getBlockTime","result":${Instant.now().epochSecond}}"""
            else """
                {"jsonrpc":"2.0","id":"getAccountInfo","result":{"context":{"slot":441},"value":{
                "executable":false,"owner":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","space":350,
                "data":{"space":350,"program":"spl-token-2022","parsed":{"type":"mint","info":{
                "isInitialized":true,"decimals":6,"supply":"10000","mintAuthority":"$mint","freezeAuthority":null,
                "extensions":[{"extension":"transferHook"}]}}}}}}
            """
        }) { path ->
            paths.add(path)
            when (path.removePrefix("https://api.jup.ag")) {
                "/tokens/v2/recent?limit=30", "/tokens/v2/search?query=BEAN", "/tokens/v2/toptraded/24h?limit=100" -> rows
                "/tokens/v2/search?query=$mint" -> rows.replace("mintAuthorityDisabled\":true", "mintAuthorityDisabled\":false")
                    .replace("freezeAuthorityDisabled\":false", "freezeAuthorityDisabled\":true")
                "/swap/v2/order?inputMint=$usd&outputMint=$mint&amount=25000000" ->
                    """{"inputMint":"$usd","outputMint":"$mint","inAmount":"25000000","outAmount":"9007199254740993",
                        "transaction":null,"mode":"ultra","swapMode":"ExactIn","router":"metis"}"""
                "/swap/v2/order?inputMint=$mint&outputMint=$usd&amount=9007199254740993" ->
                    """{"inputMint":"$mint","outputMint":"$usd","inAmount":"9007199254740993","outAmount":"24123456",
                        "transaction":null,"mode":"ultra","swapMode":"ExactIn","router":"metis"}"""
                else -> error("Unexpected request: $path")
            }
        }
        ui.setContent {
            SwapperTheme(dark = true) { MemeRadarSheet({}, client, online, storage) }
        }
        await("BEAN")
        capture("list")
        tap("Graduated")
        await("Graduated in 7d")
        await("BEAN")
        tap("30d+ pools")
        await("Pools 30 days or older")
        await("BEAN")
        tap("Pump.fun only")
        await("BEAN")
        assertEquals(3, paths.size)
        ui.onNode(hasSetTextAction()).performTextReplacement("bean")
        tap("Search")
        await("Exact matches")
        await("BEAN")
        tap("BEAN")
        tap("Save mint")
        await("Unsave mint")
        assertEquals(listOf(mint), Radar.saved(storage.getString(Radar.KEY, null)))
        capture("details")
        assertTrue(checks.isEmpty())
        tap("Check on Solana")
        await("Solana controls unknown. Check your connection and try again.")
        tap("Check on Solana")
        await("Sources disagree. The checks may have been taken at different times.")
        ui.onNodeWithText("A transfer hook can apply extra rules or block a transfer.").performScrollTo()
        ui.onNodeWithText("Finalized slot 441", substring = true).assertExists()
        ui.onNodeWithText("Mint supply: 0.01 BEAN").assertExists()
        ui.onNodeWithContentDescription("Mint authority. Jupiter: Disabled. Solana: Active.").assertExists()
        capture("shield")
        ui.onNodeWithText("Check round trip").assertDoesNotExist()
        tap("Refresh token")
        await("Check on Solana")
        tap("Check on Solana")
        await("Check round trip")
        tap("Check round trip")
        await("24.123456 USDC")
        ui.onNodeWithText("Jupiter Swap V2", substring = true).performScrollTo()
        capture("preview")
        ui.onNodeWithText("Difference: -0.876544 USDC (-3.51%)").assertExists()
        tap("Track on paper")
        await("Tracked on paper. Open Paper to recheck this exit.")
        val position = RadarPaperBook(storage).entries!!.single()
        assertEquals("9007199254740993", position.units)
        tap("100 USDC")
        ui.onNodeWithText("24.123456 USDC").assertDoesNotExist()
        ui.onNodeWithContentDescription("Back to results").performClick()
        val before = paths.size
        tap("Paper (1)")
        await("Check paper exit")
        assertEquals(before, paths.size)
        tap("Check paper exit")
        await("From entry: -0.876544 USDC (-3.51%)")
        ui.onNodeWithText("Check paper exit").performScrollTo()
        capture("paper-exit")
        assertEquals(listOf("https://api.jup.ag/tokens/v2/search?query=$mint",
            "https://api.jup.ag/swap/v2/order?inputMint=$mint&outputMint=$usd&amount=9007199254740993"), paths.drop(before))
        tap("Saved (1)")
        await("BEAN")
        ui.runOnIdle { online = false }
        await("No current data")
        tap("Remove")
        await("Saved (0)")
        tap("Paper (1)")
        ui.onNodeWithText("Check paper exit").assertIsNotEnabled()
        tap("Remove")
        ui.onNodeWithText("Cancel").performClick()
        assertEquals(position, RadarPaperBook(storage).entries!!.single())
        tap("Remove")
        ui.onNodeWithText("Remove position").performClick()
        await("Paper (0)")
        assertTrue(RadarPaperBook(storage).entries!!.isEmpty())
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
        assertEquals(10, paths.size)
        assertEquals(7, checks.size)
        assertEquals(emptyList<String>(), Radar.saved(storage.getString(Radar.KEY, null)))
    }
}
