package com.swapper.android

import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.math.BigInteger
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64

class DepositTest {
    private val f = OrderFixture()
    private val native = TrackedOrder(f.server, PaymentState.Open, f.quote.output)
    private val evm = PaymentAccount(FeeChain.Ethereum, f.owner, "topic")
    private val token = native.copy(order = f.server.copy(pair = SwapPair(Asset.EthUSD, Asset.BaseUSD), amount = "1.25"))
    private val solana = PaymentAccount(FeeChain.Solana, "FVen3X669xLzsi6N2V91DoiyzHzg1uAgqiT8jZ9nS96Z")
    private val receiver = "586Z7H2vpX9qNhN2T4e9Utugie3ogjbxzGaMtM3E6HR5"
    private val genesis = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
    private val sourceATA = "HU2S9ByyqbnCD2SVfvr9qoLtDTtyTnMZoMaw1xpr6cTb"
    private val targetATA = "HKpJMFu3s2nEZ6WofQc3Xbb4RwGFb9AzTKdNwuZSvGGq"
    private val mint = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    private val sol = native.copy(order = f.server.copy(pair = SwapPair(Asset.Sol, Asset.BaseUSD),
        deposit = receiver, refund = solana.address, amount = "1.25"))
    private val spl = sol.copy(order = sol.order.copy(pair = SwapPair(Asset.SolUSD, Asset.BaseUSD)))

    private fun word(value: Int) = "0x" + value.toString(16).padStart(64, '0')

    private suspend fun refused(block: suspend () -> Any?) {
        val failure = runCatching { block() }.exceptionOrNull()
        assertTrue("Expected a failed check, got $failure", failure is DepositError || failure is IllegalArgumentException)
    }

    @Test fun evmPayloadBindsExactAmountChainAndRecipientWithoutApprovals() {
        val transfer = EvmTransfer.build(native, evm).payload()
        assertEquals(setOf("from", "to", "value", "data", "chainId"), transfer.keys().asSequence().toSet())
        assertEquals("0x1", transfer.getString("chainId"))
        assertEquals("0xb1a2bc2ec50000", transfer.getString("value"))
        assertEquals("0x", transfer.getString("data"))
        assertEquals(f.deposit, transfer.getString("to"))
        assertEquals(f.owner, transfer.getString("from"))
        val erc = EvmTransfer.build(token, evm).payload()
        assertEquals("0x0", erc.getString("value"))
        assertEquals("0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", erc.getString("to"))
        assertEquals("0xa9059cbb" + "0".repeat(24) + "3".repeat(40) + "1312d0".padStart(64, '0'), erc.getString("data"))
        assertThrows(IllegalArgumentException::class.java) { EvmTransfer.build(token, evm.copy(address = f.deposit)) }
        assertThrows(IllegalArgumentException::class.java) { EvmTransfer.build(native, evm.copy(chain = FeeChain.Base)) }
        for (bad in listOf("1.0000001", "1e6", "0", "9".repeat(80))) {
            assertThrows(IllegalArgumentException::class.java) { EvmTransfer.build(token.copy(order = token.order.copy(amount = bad)), evm) }
        }
    }

    @Test fun nativeFeeIsAdditionalAndSimulationExpiresOrInvalidatesOnAccountChange() = runBlocking {
        val methods = mutableListOf<String>()
        var funds = 50_021_000_000_000_000L
        val read: ChainRead = { method, args ->
            methods.add(method)
            when (method) {
                "eth_chainId" -> "0x1"
                "eth_getBalance" -> "0x${funds.toString(16)}"
                "eth_call", "eth_estimateGas" -> {
                    assertEquals(f.deposit, args.getJSONObject(0).get("to"))
                    if (method == "eth_call") "0x" else "0x5208"
                }
                "eth_gasPrice" -> "0x3b9aca00"
                else -> error(method)
            }
        }
        val preview = DepositReview.prepare(native, evm, read) { f.now }
        assertEquals("eth_chainId", methods.first())
        assertTrue("eth_call" in methods && "eth_estimateGas" in methods)
        assertEquals("0.000021 ETH", Asset.Ether.displayUnits(preview.cost.fee))
        assertTrue(preview.valid(evm, f.now))
        assertFalse(preview.valid(evm.copy(address = f.recipient), f.now))
        assertFalse(preview.valid(evm.copy(topic = "different"), f.now))
        assertFalse(preview.valid(evm, preview.expires))
        funds--
        refused { DepositReview.prepare(native, evm, read) { f.now } }
        refused { DepositReview.prepare(native, evm, { method, _ -> assertEquals("eth_chainId", method); "0x2105" }) { f.now } }
        refused { DepositReview.prepare(native.copy(state = PaymentState.TrackingOnly), evm, read) { f.now } }
    }

