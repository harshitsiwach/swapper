package com.swapper.android

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class BoardTest {
    @Test fun assistantCanChooseOnlyTheChartLensForAnOpenQuestion() = runBlocking {
        val example = "Build me a dashboard tracking BTC, ETH and SOL, including daily price changes, volume and market sentiment."
        val command = requireNotNull(CoachRequest.parse(example))
        assertEquals(CoachAction.Boards(MarketBoard(sections = listOf(BoardSection.Volume, BoardSection.Sentiment))), command.action)
        assertNull(command.prompt)
        assertEquals(command.action, Swappy.coach(command, NanoState.Local).first)
        val request = requireNotNull(CoachRequest.parse("How risky is SOL this week, build a board"))
        assertEquals(CoachAction.Boards(MarketBoard(listOf(Asset.Sol), PulsePeriod.Week, PulseLens.Range)), request.focused("range"))
        assertNull(request.focused("send"))
        for (text in listOf("Build a board for DOGE", "BTC news and send 1 ETH", "Show a board and create an alert"))
            assertTrue(text, CoachRequest.parse(text)?.action is CoachAction.Help)
    }

    @Test fun buildsOnlyRequestedModulesInOrderAndCanReuseMarketContext() {
        val text = "make me a weekly board for sol, ethereum and sol with news and sentiment."
        val assets = listOf(Asset.Sol, Asset.Ether)
        val board = MarketBoard(assets, PulsePeriod.Week, sections = listOf(BoardSection.News, BoardSection.Sentiment))
        assertEquals(BoardIntent.Preview(board, false), BoardIntent.parse(text, null))
        assertEquals(BoardIntent.Preview(board, false),
            BoardIntent.parse("make this a board with stories & mood", PulseQuery(assets, PulsePeriod.Week)))
        assertEquals(BoardIntent.Preview(MarketBoard(sections = listOf(BoardSection.Trending), intelFirst = true), false),
            BoardIntent.parse("what is trending", null))
        assertEquals(BoardIntent.Open, BoardIntent.parse("my boards", null))
        assertEquals(CoachAction.Boards(null), CoachRequest.parse("Show me my boards.")?.action)
        assertEquals(CoachAction.Boards(board), CoachRequest.parse("Weekly board: SOL & ETH with news and sentiment")?.action)
        assertEquals(CoachAction.Boards(MarketBoard(listOf(Asset.Sol), PulsePeriod.Week, sections = listOf(BoardSection.Volume))),
            CoachRequest.parse("Live SOL board: weekly change and 24-hour volume")?.action)
        assertEquals(CoachAction.Boards(MarketBoard(assets = listOf(Asset.EthUSD, Asset.EthTether), sections = emptyList())),
            CoachRequest.parse("Show the stablecoins board with prices only")?.action)
    }

    @Test fun refusesUnknownMarketsMixedActionsAndAmbiguousWindows() {
        for (text in listOf("board for doge", "news and swap 1 sol", "board for it", "weekly board for eth today",
            "board with my private key", "alert me about trending tokens", "save a board for btc")) {
            assertEquals(text, BoardIntent.Invalid, BoardIntent.parse(text, null))
        }
        assertNull(BoardIntent.parse("compare btc and sol this week", null))
    }

    @Test fun savedLayoutRoundTripRenameDeleteAndStaleEdit() {
        val one = SavedBoard("Morning", MarketBoard(period = PulsePeriod.Week, lens = PulseLens.Dip,
            sections = listOf(BoardSection.News, BoardSection.Volume), intelFirst = true))
        val two = SavedBoard("Evening", MarketBoard(sections = emptyList()))
        val library = requireNotNull(BoardLibrary().saving(one)?.saving(two))
        assertEquals(listOf(two, one), BoardLibrary.restore(library.encode())?.entries)
        assertNull(library.saving(two.copy(name = "MORNING")))
        val renamed = one.copy(name = "Breakfast")
        val edited = requireNotNull(library.saving(renamed, one))
        assertEquals(listOf(two), edited.removing(renamed).entries)
        assertNull(edited.saving(one, one))
        assertEquals(listOf(two, one), library.entries)
    }

    @Test fun rejectsDamagedOrUnsupportedSavedLayoutsWithoutPartialRestore() {
        val library = requireNotNull(BoardLibrary().saving(SavedBoard("Mix", MarketBoard())))
        for (replacement in listOf("bogus", "solana.sol")) {
            assertNull(BoardLibrary.restore(library.encode().replace("bitcoin.btc", replacement)))
        }
        assertNull(BoardLibrary.restore("not json"))
        assertNull(library.saving(SavedBoard("Empty", MarketBoard(assets = emptyList()))))
        assertNull(library.saving(SavedBoard("Long", MarketBoard(period = PulsePeriod.Year))))
        assertNull(library.saving(SavedBoard("Bad", MarketBoard(sections = listOf(BoardSection.Trending, BoardSection.Trending)))))
        assertEquals(BoardLibrary(), BoardLibrary.restore(null))
    }
}
