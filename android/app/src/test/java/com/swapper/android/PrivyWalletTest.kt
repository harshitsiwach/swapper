package com.swapper.android

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.security.SecureRandom
import java.util.Base64

class PrivyWalletTest {
    private val f = OrderFixture()
    private val book = f.reopen()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val signer = Ed25519PrivateKeyParameters(SecureRandom())
    private val pair = PrivyAccounts("test-user", f.owner, publicAddress(signer.generatePublicKey().encoded))
    private var remember = false
    private var requests = 0
    private var selected = "0x1"
    private var hash = f.tx
    private var afterSwitch = {}
    private var afterSend = {}
    private var afterSign: (ByteArray) -> Unit = {}
    private val client = object : PrivyClient {
        override val changes = MutableStateFlow<PrivyAccounts?>(null)
        override val accounts get() = changes.value
        val opens = mutableListOf<Boolean>()
        var suspended: CompletableDeferred<Unit>? = null
        override suspend fun open(createMissing: Boolean): PrivyAccounts? {
            opens.add(createMissing)
            suspended?.await()
            return accounts
        }
        override suspend fun sendCode(email: String) { assertEquals("test@example.test", email) }
        override suspend fun verify(email: String, code: String): PrivyAccounts {
            check(code == "123456" && email == "test@example.test")
            changes.value = pair
            return pair
        }
        override suspend fun logout() { changes.value = null }
        override suspend fun prepareEvm(accounts: PrivyAccounts, transfer: EvmTransfer): PrivyEvmRequest {
            assertEquals(pair, accounts)
            assertEquals(FeeChain.Ethereum, transfer.account.chain)
            afterSwitch()
            return PrivyEvmRequest(selected) { send(transfer) }
        }
        private fun send(transfer: EvmTransfer): String {
            assertEquals(PaymentState.WalletPending, f.reopen().orders.value.single().state)
            requests++
            val rpc = transfer.privyRequest()
            assertEquals("eth_sendTransaction", rpc.method)
            val tx = JSONObject(rpc.params.single())
            assertEquals(setOf("from", "to", "value", "data", "chainId"), tx.keys().asSequence().toSet())
            assertEquals(f.owner, tx.getString("from"))
            assertEquals("0x1", tx.getString("chainId"))
            assertEquals("0xb1a2bc2ec50000", tx.getString("value"))
            assertEquals(f.deposit, tx.getString("to"))
            assertEquals("0x", tx.getString("data"))
            if (hash.isEmpty()) throw IOException("Request interrupted")
            afterSend()
            return hash
        }
        override suspend fun sign(accounts: PrivyAccounts, transfer: SolanaTransfer): ByteArray {
            assertEquals(pair, accounts)
            assertEquals(PaymentState.WalletPending, f.reopen().orders.value.single().state)
            requests++
            val signed = transfer.bytes()
            val signature = Ed25519Signer().run {
                init(true, signer)
                update(signed, 65, signed.size - 65)
                generateSignature()
            }
            signature.copyInto(signed, 1)
            afterSign(signed)
            return signed
        }
    }
    private val wallet = PrivyWallet(client, scope, { true }) { remember = it }
    private val rpc: ChainRead = { method, _ ->
        when (method) {
            "eth_chainId" -> "0x1"
            "eth_getBalance" -> "0x1000000000000000"
            "eth_call" -> "0x"
            "eth_estimateGas" -> "0x5208"
            "eth_gasPrice" -> "0x3b9aca00"
            "getGenesisHash" -> "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d"
            "getBalance" -> JSONObject().put("value", 1_500_000_000)
            "getLatestBlockhash" -> JSONObject().put("value", JSONObject().put("blockhash", "1".repeat(32)))
            "getFeeForMessage" -> JSONObject().put("value", 5000)
            "simulateTransaction" -> JSONObject("""{"value":{"err":null,"preBalances":[1500000000],"postBalances":[249995000]}}""")
            else -> error("Unexpected RPC $method")
        }
    }
    private val flow = DepositFlow(book, { wallet.payer(it.from.chain) }, { rpc }, { f.time })
    private var broadcasts = 0
    private var mainnet = true

    @After fun tearDown() { scope.cancel() }

    private suspend fun preview(item: TrackedOrder): DepositReview {
        flow.check(item)
        return (flow.stage as DepositStage.Ready).review
    }

    private suspend fun approve(review: DepositReview) {
        flow.approve(review, { true }) { _, valid ->
            wallet.submit(review, valid) { method, params ->
                if (method == "getGenesisHash") return@submit if (mainnet) rpc(method, params) else "wrong network"
                broadcasts++
                assertEquals("sendTransaction", method)
                val signed = Base64.getDecoder().decode(params.getString(0))
                assertFalse(params.getJSONObject(1).getBoolean("skipPreflight"))
                assertEquals(0, params.getJSONObject(1).getInt("maxRetries"))
                base58String(signed.copyOfRange(1, 65))
            }
        }
    }