    @Test fun tokensRequireCorrectDecimalsBalanceAndSuccessfulSimulation() = runBlocking {
        var decimals = 6
        var available = 1_250_000
        var outcome = word(1)
        val read: ChainRead = { method, params ->
            when (method) {
                "eth_chainId" -> "0x1"
                "eth_getBalance" -> "0x100000000000000"
                "eth_call" -> when (params.getJSONObject(0).getString("data").take(10)) {
                    "0x313ce567" -> word(decimals)
                    "0x70a08231" -> word(available)
                    "0xa9059cbb" -> outcome
                    else -> error("Unexpected contract call")
                }
                "eth_estimateGas" -> "0xea60"
                "eth_gasPrice" -> "0x3b9aca00"
                else -> error(method)
            }
        }
        suspend fun check() = DepositReview.prepare(token, evm, read) { f.now }
        assertEquals("0.00006 ETH", Asset.Ether.displayUnits(check().cost.fee))
        outcome = word(0)
        refused { check() }
        outcome = "0x"
        refused { check() }
        val usdt = token.copy(order = token.order.copy(pair = SwapPair(Asset.EthTether, Asset.BaseUSD)))
        assertTrue(DepositReview.prepare(usdt, evm, read) { f.now }.valid(evm, f.now))
        outcome = word(1)
        available--
        refused { check() }
        available++
        decimals = 18
        refused { check() }
    }

    @Test fun evmReceiptsMustMatchTheWalletHashAndTransferContractEvenOnFailure() = runBlocking {
        val submitted = token.copy(state = PaymentState.Submitted, submittedTx = f.tx)
        var receipt: Any = JSONObject.NULL
        val read: ChainRead = { method, params ->
            when (method) {
                "eth_chainId" -> "0x1"
                "eth_getTransactionReceipt" -> { assertEquals(f.tx, params.getString(0)); receipt }
                else -> error(method)
            }
        }
        assertEquals(WalletConfirmation.Pending, submitted.checkSubmission(read))
        val data = JSONObject().put("transactionHash", f.tx).put("to", WalletBalances.token(Asset.EthUSD))
        receipt = data.put("status", "0x0")
        assertEquals(WalletConfirmation.Failed, submitted.checkSubmission(read))
        assertFalse(submitted.canPay(f.now))
        data.put("status", "0x1")
        assertEquals(WalletConfirmation.Confirmed, submitted.checkSubmission(read))
        assertEquals(OrderStatus.Awaiting, submitted.order.status)
        data.put("transactionHash", "0x" + "ee".repeat(32))
        refused { submitted.checkSubmission(read) }
        data.put("transactionHash", f.tx).put("to", f.deposit)
        refused { submitted.checkSubmission(read) }
        refused { token.checkSubmission(read) }
    }

    @Test fun solanaReceiptChecksTheExactSignatureAndDoesNotTreatProcessedAsFinal() = runBlocking {
        val signature = "3".repeat(87) + "a"
        val submitted = spl.copy(state = PaymentState.Submitted, submittedTx = signature)
        val status = JSONObject().put("confirmationStatus", "processed").put("err", JSONObject.NULL)
        val read: ChainRead = { method, params ->
            when (method) {
                "getGenesisHash" -> genesis
                "getSignatureStatuses" -> {
                    assertEquals(signature, params.getJSONArray(0).getString(0))
                    assertTrue(params.getJSONObject(1).getBoolean("searchTransactionHistory"))
                    JSONObject().put("value", JSONArray().put(status))
                }
                else -> error(method)
            }
        }
        assertEquals(WalletConfirmation.Pending, submitted.checkSubmission(read))
        status.put("confirmationStatus", "confirmed")
        assertEquals(WalletConfirmation.Confirmed, submitted.checkSubmission(read))
        status.put("err", JSONObject().put("InstructionError", 1))
        assertEquals(WalletConfirmation.Failed, submitted.checkSubmission(read))
        assertFalse(submitted.canPay(f.now))
        status.remove("err")
        refused { submitted.checkSubmission(read) }
    }

    private var simulated = ByteArray(0)
    private var response = JSONObject("""{"err":null,"fee":5000,"preBalances":[1500000000],"postBalances":[249995000]}""")
    private var sourceOwner = solana.address
    private var sourceUnits = "1250000"
    private var destinationAccount: Any = JSONObject.NULL
    private var solBalance = 1_500_000_000
    private fun tokenRow(owner: String, units: Long, state: Byte = 1): JSONObject {
        val bytes = ByteBuffer.allocate(165).order(ByteOrder.LITTLE_ENDIAN)
            .put(requireNotNull(AddressQR.base58(mint))).put(requireNotNull(AddressQR.base58(owner)))
            .putLong(units).put(108, state).array()
        return JSONObject().put("owner", "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA")
            .put("lamports", 2_039_280)
            .put("data", JSONArray().put(Base64.getEncoder().encodeToString(bytes)).put("base64"))
    }

