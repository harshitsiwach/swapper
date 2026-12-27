package com.swapper.android

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Instant
import java.util.Base64

// No live gateway, RPC, wallet, or device ledger is used by this test host.
class OrderFlowTest {
    @get:Rule val ui = createComposeRule()
    private val owner = "0x" + "1".repeat(40)
    private val recipient = "0x" + "2".repeat(40)
    private val deposit = "0x" + "3".repeat(40)
    private val hash = "0x" + "ab".repeat(32)
    private val now = Instant.now()
    private val quote = Quote(SwapPair(Asset.Ether, Asset.BaseUSD), "0.05", "102.123456", "1.25",
        emptyList(), now.plusSeconds(600), true, id = "019a3c7e-5b1a-7c3e-9a51-6f3d2b8e4a10")
    private var server = RiftOrder("019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b70", quote.id, quote.pair, quote.amount,
        deposit, recipient, owner, now, now.plusSeconds(604800), OrderStatus.Awaiting, null, null, null,
        "019a3c7e-6d2f-7b41-8c3e-2a9f4d5e6b71")
    private var creates = 0
    private var checks = 0
    private var handoffs = 0
    private var receiptChecks = 0
    private var result: WalletOutcome = WalletOutcome.Declined
    private val gateway = object : OrderGateway {
        override suspend fun create(review: OrderReview): RiftOrder {
            assertEquals(OrderReview(quote, recipient, owner), review)
            creates++
            return server
        }

        override suspend fun get(id: String): RiftOrder {
            assertEquals(server.id, id)
            checks++
            return server
        }

        override suspend fun find(reference: OrderReference) = listOf(server)
    }
    private val book = OrderBook(gateway, "[]", { true })
    private val rpc: ChainRead = { method, params ->
        when (method) {
            "eth_chainId" -> "0x1"
            "eth_getBalance" -> "0x1000000000000000"
            "eth_call" -> { assertEquals(deposit, params.getJSONObject(0).get("to")); "0x" }
            "eth_estimateGas" -> "0x5208"
            "eth_gasPrice" -> "0x3b9aca00"
            "eth_getTransactionReceipt" -> {
                assertEquals(hash, params.getString(0))
                receiptChecks++
                JSONObject().put("transactionHash", hash).put("to", deposit).put("status", "0x1")
            }
            else -> error("Unexpected RPC: $method")
        }
    }
    private val flow = DepositFlow(book, { PaymentAccount(it.from.chain, owner, "test-only") }, { rpc })

    @Test fun intelligenceSuggestionRequiresAnotherTapAndCannotApplyADraft() {
        val app = ApplicationProvider.getApplicationContext<SwapperApplication>()
        var quotes = 0
        ui.setContent {
            val model: SwapModel = viewModel {
                SwapModel(app, book) { _, _, _ -> quotes++; quote }.also { it.openSwappy() }
            }
            SwapperTheme(dark = true) { SwappyPanel(model, close = {}, apply = { fail("Unexpected draft") }) }
        }
        val initial = ui.runOnIdle { quotes }
        val input = ui.onNodeWithContentDescription("Swap or question")
        input.performTextInput("Earn rent for me with a bot")
        tap("Ask Swappy")
        await("Swappy's limits")
        ui.onNodeWithText("Use \"Swappy Autopilot\"").assertDoesNotExist()
        ui.onNodeWithText("Use a swap example").assertDoesNotExist()
        tap("Edit request")
        input.assertTextEquals("Earn rent for me with a bot")
        input.performTextReplacement("Run that order again")
        tap("Ask Swappy")
        await("One more detail")
        ui.onNodeWithText("Use a swap example").assertDoesNotExist()
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
        tap("Browse Swappy tools")
        await("Editable commands (19)")
        ui.onNode(hasText("Agent dashboard") and hasStateDescription("Collapsed")).performScrollTo().performClick()
        tap("Use \"Agent dashboard\"")
        input.assertTextEquals("Agent dashboard")
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
        input.performTextReplacement("Show me how liquidity can disappear")
        tap("Ask Swappy")
        tap("Use \"Launch replay\"")
        input.assertTextEquals("Launch replay")
        ui.onNodeWithText("Yes, by 50% or more").assertDoesNotExist()
        tap("Ask Swappy")
        await("Case 1 / 10")
        ui.onNodeWithText("89%").assertDoesNotExist()
        tap("Yes, by 50% or more")
        await("89%")
        tap("Next launch")
        await("Case 2 / 10")
        ui.onNodeWithText("89%").assertDoesNotExist()
        ui.onNodeWithText("Create order").assertDoesNotExist()
        ui.onNodeWithText("Get live quote").assertDoesNotExist()
        ui.runOnIdle {
            assertEquals(initial, quotes)
            assertEquals(0, creates + checks + handoffs)
            assertTrue(book.orders.value.isEmpty())
        }
    }

