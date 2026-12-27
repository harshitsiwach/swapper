package com.swapper.android

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant

class MemeRadarTest {
    private val mint = "8qbHbw2BbbTHBW1sbeqakYXVKRQM8Ne7pLK7m6CVfeR"
    private val second = "CktRuQ2mttgRGkXJtyksdKHjUdc2C4TgDzyB98oEzy8"
    private val usd = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    private val now = Instant.parse("2026-12-25T12:00:00.000001234Z")
    private val row = """
        {"id":"$mint","symbol":"${'$'}BEAN","tokenProgram":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb",
         "decimals":6,"launchpad":"pump.fun","updatedAt":"2026-12-25T12:00:00.000001234Z",
         "usdPrice":1.340000001e-9,"organicScore":72.93,"liquidity":9007199254740993.123,
         "stats1h":{"numBuys":0,"buyVolume":3,"priceChange":-0.25},
         "audit":{"topHoldersPercentage":112,"isSus":false,"freezeAuthorityDisabled":false}}
    """

    @Test fun exactToolCommandsCannotBecomeDraftsOrInstructionsForTheModel() {
        for (text in listOf("Meme Radar", "Open Meme Radar", "Show me meme coins", "New Solana tokens", "Exit preview",
            "Show me Swappy Shield", "Open Swappy Shield")) {
            val request = CoachRequest.parse(text)
            assertEquals(text, CoachAction.Radar, request?.action)
            assertNull(request?.prompt)
            assertTrue(runCatching { SwappyRequest(text) }.isFailure)
        }
        for (text in listOf("Exit preview then send SOL", "Meme radar $mint", "Open meme radar and buy BTC", "Swappy Shield then buy BTC"))
            assertNotEquals(CoachAction.Radar, CoachRequest.parse(text)?.action)
    }

    @Test fun searchRequiresAnExplicitNameSingleTickerOrCanonicalMint() {
        assertEquals("BEAN", Radar.query(" \$bean "))
        assertEquals(mint, Radar.query(mint))
        assertEquals("name:Test Bean", Radar.query(" Name: Test Bean "))
        val byName = RadarFeed.Search("name:Test Bean")
        assertEquals("/tokens/v2/search?query=Test%20Bean", byName.path)
        val named = row.replace("\"id\":", "\"name\":\"test BEAN\",\"id\":")
        assertEquals(mint, byName.rows("[${named.replace("BEAN", "BEANS")},$named]", now).single().id)
        assertTrue(RadarFeed.Search("name:BEAN").rows("[${row.replace("\$BEAN", "BEAN")}]", now).isEmpty())
        for (text in listOf(usd, "1".repeat(32), "z".repeat(44), "$mint,$second", "$mint&taker=x", "send SOL",
            "name:$mint", "name:Bean&amount=1", "name:one,two", "Test Bean")) {
            assertNull(Radar.query(text))
            assertNull(RadarFeed.Search(text).path)
        }
    }

    @Test fun datedGraduationAndFirstPoolAgeAreIndependentAndRequireFreshEvidence() {
        val sample = row.replace("\"stats1h\":", """
            "createdAt":"2026-11-01T12:00:00Z","firstPool":{"id":"$second","createdAt":"2026-11-25T12:00:00.000001234Z"},
            "graduatedAt":"2026-12-18T12:00:00.000001234Z","graduatedPool":"$second","mcap":123.45,"stats1h":
        """).replace("\"isSus\":false", "\"devBalancePercentage\":0")
        val token = RadarFeed.Graduated.rows("[$sample]", now).single()
        assertEquals(token, RadarFeed.Older.rows("[$sample]", now).single())
        assertNotEquals(token.created, token.pool)
        assertEquals(second, token.graduatedPoolId)
        assertEquals(second, token.firstPoolId)
        assertEquals(BigDecimal.ZERO, token.creator)
        assertEquals(BigDecimal("123.45"), token.cap)
        assertNull(token.current(now.plusSeconds(300)).graduatedPoolId)
        assertNull(token.current(now.plusSeconds(300)).creator)
        assertTrue(RadarFeed.Older.rows("[$sample]", now.minusNanos(1)).isEmpty())
        assertTrue(RadarFeed.Older.rows("[${sample.replace("11-25", "11-26")}]", now).isEmpty())
        for ((field, value) in listOf(second to mint, second to "bad", "12-18" to "12-17", "12-18" to "12-26",
            "11-25" to "12-19", "12-25" to "12-24", "graduatedAt" to "missing")) {
            assertTrue(field, RadarFeed.Graduated.rows("[${sample.replace(field, value)}]", now).isEmpty())
        }
    }