    private fun tokenSimulation(after: Int, credit: Long = 1_250_000L) = JSONObject().put("err", JSONObject.NULL)
        .put("accounts", JSONArray().put(JSONObject().put("lamports", after).put("owner", "1".repeat(32)))
            .put(tokenRow(solana.address, 0)).put(tokenRow(receiver, credit)))

    private val solRead: ChainRead = { method, params ->
        when (method) {
            "getGenesisHash" -> genesis
            "getBalance" -> JSONObject().put("value", solBalance)
            "getLatestBlockhash" -> JSONObject().put("value", JSONObject().put("blockhash", genesis))
            "getAccountInfo" -> when (params.getString(0)) {
                sourceATA -> JSONObject("""{"value":{"owner":"TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
                    "data":{"parsed":{"type":"account","info":{"owner":"$sourceOwner","mint":"$mint","state":"initialized",
                    "tokenAmount":{"decimals":6,"amount":"$sourceUnits"}}}}}}""")
                targetATA -> JSONObject().put("value", destinationAccount)
                else -> error("Not the expected ATA")
            }
            "getFeeForMessage" -> JSONObject().put("value", 5000)
            "getMinimumBalanceForRentExemption" -> { assertEquals(165, params.getInt(0)); 2_039_280 }
            "simulateTransaction" -> {
                assertFalse(params.getJSONObject(1).getBoolean("sigVerify"))
                simulated = Base64.getDecoder().decode(params.getString(0))
                val accounts = params.getJSONObject(1).getJSONObject("accounts").getJSONArray("addresses")
                val expected = if (simulated.size == 385) listOf(solana.address, sourceATA, targetATA) else listOf(solana.address)
                assertEquals(expected, List(accounts.length()) { accounts.getString(it) })
                JSONObject().put("value", response)
            }
            else -> error(method)
        }
    }

    @Test fun solSimulationAndWalletUseTheSameWeb3MessageAndRejectWrongDebits() = runBlocking {
        suspend fun check() = DepositReview.prepare(sol, solana, solRead) { f.now }
        val preview = check()
        val tx = preview.transfer as SolanaTransfer
        // Independently serialized with @solana/web3.js and public test keys.
        val expected = "AQABA9damAGCsQq31Uv+08lkBzoO4XLz2qYjJa8CGmj3B1EaPUAXw+hDiVqStwqnTRt+vJyYLM8uxJaMwM1V8Sr0ZgwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEUpaZim+OKnhNtdn5Xhj8I/cEQaEDlEaAEImHmwjH7wAQICAAEMAgAAAIB8gUoAAAAA"
        assertArrayEquals(byteArrayOf(1) + ByteArray(64) + Base64.getDecoder().decode(expected), simulated)
        assertArrayEquals(simulated, tx.bytes())
        val key = AddressQR.base58(solana.address)
        assertTrue(tx.authorized(mainnetAccount(key, arrayOf("solana:mainnet"))))
        assertTrue(tx.authorized(mainnetAccount(key, null)))
        assertFalse(tx.authorized(mainnetAccount(key, arrayOf("solana:devnet"))))
        assertFalse(tx.authorized(mainnetAccount(AddressQR.base58(receiver), arrayOf("solana:mainnet"))))
        assertEquals(WalletOutcome.Uncertain, tx.receipt(ByteArray(64)))
        assertEquals("0.000005 SOL", Asset.Sol.displayUnits(preview.cost.fee))
        assertFalse(preview.valid(solana, f.now.plusSeconds(35)))
        response.put("postBalances", JSONArray("[249994999]"))
        refused { check() }
        response = JSONObject("""{"err":{"InstructionError":[0,"InsufficientFunds"]}}""")
        refused { check() }
        refused { DepositReview.prepare(sol, solana, { method, _ -> assertEquals("getGenesisHash", method); "devnet" }) { f.now } }
    }

