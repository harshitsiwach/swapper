package com.swapper.android

import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class QuoteTest {
    private val pair = SwapPair(Asset.Ether, Asset.BaseUSD)
    private val now = Instant.parse("2026-03-25T12:00:00Z")
    private val fixture = """{
        "format":"formatted","id":"019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10","from":"ethereum.eth","to":"base.usdc",
        "amount_in":"0.050","estimated_amount_out":"101.123456","estimated_execution_cost":"1.3",
        "expires_at":"2026-03-25T12:10:00.000Z",
        "route":[{"type":"venue","venue":"relay_bridge","from":"ethereum.eth","to":"base.usdc",
                  "amount_in":"0.05","amount_out":"102.423456"},
                 {"type":"delivery","amount_in":"102.423456","execution_cost":"1.30",
                  "integrator_fee":"0","amount_out":"101.123456"}]
    }"""

    @Test fun exactAmountsRespectNetworkPrecision() {
        assertEquals("0.00000001", exactAmount(".00000001", Asset.Bitcoin.decimals))
        assertEquals("123456789012345678.123456789012345678", exactAmount("123456789012345678.123456789012345678", 18))
        for (bad in listOf("0", "1e-3", "1,200", "-2", "0.000000001", "1.000000000", "2.0.1", "NaN")) {
            assertNull(bad, exactAmount(bad, Asset.Bitcoin.decimals))
        }
    }

    @Test fun reviewPreservesNetOutputAndSeparatesDeliveryFromVenues() {
        val result = Rift.decode(fixture, pair, "0.05", true, now)
        assertEquals("019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10", result.id)
        assertEquals("101.123456", result.output)
        assertEquals("1.30", result.cost)
        assertEquals("relay_bridge", result.hops.single().venue)
    }

    @Test fun shortenedEstimatesNeverRoundUpOrSuggestZero() {
        assertEquals("~0.03252432", shortEstimate("0.032524325887021505"))
        assertEquals("<0.00000001", shortEstimate("0.000000000000000001"))
        assertEquals("0.00000001", shortEstimate("0.00000001"))
    }

    @Test fun rejectsExpiredMismatchedOrInvalidResponses() {
        for (bad in listOf(fixture.replace("base.usdc", "ethereum.usdc"), fixture.replace("019a3c7e", "no-id"),
            fixture.replace("0.050", "0.051"), fixture.replace("formatted", "raw"),
            fixture.replace("101.123456", "0"), fixture.replace("12:10", "12:00"))) {
            assertThrows(IllegalArgumentException::class.java) { Rift.decode(bad, pair, "0.05", false, now) }
        }
    }

    @Test fun onlyTheRequestedRouteWithOneFinalDeliveryCanReachReview() {
        val noFee = fixture.replace("\"integrator_fee\":\"0\"", "\"integrator_fee\":\"0.00\"")
        assertTrue(Rift.decode(noFee, pair, "0.05", true, now).optimal)
        for (bad in listOf(
            fixture.replace("\"format\"", "\"quote_mode\":\"fast\",\"format\""),
            fixture.replace("\"route\":[", "\"route\":[{\"type\":\"delivery\"},"),
            fixture.replace("\"delivery\"", "\"other\""),
            fixture.replace("\"relay_bridge\"", "\"\""),
            fixture.replace("\"1.3\"", "\"-1\""),
            fixture.replace("\"integrator_fee\":\"0\"", "\"integrator_fee\":\"0.1\"")
        )) {
            assertThrows(IllegalArgumentException::class.java) { Rift.decode(bad, pair, "0.05", true, now) }
        }
    }

    @Test fun everyHopMustReconcileToTheQuotedNetAmount() {
        val multi = fixture.replace("\"route\":[", """
            "route":[{"type":"venue","venue":"bridge","from":"ethereum.eth","to":"base.eth",
                      "amount_in":"0.05","amount_out":"0.049"},
        """).replace("\"venue\":\"relay_bridge\",\"from\":\"ethereum.eth\"", "\"venue\":\"swap\",\"from\":\"base.eth\"")
            .replace("\"amount_in\":\"0.05\",\"amount_out\":\"102", "\"amount_in\":\"0.0490\",\"amount_out\":\"102")
        assertEquals(2, Rift.decode(multi, pair, "0.05", true, now).hops.size)
        for (bad in listOf(
            multi.replace("\"from\":\"base.eth\"", "\"from\":\"ethereum.eth\""),
            multi.replace("0.0490", "0.0491"),
            fixture.replace("\"0.05\"", "\"0.051\""),
            fixture.replaceFirst("102.423456", "102.423455"),
            fixture.replace("102.423456", "102.423457"),
            fixture.replaceFirst("101.123456", "101.123457"),
            fixture.replace("\"1.30\"", "\"1.31\""),
            fixture.replace("\"integrator_fee\":\"0\",", "")
        )) {
            assertThrows(IllegalArgumentException::class.java) { Rift.decode(bad, pair, "0.05", true, now) }
        }
    }

    @Test fun storedPairsKeepDirectionAndRejectUnknownAssets() {
        assertEquals(pair, SwapPair.restore(pair.key))
        assertNull(SwapPair.restore("bitcoin.btc/bitcoin.btc"))
        assertNull(SwapPair.restore("unknown.usdc/bitcoin.btc"))
    }

    @Test fun solanaKeysPreserveLeadingZerosAndRejectInvalidLengths() {
        assertEquals("1".repeat(31) + "2", publicAddress(ByteArray(32).also { it[31] = 1 }))
        assertThrows(IllegalArgumentException::class.java) { publicAddress(ByteArray(31)) }
        assertThrows(IllegalArgumentException::class.java) { publicAddress(ByteArray(32)) }
    }
}
