package com.swapper.android

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

// A standalone Compose host with no preferences, wallet, swap model or live providers.
class BoardFlowTest {
    @get:Rule val ui = createComposeRule()

    private fun tap(label: String) = ui.onNodeWithText(label).performScrollTo().performClick()

    private fun await(label: String) {
        ui.waitUntil(5_000) { ui.onAllNodesWithText(label, substring = true).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun editorRequiresAValidExplicitSaveAndConfirmsDeletion() {
        val existing = SavedBoard("Morning", MarketBoard(listOf(Asset.Sol), sections = emptyList()))
        var library by mutableStateOf(BoardLibrary(listOf(existing)))
        var original by mutableStateOf<SavedBoard?>(null)
        ui.setContent {
            MaterialTheme {
                Column {
                    key(original) {
                        BoardEditor(library, original, existing.board, cancel = { fail("Unexpected cancellation") }) { entry, updated ->
                            library = updated
                            original = entry
                            true
                        }
                    }
                }
            }
        }
        ui.onNode(hasText("SOL") and isToggleable()).assertIsOn().performClick()
        ui.onNodeWithText("Save").assertIsNotEnabled()
        ui.onNode(hasText("ETH") and isToggleable()).assertIsOff().performClick()
        tap("1W")
        ui.onNode(hasSetTextAction()).performTextReplacement("MORNING")
        ui.onNodeWithText("Save").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).performTextReplacement("Weekend")
        tap("Market headlines")
        assertEquals(listOf(existing), library.entries)
        ui.onNodeWithText("Save").performClick()
        val saved = SavedBoard("Weekend", MarketBoard(listOf(Asset.Ether), PulsePeriod.Week, sections = listOf(BoardSection.News)))
        ui.runOnIdle { assertEquals(listOf(saved, existing), library.entries) }
        tap("Delete board")
        ui.onNodeWithText("Cancel").performClick()
        ui.runOnIdle { assertEquals(saved, original) }
        tap("Delete board")
        ui.onNodeWithText("Delete").performClick()
        ui.runOnIdle { assertEquals(listOf(existing), library.entries) }
    }

    @Test fun partialPricesDoNotRankAndRecoveryUsesTheSelectedChartForFollowUpAndPractice() {
        val gate = CompletableDeferred<Unit>()
        val now = Instant.now()
        var calls = 0
        var topic: PulseQuery? = null
        var practice: Asset? = null
        ui.setContent {
            MaterialTheme {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    var board by remember { mutableStateOf(MarketBoard()) }
                    BoardPrices(board, 0, "Local commands", { board = it }, { topic = it }, { practice = it }) { assets, period ->
                        gate.await()
                        val first = MarketPoint(now.minusSeconds(period.seconds), BigDecimal.TEN)
                        val last = MarketPoint(now.minusSeconds(30), BigDecimal.TEN)
                        val markets = if (++calls == 1) assets.take(1) else assets
                        val rows = markets.map { asset ->
                            val price = if (asset == Asset.Sol) BigDecimal("12") else BigDecimal("9")
                            requireNotNull(PulseReading.create(asset, listOf(first, last), MarketPoint(now, price), period, now))
                        }
                        PulseSnapshot(rows, now)
                    }
                }
            }
        }
        ui.onNodeWithText("Checking Coinbase prices...").assertExists()
        gate.complete(Unit)
        await("No comparison")
        ui.onNodeWithText("SOL").assertIsNotEnabled()
        tap("Retry missing prices")
        await("SOL had the highest return")
        tap("1W")
        tap("Range")
        tap("SOL")
        tap("1W backtest")
        tap("Ask Swappy")
        ui.runOnIdle {
            assertEquals(Asset.Sol, practice)
            assertEquals(PulseQuery(listOf(Asset.Sol), PulsePeriod.Week, PulseLens.Range), topic)
        }
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
        ui.onNodeWithText("Create order").assertDoesNotExist()
    }

    @Test fun offlineNewsCanRecoverWithoutLosingTheHealthyFeedOrOpeningLinks() {
        val now = Instant.now()
        val date = DateTimeFormatter.RFC_1123_DATE_TIME.format(now.minusSeconds(30).atZone(ZoneOffset.UTC))
        var step by mutableIntStateOf(0)
        val client = IntelClient(fetch = { url ->
            val decrypt = url == NewsSource.Decrypt.feed
            check(step == 2 || step == 1 && decrypt)
            val path = if (decrypt) "decrypt.co/12345/market" else "www.coindesk.com/markets/2026/01/02/market"
            val title = if (decrypt) "Bitcoin update" else "Solana news"
            """<rss><channel><item><title>$title</title><link>https://$path</link>
               <pubDate>$date</pubDate></item></channel></rss>"""
        }, now = { now })
        ui.setContent {
            MaterialTheme {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(14.dp)) {
                    MarketIntelCard(BoardSection.News, listOf(Asset.Sol), 0, client)
                }
            }
        }
        await("Retry market headlines")
        step = 1
        tap("Retry market headlines")
        await("CoinDesk is unavailable")
        ui.onNodeWithText("No recent titles", substring = true).assertExists()
        tap("All news")
        ui.onNodeWithText("Bitcoin update").assertExists()
        step = 2
        tap("Retry missing data")
        await("Solana news")
        ui.onNodeWithText("All news").assertIsSelected()
        ui.onNodeWithText("Bitcoin update").assertExists()
        ui.onNodeWithText("Solana news").assertExists()
        ui.onNodeWithText("Retry missing data").assertDoesNotExist()
    }
}