    @Test fun splCreatesTheDestinationAtaAndTransfersCheckedInOneApproval() = runBlocking {
        response = tokenSimulation(1_497_955_720)
        suspend fun check() = DepositReview.prepare(spl, solana, solRead) { f.now }
        val preview = check()
        assertEquals(BigInteger.valueOf(2_039_280), preview.cost.rent)
        assertEquals(385, simulated.size)
        assertArrayEquals(simulated, (preview.transfer as SolanaTransfer).bytes())
        val message = simulated.drop(65).toByteArray()
        assertArrayEquals(byteArrayOf(1, 0, 5, 8), message.copyOf(4))
        val accounts = (0..7).map { i -> base58String(message.copyOfRange(4 + i * 32, 36 + i * 32)) }
        assertEquals(listOf(solana.address, sourceATA, targetATA, receiver, mint, "1".repeat(32),
            "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA", "ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL"), accounts)
        assertArrayEquals(byteArrayOf(2, 7, 6, 0, 2, 3, 4, 5, 6, 1, 1, 6, 4, 1, 4, 2, 0, 10, 12, -48, 18, 19, 0, 0, 0, 0, 0, 6),
            message.copyOfRange(292, message.size))
        solBalance = 2_044_279
        refused { check() }
        solBalance++
        response = tokenSimulation(0).put("fee", 5000).put("preBalances", JSONArray("[2044280]"))
            .put("postBalances", JSONArray("[0]"))
        assertEquals(preview.cost, check().cost)
        sourceUnits = "1249999"
        refused { check() }
        sourceUnits = "1250000"
        sourceOwner = receiver
        refused { check() }
    }

    @Test fun splCannotPassOffUnexpectedDebitsAsRentOrFees() = runBlocking {
        suspend fun check() = DepositReview.prepare(spl, solana, solRead) { f.now }
        response = tokenSimulation(1_497_955_719).put("fee", 5000).put("preBalances", JSONArray("[1500000000]"))
            .put("postBalances", JSONArray("[1497955719]"))
        refused { check() }
        response = tokenSimulation(1_497_955_720).put("fee", 5001)
        refused { check() }
        response = JSONObject("""{"err":null}""")
        refused { check() }
        destinationAccount = JSONObject("""{"owner":"TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
            "data":{"parsed":{"type":"account","info":{"state":"initialized","owner":"$receiver","mint":"$mint",
            "tokenAmount":{"amount":"23","decimals":6}}}}}""")
        response = tokenSimulation(1_499_995_000, 1_250_023).put("fee", 5000).put("preBalances", JSONArray("[1500000000]"))
            .put("postBalances", JSONArray("[1499995000]"))
        assertEquals(BigInteger.ZERO, check().cost.rent)
        response.put("postBalances", JSONArray("[1497955720]"))
        refused { check() }
    }

    @Test fun splSimulationRequiresExactDebitCreditOwnersAndAccountRent() = runBlocking {
        for ((index, altered) in listOf(1 to tokenRow(solana.address, 1), 1 to tokenRow(receiver, 0),
            2 to tokenRow(receiver, 1_249_999), 2 to tokenRow(receiver, 1_250_000, 2),
            2 to tokenRow(solana.address, 1_250_000), 2 to tokenRow(receiver, 1_250_000).put("lamports", 1))) {
            response = tokenSimulation(1_497_955_720)
            response.getJSONArray("accounts").put(index, altered)
            refused { DepositReview.prepare(spl, solana, solRead) { f.now } }
        }
    }

    @Test fun approvalRequiresAnUnconsumedPreviewInTheForegroundWithTheOriginalAccount() = runBlocking {
        f.server = sol.order
        val book = f.reopen()
        val item = book.create(OrderReview(f.quote.copy(pair = f.server.pair, amount = f.server.amount), f.recipient, solana.address))
        var account: PaymentAccount? = solana
        val flow = DepositFlow(book, { account }, { solRead }, { f.time })
        suspend fun preview(): DepositReview {
            flow.check(item)
            return (flow.stage as DepositStage.Ready).review
        }
        var launches = 0
        suspend fun confirm(review: DepositReview, foreground: Boolean = true) = flow.approve(review, { foreground }) { tx, valid ->
            assertTrue(valid())
            assertArrayEquals(simulated, (tx as SolanaTransfer).bytes())
            launches++
            WalletOutcome.Declined
        }
        val dismissed = preview()
        flow.dismiss(item.id)
        confirm(dismissed)
        confirm(preview(), foreground = false)
        val stale = preview()
        f.time = stale.expires
        confirm(stale)
        val changed = preview()
        account = solana.copy(address = receiver)
        confirm(changed)
        assertEquals(0, launches)
        account = solana
        val fresh = preview()
        confirm(fresh)
        confirm(fresh)
        assertEquals(1, launches)
        assertFalse(book.orders.value.single().canPay(f.time))
        book.recheckUnpaid(book.orders.value.single())
        val paidElsewhere = preview()
        f.server = f.server.copy(status = OrderStatus.Funded)
        confirm(paidElsewhere)
        assertEquals(1, launches)
        assertFalse(book.orders.value.single().canPay(f.time))
    }
}
