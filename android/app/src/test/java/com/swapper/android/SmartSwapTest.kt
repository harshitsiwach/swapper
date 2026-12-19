package com.swapper.android

import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class SmartSwapTest {
    private val now = Instant.parse("2026-03-25T12:00:00Z")
    private val pair = SwapPair(Asset.Ether, Asset.BaseUSD)

    private fun candidate(venue: String, amount: String, input: String = "1", status: String = "quoted") = """
        {"best":false,"status":"$status","quote":{"from":"ethereum.eth","to":"base.usdc","amount_in":"$input",
        "estimated_amount_out":"$amount","expires_at":"${now.plusSeconds(300)}",
        "route":[{"type":"venue","venue":"$venue","from":"ethereum.eth","to":"base.usdc"}]}}
    """

    private val quote = Rift.decode("""{
        "format":"formatted","id":"019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10","from":"ethereum.eth","to":"base.usdc","amount_in":"1",
        "estimated_amount_out":"1995.000001","estimated_execution_cost":"0.50","expires_at":"${now.plusSeconds(600)}",
        "route":[{"type":"venue","venue":"winner","from":"ethereum.eth","to":"base.usdc","amount_in":"1","amount_out":"1995.500001"},
                 {"type":"delivery","amount_in":"1995.500001","execution_cost":"0.50","integrator_fee":"0","amount_out":"1995.000001"}],
        "quote_candidates":{"single_hop":{"candidates":[null,{"status":"failed"},${candidate("relay", "1995")},
        ${candidate("wrong", "2100", input = "2")},${candidate("duplicate", "2300", status = "failed")},
        ${candidate("bad", "2100.0000001")},${candidate("relay", "1995")}]},
        "multi_hop":{"rank":{"routes":[{"estimated_amount_out":"3100"}]},"routes":[${candidate("other", "1900")}]}}
    }""", pair, "1", true, now)

    @Test fun explanationsUseTheCurrentNetQuoteAndSeparateGas() {
        val answer = SwappyAnswer.quote(quote, false, now).lines.joinToString()
        assertTrue(answer.contains("1995.000001 USDC") && answer.contains("0.50 USDC"))
        assertTrue(answer.contains("fee in ETH") && !answer.contains("1995.500001"))
        assertTrue(SwappyAnswer.quote(quote, true, quote.expires).lines.isEmpty())
        assertNull(SwappyQuestion.parse("show my portfolio and send 1 ETH"))
        assertEquals(SwappyQuestion.Balance("SOL"), SwappyQuestion.parse("How much Solana do I own?"))
    }

    @Test fun portfolioNeverRanksMissingDataOrTreatsAnUnpricedTokenAsZero() {
        val eth = Holding(Asset.Ether, "0.000500000000000001".toBigDecimal())
        val usd = Holding(Asset.BaseUSD, "2".toBigDecimal())
        val rates = mapOf("ETH" to "0.0005".toBigDecimal(), "USDC" to "1".toBigDecimal())
        val rows = listOf(eth, usd)
        assertEquals("Estimated value: $3.00", SwappyAnswer.portfolio(SwappyQuestion.Portfolio, rows, rates).title)
        assertEquals("Highest value: Base", SwappyAnswer.portfolio(SwappyQuestion.LargestNetwork, rows, rates).title)
        assertEquals("Incomplete balance check", SwappyAnswer.portfolio(SwappyQuestion.LargestNetwork, rows, rates - "ETH").title)
        assertEquals("Incomplete balance check", SwappyAnswer.portfolio(SwappyQuestion.Portfolio, rows + Holding(Asset.Sol, null), rates).title)
        assertEquals("Estimated value: $2.00", SwappyAnswer.portfolio(SwappyQuestion.Stablecoins, rows, rates - "ETH").title)
    }

    @Test fun balancesAreLimitedToDistinctApprovedAccountsAndUnexpiredNetworks() {
        val address = "0x" + "1".repeat(40)
        val account = EvmAccount(FeeChain.Base, address)
        val session = EvmSession("test", now.epochSecond + 1, listOf(account, account), account)
        val scope = BalanceScope(session, "solana-account")
        assertEquals(listOf(address), scope.owners(now)[FeeChain.Base])
        assertNull(scope.owners(now)[FeeChain.Ethereum])
        assertEquals(setOf(FeeChain.Solana), scope.owners(now.plusSeconds(1)).keys)
    }

    @Test fun rpcDecodingChecksOwnerMintPrecisionAndDuplicateAccounts() {
        fun account(id: String) = """{"pubkey":"$id","account":{"owner":"TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
            "data":{"parsed":{"info":{"owner":"test","mint":"EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v",
            "tokenAmount":{"decimals":6,"amount":"9007199254740993"}}}}}}"""
        val entries = JSONArray("[${account("A")},${account("B")}]")
        assertEquals("18014398509481986", WalletBalances.splUnits(entries, "test", Asset.SolUSD).toString())
        assertThrows(IllegalArgumentException::class.java) { WalletBalances.splUnits(entries, "other", Asset.SolUSD) }
        assertThrows(IllegalArgumentException::class.java) { WalletBalances.splUnits(entries, "test", Asset.SolTether) }
        assertThrows(IllegalArgumentException::class.java) { WalletBalances.splUnits(entries.put(JSONObject(account("A"))), "test", Asset.SolUSD) }
        assertThrows(IllegalArgumentException::class.java) { WalletBalances.evmUnits("0x0", false) }
        assertEquals("9007199254740993", WalletBalances.evmUnits("0x20000000000001", true).toString())
    }

    @Test fun onlyDistinctSuccessfulLiveNetQuotesAreCompared() {
        val rows = quote.ranked(now)
        assertEquals(listOf("winner", "relay", "other"), rows.map { it.venues.single() })
        assertEquals("0.000001", (rows[0].output - rows[1].output).toPlainString())
        assertTrue(rows[0].selected)
        assertEquals(1, quote.ranked(now.plusSeconds(300)).size)
        assertTrue(quote.ranked(now.plusSeconds(600)).isEmpty())
    }

    @Test fun referenceIsTokensPerUsdAndMustBeFresh() {
        val rates = JSONObject("""{"currency":"USD","rates":{"ETH":"0.0005","USDC":"1","USD":"1"}}""")
        assertEquals("-0.25%", quote.impact(rates, now, now))
        assertEquals("+0.25%", quote.copy(output = "2005").impact(rates, now, now))
        assertNull(quote.impact(rates, now, now.plusSeconds(91)))
        rates.getJSONObject("rates").remove("USDC")
        assertNull(quote.impact(rates, now, now))
    }

    @Test fun checksQrSchemeChainChecksumAndAddressOnly() {
        val address = "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed"
        assertEquals(address, AddressQR.parse("ethereum:$address@8453", Asset.BaseUSD))
        for (bad in listOf("ethereum:$address@1", "ethereum:$address@8453?value=123",
            "solana:$address", "$address/transfer", address.replace("5aA", "5AA"),
            "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913", "0x" + "0".repeat(40))) {
            assertNull(bad, AddressQR.parse(bad, Asset.BaseUSD))
        }
        val btc = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        assertEquals(btc, AddressQR.parse("bitcoin:$btc", Asset.Bitcoin))
        assertNotNull(AddressQR.parse("1BoatSLRHtKNngkdXEeobR76b53LETtpyT", Asset.Bitcoin))
        assertNull(AddressQR.parse(btc.dropLast(1) + '0', Asset.Bitcoin))
        assertNull(AddressQR.parse("bitcoin:$btc?amount=1", Asset.Bitcoin))
        val solana = publicAddress(ByteArray(32).also { it[31] = 2 })
        assertEquals(solana, AddressQR.parse("solana:$solana", Asset.SolUSD))
        assertNull(AddressQR.parse("So11111111111111111111111111111111111111112", Asset.Sol))
        assertNull(AddressQR.parse("EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v", Asset.Sol))
    }

    @Test fun oneTimeGasWatchRejectsOldRequestsAndExcessPrecision() {
        val target = GasWatch(requireNotNull(FeeChain.Base.limit("0.000000123")))
        assertNull(FeeChain.Base.limit("0.0000000001"))
        assertFalse(target.reached("0.000000123", GasWatch(target.limit)))
        assertFalse(target.reached("0.000000124", target))
        assertTrue(target.reached("0.000000123", target))
        assertFalse(target.copy(hit = "0.000000123").reached("0.000000100", target))
        assertNull(FeeChain.Bitcoin.limit("1.2"))
        assertTrue(target.reached("0", target))
    }

    @Test fun fallbackWorksWithoutNanoAndDoesNotRoundAmounts() = runBlocking {
        val expected = SwapDraft(SwapPair(Asset.BaseUSD, Asset.Sol), "100")
        for (status in NanoState.entries.filter { it != NanoState.Ready }) {
            assertEquals(expected, Swappy.prepare(SwappyRequest.example, status).first)
        }
        assertEquals("0.123456789012345678", SwappyRequest("0.123456789012345678 ETH on Base to SOL").fallback().amount)
    }

    @Test fun aiMustMatchBothNetworkAndExactAmount() {
        val request = SwappyRequest("How much SOL would I get for 100 USDC on Base?")
        val model = ExtractedSwap("base.usdc", "solana.sol", "100")
        assertEquals(SwapDraft(SwapPair(Asset.BaseUSD, Asset.Sol), "100"), request.validate(model))
        assertThrows(DraftError::class.java) { request.validate(model.copy(source = "ethereum.usdc")) }
        assertThrows(DraftError::class.java) { request.validate(model.copy(amount = "200")) }
        assertThrows(DraftError::class.java) { request.validate(model.copy(destination = "unverified.sol")) }
    }

    @Test fun receivingAmountCannotReverseASwapInstruction() {
        for (input in listOf("Swap SOL for 0.01 BTC", "Trade BTC for 1 SOL", "Quote BTC for 1 SOL",
            "Swap SOL with 0.01 BTC", "How much BTC would I swap for 1 SOL?")) {
            assertThrows(input, DraftError::class.java) { SwappyRequest(input) }
        }
        val expected = SwapDraft(SwapPair(Asset.Sol, Asset.Bitcoin), "1")
        assertEquals(expected, SwappyRequest("Trade 1 SOL for BTC").draft)
        assertEquals(expected, SwappyRequest("How much BTC would I get for 1 SOL?").draft)
    }

    @Test fun rejectsAmbiguousAssetsPrecisionAndPaymentInstructions() {
        for (bad in listOf("Swap 1 ETH to SOL", "Swap 1 ETH on Base to USDC", "Swap 1 FAKE to SOL",
            "Swap 0.0000001 USDC on Base to SOL", "Swap $100 ETH on Base to SOL",
            "Swap 1 SOL to SOL", "Swap 1 SOL to BTC and sign", "Send 1 SOL to BTC",
            "Swap 1 SOL to BTC to 0x1111111111111111111111111111111111111111",
            "Create order for 1 SOL to BTC", "Swap 1 SOL to 2 BTC")) {
            assertThrows(bad, DraftError::class.java) { SwappyRequest(bad) }
        }
    }

    @Test fun draftNeedsAnExplicitSendAmountAndCompleteNetworkNames() {
        for (input in listOf("Swap 1 SOL to BTC on", "Swap 1 SOL on get to BTC", "Swap 1 SOL on to BTC",
            "Swap 1 Solana on SOL to BTC", "How much BTC on my would I get for 1 SOL?",
            "Get 1 SOL for BTC", "I want 1 SOL for BTC", "Quote me 1 SOL to receive for BTC")) {
            assertThrows(input, DraftError::class.java) { SwappyRequest(input) }
        }
        val draft = SwappyRequest("Swap 1 SOL from Solana to BTC on Bitcoin").fallback()
        assertEquals(draft, SwappyRequest("How much BTC on Bitcoin can I receive using 1 SOL on Solana?").fallback())
    }
}