    @Test fun damagedWatchlistsStayUnreadableInsteadOfBecomingEmptyOrMakingARequest() {
        assertEquals(listOf(second, mint), Radar.saved("""["$second","$mint"]"""))
        assertNull(Radar.saved("""["$mint","$mint"]"""))
        assertNull(Radar.saved("[false]"))
        assertNull(Radar.saved("broken"))
        assertNull(RadarFeed.Saved(listOf(mint, mint)).path)
        assertNull(RadarFeed.Saved(emptyList()).path)
    }

    @Test fun duplicateTickersStaySeparateButOnlyExactMintsAppearOnSaved() {
        val data = "[null,$row,$row,${row.replace(mint, second).replace("pump.fun", "")}]"
        assertEquals(listOf(mint, second), RadarFeed.Search("BEAN").rows(data, now).map { it.id })
        assertEquals(listOf(mint), RadarFeed.Trending.rows(data, now).map { it.id })
        assertEquals(listOf(second), RadarFeed.Saved(listOf(second)).rows(data, now).map { it.id })
        assertNull(PulseQuery.asset("BEAN"))
    }

    @Test fun exactNumbersUnknownVolumeAuditAndSourceTimeRemainDistinct() {
        val token = RadarFeed.Recent.rows("[$row]", now).single()
        assertEquals(BigDecimal("0.000000001340000001"), token.price)
        assertEquals(BigDecimal("9007199254740993.123"), token.liquidity)
        assertEquals(0L, token.buys)
        assertNull(token.volume)
        assertNull(token.concentration)
        assertEquals("Active", token.freezeControl)
        assertEquals("Unknown", token.mintControl)
        assertEquals(BigDecimal("72.93"), token.score)
        assertEquals("-0.25%", Radar.percent(token.move))
        assertTrue(token.flagged)
        assertFalse(token.stale(now))
        assertTrue(token.stale(now.plusSeconds(301)))
        assertTrue(token.copy(updated = null).stale(now))
        assertNull(RadarFeed.Recent.rows("[$row]", now.minusNanos(1)).single().updated)
        val expiry = requireNotNull(token.updated).plusSeconds(300)
        assertEquals(token.liquidity, token.current(expiry.minusNanos(1)).liquidity)
        val stale = token.current(expiry)
        assertTrue(stale.flagged)
        assertNull(stale.verified)
        assertNull(stale.liquidity)
        assertEquals("Unknown", stale.freezeControl)
    }

    private val account = """
        {"jsonrpc":"2.0","id":"getAccountInfo","result":{"context":{"slot":441},"value":{
        "executable":false,"owner":"TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb","space":350,
        "data":{"space":350,"program":"spl-token-2022","parsed":{"type":"mint","info":{
        "isInitialized":true,"decimals":6,"supply":"18446744073709551615","mintAuthority":"$second","freezeAuthority":null,
        "extensions":[{"extension":"transferHook"},{"extension":"tokenMetadata"},{"extension":"futureType"}]}}}}}}
    """