    @Test fun widgetCanOnlyCheckSavedStatusWithNoPaymentOrSigningActions() {
        runBlocking {
            val reference = requireNotNull(OrderReference.parse(server.id))
            book.recover(reference, server)
        }
        var updates = 0
        ui.setContent { SwapperTheme(dark = true) { Column { StatusDetail(book, close = {}) { updates++ } } } }
        ui.onNodeWithText("Not yet confirmed").assertExists()
        ui.onNodeWithText("Check status").performClick()
        ui.waitUntil(3_000) { updates == 1 }
        ui.onNodeWithText("Create order").assertDoesNotExist()
        ui.onNodeWithText(deposit).assertDoesNotExist()
        ui.onNodeWithText(recipient).assertDoesNotExist()
        assertEquals(1, checks)
        assertEquals(0, creates)
        assertEquals(0, handoffs)
        assertEquals(PaymentState.TrackingOnly, book.orders.value.single().state)
    }

    private fun launch(recover: Boolean = false) {
        val app = ApplicationProvider.getApplicationContext<SwapperApplication>()
        ui.setContent {
            val scope = rememberCoroutineScope()
            val model: SwapModel = viewModel {
                SwapModel(app, book) { pair, input, optimal ->
                    assertEquals(quote.pair, pair)
                    assertEquals(quote.amount, input)
                    quote.copy(optimal = optimal)
                }
            }
            LaunchedEffect(model) { if (recover) model.openOrders() else model.fetch(optimal = true) }
            MaterialTheme {
                if (model.viewingOrders) {
                    OrderPanel(model, flow, openWallet = { error("Unexpected wallet connection") }) { preview ->
                        scope.launch {
                            flow.approve(preview, { true }) { transfer, valid ->
                                assertTrue(valid())
                                assertEquals(deposit, (transfer as EvmTransfer).target)
                                handoffs++
                                result
                            }
                        }
                    }
                } else {
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        model.quote?.takeIf { it.optimal }?.let { OrderForm(it, model) }
                    }
                }
            }
        }
    }

    private fun await(label: String) {
        ui.waitUntil(10_000) { ui.onAllNodesWithText(label).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun tap(label: String) {
        await(label)
        ui.onNodeWithText(label).performScrollTo().performClick()
    }

    private fun reviewOrder() {
        launch()
        await("Review order")
        ui.onNodeWithText("Review order").assertIsNotEnabled()
        val fields = ui.onAllNodes(hasSetTextAction())
        fields[0].performTextInput(recipient)
        fields[1].performTextInput(owner)
        tap("Review order")
        await("Create order")
        ui.onNodeWithText("Create order").assertIsNotEnabled()
        ui.onNode(isToggleable()).performScrollTo().assertIsOff().performClick()
        ui.onNodeWithText("Create order").assertIsEnabled()
        assertEquals(0, creates)
        assertEquals(0, handoffs)
    }

    private fun createOrder() {
        reviewOrder()
        ui.onNodeWithText("Create order").performClick()
        await("Check deposit")
        assertEquals(1, creates)
        assertEquals(0, handoffs)
    }

    @Test fun privyEmailLoginAndReviewRequireASeparateExplicitSend() {
        val app = ApplicationProvider.getApplicationContext<SwapperApplication>()
        val pair = PrivyAccounts("fixture", owner, "FVen3X669xLzsi6N2V91DoiyzHzg1uAgqiT8jZ9nS96Z")
        val item = runBlocking { book.create(OrderReview(quote, recipient, owner)) }
        val client = object : PrivyClient {
            override val changes = MutableStateFlow<PrivyAccounts?>(null)
            override val accounts get() = changes.value
            override suspend fun open(createMissing: Boolean) = accounts
            override suspend fun sendCode(email: String) { assertEquals("user@example.test", email) }
            override suspend fun verify(email: String, code: String): PrivyAccounts {
                check(email == "user@example.test" && code == "123456")
                changes.value = pair
                return pair
            }
            override suspend fun logout() { changes.value = null }
            override suspend fun prepareEvm(accounts: PrivyAccounts, transfer: EvmTransfer) =
                PrivyEvmRequest("0x1") {
                    assertEquals(PaymentState.WalletPending, book.orders.value.single().state)
                    assertEquals(deposit, transfer.target)
                    handoffs++
                    hash
                }
            override suspend fun sign(accounts: PrivyAccounts, transfer: SolanaTransfer) = error("Not a Solana order")
        }
        ui.setContent {
            val scope = rememberCoroutineScope()
            val wallet = remember { PrivyWallet(client, scope, { true }) {} }
            val payment = remember { DepositFlow(book, { wallet.payer(it.from.chain) }, { rpc }) }
            val model: SwapModel = viewModel { SwapModel(app, book) { _, _, _ -> quote } }
            MaterialTheme {
                if (!model.viewingOrders) {
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
                        PrivyPanel(wallet, external = false, paying = false)
                        if (wallet.accounts != null) Action("Open order") { model.openOrders(item.id) }
                    }
                } else {
                    OrderPanel(model, payment, openWallet = { error("Already connected") }) { review ->
                        scope.launch {
                            payment.approve(review, { true }) { _, valid -> wallet.submit(review, valid) }
                        }
                    }
                }
            }
        }
        tap("Continue with Privy")
        await("Send email code")
        ui.onNodeWithText("Send email code").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).performTextInput("user@example.test")
        tap("Send email code")
        await("Verify and connect")
        ui.onNodeWithText("Verify and connect").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).performTextInput("000000")
        tap("Verify and connect")
        await("Couldn't finish sign-in. Check the latest code or go back and reconnect to finish setup.")
        ui.onNode(hasSetTextAction()).performTextInput("123456")
        tap("Verify and connect")
        await("Privy connected")
        ui.onNodeWithText(owner).assertExists()
        ui.onNodeWithText(pair.solana).assertExists()
        ui.onNodeWithText("Send with Privy").assertDoesNotExist()
        tap("Sign out of Privy")
        tap("Continue with Privy")
        await("Send email code")
        ui.onNode(hasSetTextAction()).performTextInput("user@example.test")
        tap("Send email code")
        await("Verify and connect")
        ui.onNode(hasSetTextAction()).performTextInput("123456")
        tap("Verify and connect")
        tap("Open order")
        tap("Check deposit")
        await("Send with Privy")
        ui.onNodeWithText("Continue to wallet").assertDoesNotExist()
        tap("Cancel")
        assertEquals(0, handoffs)
        tap("Check deposit")
        tap("Send with Privy")
        await("Waiting for Rift")
        assertEquals(1, handoffs)
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        ui.onNodeWithText("Send with Privy").assertDoesNotExist()
    }

    @Test fun swappyPausesQueuedQuotesAndSavedOrdersThenResumesOnlyTheSelectedAmount() {
        val app = ApplicationProvider.getApplicationContext<SwapperApplication>()
        val requests = mutableListOf<String>()
        lateinit var model: SwapModel
        ui.setContent {
            model = viewModel {
                SwapModel(app, book) { pair, input, optimal ->
                    requests.add(input)
                    quote.copy(pair = pair, amount = input, optimal = optimal)
                }
            }
            WatchOrders(model)
        }
        ui.runOnIdle {
            model.edit("0.15")
            model.openSwappy()
        }
        runBlocking {
            val reference = requireNotNull(OrderReference.parse(server.id))
            book.recover(reference, book.lookup(reference).single())
        }
        ui.waitForIdle()
        ui.runOnIdle {
            assertFalse(model.loading)
            assertEquals(listOf("0.05"), requests)
            assertEquals(0, checks)
            model.closeSwappy()
        }
        ui.waitUntil(5_000) { checks == 1 && model.quote?.amount == "0.15" }
        ui.runOnIdle {
            val current = model.quote
            model.openSwappy()
            assertSame(current, model.quote)
            model.closeSwappy()
            model.edit("0.25")
            model.openSwappy()
            model.closeSwappy(SwapDraft(quote.pair, "0.3"))
        }
        ui.waitForIdle()
        ui.runOnIdle {
            assertEquals(listOf("0.05", "0.15", "0.3"), requests)
            assertEquals(0, creates)
            assertEquals(0, handoffs)
        }
    }

    @Test fun editCancelsCreationAndOnlyTheReviewedQuoteCanCreate() {
        reviewOrder()
        ui.onNodeWithText("Edit").performClick()
        ui.onAllNodes(hasSetTextAction())[1].performTextReplacement("not-a-wallet")
        ui.onNodeWithText("Review order").assertIsNotEnabled()
        ui.onAllNodes(hasSetTextAction())[1].performTextReplacement(owner)
        tap("Review order")
        ui.onNode(isToggleable()).assertIsOff()
        ui.onNodeWithText("Create order").assertIsNotEnabled()
        assertEquals(0, creates)
        assertTrue(book.orders.value.isEmpty())
    }

    @Test fun cancellingThePreviewDoesNotDispatchAndARejectionRequiresANewCheck() {
        createOrder()
        tap("Check deposit")
        await("Review deposit")
        ui.onNodeWithText("Estimated total: 0.050021 ETH").assertExists()
        ui.onNodeWithText("Rift deposit on Ethereum").assertExists()
        ui.onNodeWithText(deposit).assertExists()
        tap("Cancel")
        assertEquals(0, handoffs)
        tap("Check deposit")
        tap("Continue to wallet")
        await("Wallet declined the request. Check your wallet history before trying again.")
        assertEquals(1, handoffs)
        ui.onNodeWithText("Continue to wallet").assertDoesNotExist()
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        tap("Did the request fail?")
        ui.onNodeWithText("Recheck unpaid order").assertIsNotEnabled()
        ui.onNode(isToggleable()).performScrollTo().assertIsOff().performClick()
        val before = checks
        ui.onNodeWithText("Recheck unpaid order").performClick()
        await("Check deposit")
        assertTrue(checks > before)
        assertEquals(1, handoffs)
    }

    @Test fun submissionLocksPaymentAndOnlyRiftCanConfirmDelivery() {
        result = WalletOutcome.Submitted(hash)
        createOrder()
        tap("Check deposit")
        tap("Continue to wallet")
        await("Wallet submission")
        assertEquals(1, handoffs)
        assertEquals(0, receiptChecks)
        tap("Check transaction")
        await(WalletConfirmation.Confirmed.message)
        assertEquals(1, receiptChecks)
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        ui.onNodeWithText("Delivered").assertDoesNotExist()
        ui.runOnIdle {
            server = server.copy(status = OrderStatus.Delivered, depositTx = hash,
                payoutTx = "0x" + "ff".repeat(32), settled = "102.01")
        }
        ui.onNodeWithContentDescription("Update status").performScrollTo().performClick()
        await("102.01 USDC on Base")
        ui.onNodeWithContentDescription("Update status").assertDoesNotExist()
        ui.onNodeWithText("View on basescan.org").assertExists()
    }

    @Test fun anInterruptedWalletRequestDoesNotOfferAnAlternativePayment() {
        result = WalletOutcome.Uncertain
        createOrder()
        tap("Check deposit")
        tap("Continue to wallet")
        await("Check your wallet")
        assertEquals(1, handoffs)
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        ui.onNodeWithText(deposit).assertDoesNotExist()
        assertEquals(PaymentState.WalletPending, book.orders.value.single().state)
        tap("Did the request fail?")
        ui.onNodeWithText("Recheck unpaid order").assertIsNotEnabled()
        ui.onNodeWithText("Keep tracking").performClick()
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        tap("Did the request fail?")
        ui.onNode(isToggleable()).performScrollTo().assertIsOff().performClick()
        ui.onNodeWithText("Recheck unpaid order").performClick()
        await("Check deposit")
        assertEquals(PaymentState.Open, book.orders.value.single().state)
        assertEquals(1, handoffs)
    }

    @Test fun revealingManualInstructionsExcludesWalletDispatchAndCanBeMarkedSent() {
        createOrder()
        ui.onNodeWithText(deposit).assertDoesNotExist()
        tap("Pay manually")
        ui.onNodeWithText("I haven't paid").performClick()
        await("Manual deposit")
        ui.waitUntil(5_000) { ui.onAllNodesWithText("I haven't paid").fetchSemanticsNodes().isEmpty() }
        ui.onNodeWithText(deposit).assertExists()
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        ui.onNodeWithText("I've sent my deposit").performScrollTo().assertIsDisplayed().performClick()
        await("Waiting for Rift")
        ui.onNodeWithText("Waiting for Rift").assertIsDisplayed()
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        ui.onNodeWithText(deposit).assertDoesNotExist()
        assertEquals(0, handoffs)
    }

    @Test fun recoveringAnUnpaidOrderNeverOffersADeposit() {
        launch(recover = true)
        await("Look up with Rift")
        ui.onNode(hasSetTextAction()).performTextInput(server.id)
        tap("Look up with Rift")
        await("Track this swap")
        ui.onNodeWithText(recipient).assertExists()
        ui.onNodeWithText(deposit).assertDoesNotExist()
        assertTrue(book.orders.value.isEmpty())
        tap("Track this swap")
        await("Recovered for tracking only. No payment actions.")
        ui.onNodeWithText(deposit).assertDoesNotExist()
        ui.onNodeWithText("Pay manually").assertDoesNotExist()
        ui.onNodeWithText("Check deposit").assertDoesNotExist()
        assertEquals(0, creates)
        assertEquals(0, handoffs)
    }

    @Test fun androidRuntimeRestoresAndSimulatesSolAndTetherWithoutSigning() = runBlocking {
        val payer = PaymentAccount(FeeChain.Solana, "FVen3X669xLzsi6N2V91DoiyzHzg1uAgqiT8jZ9nS96Z")
        val target = "586Z7H2vpX9qNhN2T4e9Utugie3ogjbxzGaMtM3E6HR5"
        val block = "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
        fun tokenAccount(owner: String, amount: Long): JSONObject {
            val bytes = ByteBuffer.allocate(165).order(ByteOrder.LITTLE_ENDIAN)
                .put(requireNotNull(AddressQR.base58("Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB")))
                .put(requireNotNull(AddressQR.base58(owner))).putLong(amount).put(108, 1).array()
            return JSONObject().put("owner", "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA")
                .put("lamports", 2_039_280).put("data", JSONArray().put(Base64.getEncoder().encodeToString(bytes)).put("base64"))
        }
        for (asset in listOf(Asset.Sol, Asset.SolTether)) {
            val order = server.copy(pair = SwapPair(asset, Asset.BaseUSD), deposit = target, refund = payer.address)
            val saved = JSONArray().put(TrackedOrder(order, PaymentState.Open, quote.output).encode())
            val restored = OrderBook(gateway, saved.toString(), { error("A preview must not reserve payment") })
            var unsigned = ByteArray(0)
            val read: ChainRead = { method, params ->
                when (method) {
                    "getGenesisHash" -> block
                    "getBalance" -> JSONObject().put("value", 1_000_000_000)
                    "getLatestBlockhash" -> JSONObject().put("value", JSONObject().put("blockhash", block))
                    "getAccountInfo" -> when (params.getString(0)) {
                        // Public test vector derived independently with @solana/spl-token.
                        "D2iy7FM23h5qpEqFd9kTiJdyH1e14ogNMWM9ccKpchCc" -> JSONObject(
                            """{"value":{"owner":"TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA",
                            "data":{"parsed":{"type":"account","info":{"state":"initialized","owner":"${payer.address}",
                            "mint":"Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB","tokenAmount":{"decimals":6,"amount":"50000"}}}}}}""")
                        "5sxX9QfsBHgsyb6ZubGRRgjmNUYAzen7eM9GT8YdbrVh" -> JSONObject().put("value", JSONObject.NULL)
                        else -> error("Unexpected associated account")
                    }
                    "simulateTransaction" -> {
                        unsigned = Base64.getDecoder().decode(params.getString(0))
                        val addresses = params.getJSONObject(1).getJSONObject("accounts").getJSONArray("addresses")
                        assertEquals(payer.address, addresses.getString(0))
                        val after = if (asset == Asset.Sol) 949_995_000 else 997_955_720
                        val accounts = JSONArray().put(JSONObject().put("lamports", after).put("owner", "1".repeat(32)))
                        if (asset == Asset.SolTether) {
                            assertEquals("D2iy7FM23h5qpEqFd9kTiJdyH1e14ogNMWM9ccKpchCc", addresses.getString(1))
                            assertEquals("5sxX9QfsBHgsyb6ZubGRRgjmNUYAzen7eM9GT8YdbrVh", addresses.getString(2))
                            accounts.put(tokenAccount(payer.address, 0)).put(tokenAccount(target, 50_000))
                        }
                        JSONObject().put("value", JSONObject().put("err", JSONObject.NULL).put("accounts", accounts))
                    }
                    "getFeeForMessage" -> {
                        assertArrayEquals(unsigned.copyOfRange(65, unsigned.size), Base64.getDecoder().decode(params.getString(0)))
                        JSONObject().put("value", 5000)
                    }
                    "getMinimumBalanceForRentExemption" -> 2_039_280
                    else -> error("Unexpected RPC: $method")
                }
            }
            val review = DepositReview.prepare(restored.orders.value.single(), payer, read)
            assertEquals(if (asset == Asset.Sol) 215 else 385, unsigned.size)
            assertEquals(if (asset == Asset.Sol) 0 else 2_039_280, review.cost.rent.toInt())
            assertArrayEquals(ByteArray(64), unsigned.copyOfRange(1, 65))
            assertArrayEquals(unsigned, (review.transfer as SolanaTransfer).bytes())
        }
    }
}