    @Test fun authenticationCannotPayAndRestoreNeverCreatesWallets() = runBlocking {
        val email = "test@example.test"
        assertTrue(wallet.open())
        assertTrue(wallet.sendCode(email))
        assertFalse(wallet.verify(email, "345678"))
        assertNull(wallet.payer(FeeChain.Base))
        assertTrue(wallet.verify(email, "123456"))
        assertTrue(remember)
        assertEquals(f.owner, wallet.payer(FeeChain.Arbitrum)?.address)
        assertEquals(pair.solana, wallet.payer(FeeChain.Solana)?.address)
        assertNull(wallet.payer(FeeChain.Bitcoin))
        val owners = BalanceScope(null, pair.solana, pair.ethereum).owners(f.time)
        assertEquals(listOf(pair.solana), owners[FeeChain.Solana])
        assertEquals(listOf(f.owner), owners[FeeChain.Base])
        assertFalse(owners.containsKey(FeeChain.Bitcoin))
        val restored = PrivyWallet(client, scope, { true }) { remember = it }
        assertTrue(restored.open(restore = true))
        assertEquals(listOf(true, false), client.opens)
        assertEquals(pair, restored.accounts)
        assertTrue(restored.logout())
        assertNull(wallet.accounts)
        assertFalse(remember)
        assertEquals(0, requests)
    }

    @Test fun cancelledRestoreCannotConnectFromALateCallback() = runBlocking {
        client.changes.value = pair
        val gate = CompletableDeferred<Unit>()
        client.suspended = gate
        val pending = scope.launch { wallet.open(restore = true) }
        assertNotNull(wallet.progress)
        wallet.stopWaiting()
        gate.complete(Unit)
        pending.join()
        assertNull(wallet.accounts)
        assertNull(wallet.progress)
        assertFalse(remember)
    }

    @Test fun reconnectNetworkMismatchAndBackgroundingInvalidateEvmReview() = runBlocking {
        client.changes.value = pair
        wallet.open()
        val item = book.create(f.review)
        val old = preview(item)
        client.changes.value = pair.copy(owner = "different")
        client.changes.value = pair
        assertNull(wallet.accounts)
        wallet.open()
        approve(old)
        selected = "0x2105"
        approve(preview(item))
        selected = "0x1"
        afterSwitch = { wallet.interruptReview() }
        approve(preview(item))
        assertEquals(0, requests)
        assertTrue(f.reopen().orders.value.single().canPay(f.time))
        afterSwitch = {}
        val fresh = preview(item)
        approve(fresh)
        approve(fresh)
        assertEquals(1, requests)
        val saved = f.reopen().orders.value.single()
        assertEquals(f.tx, saved.submittedTx)
        assertNull(saved.order.depositTx)
        assertFalse(saved.canPay(f.time))
    }

    @Test fun failedOrUnverifiableEvmRepliesStayLockedOnRestart() = runBlocking {
        client.changes.value = pair
        wallet.open()
        val item = book.create(f.review)
        for (reply in listOf("", "not a hash")) {
            hash = reply
            approve(preview(item))
            val saved = f.reopen().orders.value.single()
            assertEquals(PaymentState.WalletPending, saved.state)
            assertFalse(saved.canPay(f.time))
            assertFailsForStaleCopy(saved)
            book.recheckUnpaid(book.orders.value.single())
        }
        assertEquals(2, requests)
    }

    @Test fun replacingThePairedWalletDuringSendCannotCompleteTheOriginalPayment() = runBlocking {
        val email = "test@example.test"
        assertTrue(wallet.open())
        assertTrue(wallet.sendCode(email))
        assertTrue(wallet.verify(email, "123456"))
        val item = book.create(f.review)
        val reviewed = preview(item)
        assertEquals(0, requests)
        afterSend = { client.changes.value = pair.copy(solanaId = "replacement") }
        approve(reviewed)
        assertNull(wallet.accounts)
        val saved = f.reopen().orders.value.single()
        assertEquals(PaymentState.WalletPending, saved.state)
        assertNull(saved.submittedTx)
        assertEquals(1, requests)
    }

    private suspend fun assertFailsForStaleCopy(saved: TrackedOrder) {
        assertTrue(runCatching { book.recheckUnpaid(saved) }.exceptionOrNull() is IllegalArgumentException)
    }

    @Test fun onlyTheSimulatedSolanaMessageCanBeBroadcastInTheSameSession() = runBlocking {
        client.changes.value = pair
        wallet.open()
        val swap = SwapPair(Asset.Sol, Asset.BaseUSD)
        f.server = f.server.copy(pair = swap, amount = "1.25", refund = pair.solana,
            deposit = "586Z7H2vpX9qNhN2T4e9Utugie3ogjbxzGaMtM3E6HR5")
        val item = book.create(OrderReview(f.quote.copy(pair = swap, amount = "1.25"), f.recipient, pair.solana))
        for (mode in listOf("changed", "invalid", "network", "interrupted")) {
            afterSign = { signed ->
                when (mode) {
                    "changed" -> signed[signed.lastIndex]++
                    "invalid" -> signed[3]++
                    "network" -> mainnet = false
                    else -> wallet.interruptReview()
                }
            }
            approve(preview(item))
            mainnet = true
            assertEquals(0, broadcasts)
            val saved = f.reopen().orders.value.single()
            assertEquals(PaymentState.WalletPending, saved.state)
            book.recheckUnpaid(book.orders.value.single())
        }
        afterSign = {}
        val review = preview(item)
        approve(review)
        approve(review)
        assertEquals(1, broadcasts)
        assertEquals(PaymentState.Submitted, f.reopen().orders.value.single().state)
    }
}