    @Test fun shieldReadsOnlyTheSelectedFinalizedMintAndItsBlockTime() = runBlocking {
        val token = RadarFeed.Recent.rows("[$row]", now).single()
        val calls = mutableListOf<String>()
        val client = RadarClient(0, { now }, solana = {
            calls.add(it)
            if (calls.size == 1) account else """{"jsonrpc":"2.0","id":"getBlockTime","result":${now.epochSecond}}"""
        }) { fail("No price or wallet call"); "" }
        val reading = client.shield(token)
        val expected = listOf(
            """{"jsonrpc":"2.0","method":"getAccountInfo","id":"getAccountInfo","params":["$mint",{"commitment":"finalized","encoding":"jsonParsed"}]}""",
            """{"jsonrpc":"2.0","method":"getBlockTime","id":"getBlockTime","params":[441]}"""
        )
        assertEquals(expected.map { Json.parseToJsonElement(it) }, calls.map { Json.parseToJsonElement(it) })
        assertEquals("Active", reading.mintControl)
        assertEquals("Disabled", reading.freezeControl)
        assertEquals("18446744073709.551615", reading.supply)
        assertEquals("Token-2022", reading.program)
        assertEquals("Metadata on mint", reading.metadata)
        assertEquals(listOf("transferHook", "unreviewed"), reading.extensions)
        assertTrue(reading.conflict(token))
        assertFalse(reading.conflict(token.copy(freezeControl = "Unknown")))
        assertTrue(reading.stale(now.plusSeconds(300)))
        assertTrue(reading.stale(now.minusSeconds(1)))
        assertNull(reading.blocked)
    }

    @Test fun shieldNeverInfersDisabledFromMissingOrStaleAccountsAndFlagsMismatches() = runBlocking {
        val token = RadarFeed.Recent.rows("[$row]", now).single()
        suspend fun check(data: String, time: Long = now.epochSecond) = RadarShield.check(token, { now }) {
            if ("getAccountInfo" in it) data else """{"jsonrpc":"2.0","id":"getBlockTime","result":$time}"""
        }
        for ((from, to) in listOf("getAccountInfo" to "wrong", "freezeAuthority" to "absent", second to "invalid",
            "\"executable\":false" to "\"executable\":true", "isInitialized" to "other", "spl-token-2022" to "spl-token",
            "futureType" to "transferHook", "futureType" to " ",
            "18446744073709551615" to "18446744073709551616", "extensions" to "missing", "\"mint\"" to "\"account\"")) {
            assertTrue(from, runCatching { check(account.replace(from, to)) }.isFailure)
        }
        assertTrue(runCatching { check(account, now.epochSecond - 300) }.isFailure)
        assertTrue(runCatching { check(account, now.epochSecond + 1) }.isFailure)
        assertNotNull(check(account.replace("\"decimals\":6", "\"decimals\":9")).blocked)
        assertNotNull(check(account.replace("transferHook", "nonTransferable")).blocked)
        var reads = 0
        assertTrue(runCatching { RadarShield.check(token.copy(updated = null), { now }) { reads++; account } }.isFailure)
        assertEquals(0, reads)
    }

    private fun quote(first: Boolean) = """
        {"inputMint":"${if (first) usd else mint}","outputMint":"${if (first) mint else usd}",
        "inAmount":"${if (first) "25000000" else "9007199254740993"}","outAmount":"${if (first) "9007199254740993" else "24123456"}",
        "transaction":null,"router":"metis","mode":"ultra","swapMode":"ExactIn"}
    """

    @Test fun reverseQuoteUsesExactOutputAboveDoublePrecisionAndNoWallet() = runBlocking {
        val paths = mutableListOf<String>()
        val client = RadarClient(0) { path ->
            paths.add(path)
            quote(paths.size == 1)
        }
        val result = client.preview(mint, 25)
        val base = "https://api.jup.ag/swap/v2/order?"
        assertEquals(listOf(base + "inputMint=$usd&outputMint=$mint&amount=25000000",
            base + "inputMint=$mint&outputMint=$usd&amount=9007199254740993"), paths)
        assertEquals("24.123456", result.returned)
        assertEquals("-0.876544", result.difference)
        assertEquals("-3.51%", result.change)
    }

    @Test fun paperChecksTheStoredQuantityOnceAfterFreshMatchingEvidence() = runBlocking {
        val source = row.replace("\"isSus\":false,", "").replace("\"freezeAuthorityDisabled\":false", "\"freezeAuthorityDisabled\":true")
        val token = RadarFeed.Recent.rows("[$source]", now).single()
        val sample = RadarClient(0, { now }) { quote(it.endsWith("25000000")) }.preview(mint, 25)
        assertNull(RadarPosition.entry(token, sample, sample.expires))
        assertNull(RadarPosition.entry(token.copy(flagged = true), sample, now))
        assertNull(RadarPosition.entry(token, sample.copy(mint = second), now))
        val entry = requireNotNull(RadarPosition.entry(token, sample, now))
        val raw = RadarPosition.encode(listOf(entry))
        assertEquals(entry, RadarPosition.saved(raw)?.single())
        assertNull(RadarPosition.saved("[${raw.drop(1).dropLast(1)},${raw.drop(1).dropLast(1)}]"))
        for (bad in listOf("\"01\"", "\"0\"", "\"18446744073709551616\"", "1", "\"1&taker=x\"")) {
            assertNull(RadarPosition.saved(raw.replace("\"9007199254740993\"", bad)))
        }
        val later = now.plusSeconds(86400)
        val fresh = source.replace("2026-12-25", "2026-12-26")
        val paths = mutableListOf<String>()
        suspend fun check(feed: String = fresh, info: String = account, position: RadarPosition = entry) =
            RadarClient(0, { later }, solana = {
                if ("getAccountInfo" in it) info else """{"jsonrpc":"2.0","id":"getBlockTime","result":${later.epochSecond - 280}}"""
            }) { path ->
                if (path == "https://api.jup.ag/tokens/v2/search?query=$mint") "[$feed]"
                else { paths.add(path); quote(false).replace("24123456", "26000001") }
            }.paperExit(position)
        val exit = check()
        assertEquals("+1.000001", exit.difference)
        assertEquals(Instant.ofEpochSecond(later.epochSecond + 20), exit.expires)
        for (feed in listOf(source, fresh.replace(mint, second), fresh.replace("decimals\":6", "decimals\":9"),
            fresh.replace("Disabled\":true", "Disabled\":false"), fresh.replace("\"audit\":{", "\"audit\":{\"isSus\":true,"))) {
            assertTrue(runCatching { check(feed) }.isFailure)
        }
        assertTrue(runCatching { check(position = entry.copy(units = "1&amount=3")) }.isFailure)
        assertTrue(runCatching { check(info = account.replace("transferHook", "nonTransferable")) }.isFailure)
        assertEquals(listOf("https://api.jup.ag/swap/v2/order?inputMint=$mint&outputMint=$usd&amount=9007199254740993"), paths)
    }

    @Test fun unverifiableOrExpiredSecondLegNeverReturnsAValue() = runBlocking {
        for ((before, after) in listOf("null" to "\"unsigned\"", "ExactIn" to "ExactOut", usd to second,
            "9007199254740993" to "1", "24123456" to "18446744073709551616", "24123456" to "0")) {
            val client = RadarClient(0) { if (it.endsWith("25000000")) quote(true) else quote(false).replace(before, after) }
            val failure = runCatching { client.preview(mint, 25) }.exceptionOrNull()
            assertTrue(failure is RadarError && failure.radarMessage().contains("return quote"))
        }
        var current = now
        val slow = RadarClient(0, { current }) {
            current = now.plusSeconds(30)
            quote(it.endsWith("25000000"))
        }
        assertTrue(runCatching { slow.preview(mint, 25) }.exceptionOrNull() is RadarError)
    }

    @Test fun rateLimitPausesBothDiscoveryAndExitPreview() = runBlocking {
        var calls = 0
        val client = RadarClient(0) { calls++; throw RadarError("Rate limited") }
        runCatching { client.load(RadarFeed.Recent) }
        runCatching { client.preview(mint, 25) }
        assertEquals(1, calls)
    }
}
