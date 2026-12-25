package com.swapper.android

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.web3j.crypto.StructuredDataEncoder
import org.web3j.utils.Numeric

// Expired public test vector from @nktkas/hyperliquid/signing and viem, no wallet or network.
class PerpExchangeTest {
    private val user = "0xd0d361363754451987db1214d36b4aa397e3f1fa"
    private val id = "0x" + "12".repeat(16)
    private val signature = "0x1bd4cfe8d48e8ce10358756c1451611bdaf8b071e043172a2144964459a455a2" +
        "72f26751820c08b237a67257bf0310310d82cbe90d4cdc174e59e68c242aad051b"
    private val time = 1700000000000L
    private val input = PerpInput(PerpSide.Long, "20", 1)
    private var raw: String? = null
    private var receipts = 0
    private var requests = 0
    private var afterApproval = {}
    private var available = true
    private var active = true
    private var canWrite = true
    private var role = "user"
    private var position = ""
    private var leverage = 1
    private var chain = "0x1"
    private var loss = "0"
    private var status = """{"status":"unknownOid"}"""
    private var timeout = false
    private var refused = false
    private var outcome = """{"filled":{"totalSz":"0.00025","avgPx":"50000","oid":12,"cloid":"$id"}}"""
    private val storage = object : DeskStorage {
        override suspend fun read(key: String) = raw
        override suspend fun write(key: String, previous: String?, next: String) {
            perpCheck(canWrite && previous == raw, invalidHistory)
            raw = next
        }
    }
    private val signer = object : PerpSigner {
        override val user = this@PerpExchangeTest.user
        override fun current() = active
        override suspend fun chain() = chain
        override suspend fun sign(chain: String, action: HyperAction, valid: () -> Boolean): String {
            assertTrue(valid())
            val request = action.request(user)
            assertEquals("eth_signTypedData_v4", request.method)
            assertEquals(user, request.params.first())
            val typed = request.params.last()
            assertEquals("b", perpDocument(typed).obj("message").text("source"))
            assertEquals("0xd038ad5160a44a89dbd606ec29facb0aa581f13b90d8ae9ff7bf4735e37b6cfc",
                Numeric.toHexString(StructuredDataEncoder(typed).hashStructuredData()))
            requests++
            if (refused) throw PerpError("Declined")
            afterApproval()
            return signature
        }
    }
    private val feed = PerpFeed { net, request ->
        assertEquals(PerpNet.Testnet, net)
        val setting = """{"type":"isolated","value":$leverage}"""
        val old = """{"name":"DEAD","isDelisted":true}"""
        Json.parseToJsonElement(when (request.text("type")) {
            "metaAndAssetCtxs" -> """[{"collateralToken":0,"universe":[$old,$old,$old,
                {"name":"BTC","szDecimals":5,"maxLeverage":40,"marginTableId":40}]},
                [null,null,null,{"midPx":"50000","markPx":"50000","oraclePx":"50000","funding":"0.00001",
                "dayNtlVlm":"2000","openInterest":"5","prevDayPx":"49000"}]]"""
            "l2Book" -> """{"coin":"BTC","time":$time,"levels":[[{"px":"49999","sz":"2"}],[{"px":"50001","sz":"2"}]]}"""
            "userRole" -> """{"role":"$role"}"""
            "userAbstraction" -> "\"disabled\""
            "clearinghouseState" -> """{"time":$time,"assetPositions":[$position],"marginSummary":{"accountValue":"1000"}}"""
            "activeAssetData" -> """{"user":"$user","coin":"BTC","markPx":"50000","leverage":$setting,
                "availableToTrade":["1000","1000"],"maxTradeSzs":["1","1"]}"""
            "userFees" -> """{"userCrossRate":"0.00045"}"""
            "userFillsByTime" -> """[{"time":$time,"feeToken":"USDC","closedPnl":"$loss","fee":"0.01"}]"""
            "openOrders", "userFunding" -> "[]"
            "orderStatus" -> { assertEquals(id, request.text("oid")); status }
            else -> error("Unexpected account request")
        })
    }
    private val exchange = PerpExchange(PerpNet.Testnet, signer, storage, { active }, feed, { available }, { net, body ->
        assertEquals(PerpNet.Testnet, net)
        assertTrue(PerpRecord.decode(requireNotNull(raw), user, net).pending)
        assertEquals(time + 45000, body.long("expiresAfter"))
        assertEquals(id, body.obj("action").array("orders").single().jsonObject.text("c"))
        receipts++
        if (timeout) error("No reply")
        perpDocument("""{"status":"ok","response":{"type":"order","data":{"statuses":[$outcome]}}}""")
    }, { time }, { id })

    private suspend fun review() = exchange.prepare("BTC", PerpAction.Open, input)
    private suspend fun blocked(work: suspend () -> Any) {
        try { work(); fail("Unexpected authorization") } catch (_: PerpError) {}
    }

    @Test fun canonicalIsolatedActionAndSingleDispatch() = runBlocking {
        val action = HyperAction(PerpNet.Testnet, 3, 2, null, id, time)
        assertEquals("0x0412120baaf7fa6564c921a92f34a720ecc10cb2241ad987ce09f4e85d08c6fe",
            perpDocument(action.request(user).params.last()).obj("message").text("connectionId"))
        assertThrows(PerpError::class.java) { action.verifiedBody(signature, user) }
        val review = review()
        assertEquals(3, review.market.id)
        assertEquals("0.00039", review.quote!!.size.wire())
        assertEquals(0, requests)
        assertTrue(exchange.submit(review).startsWith("Partial"))
        blocked { exchange.submit(review) }
        assertEquals(1, receipts)
        assertFalse(exchange.record()!!.pending)
        assertFalse(Regex("signature|connectionId|nonce").containsMatchIn(raw!!))
    }

    @Test fun interruptedRequestCannotBeRepeatedAndOnlyMatchingFinalStatusUnlocks() = runBlocking {
        timeout = true
        blocked { exchange.submit(review()) }
        val record = exchange.record()!!
        assertTrue(record.pending)
        blocked { review() }
        blocked { exchange.reconcile(record) }
        status = """{"status":"order","order":{"status":"filled","order":{"coin":"BTC","cloid":"$id","side":"A",
            "limitPx":"50250","origSz":"0.00039","reduceOnly":false,"tif":"Ioc"}}}"""
        blocked { exchange.reconcile(record) }
        status = status.replace("\"A\"", "\"B\"").replace("filled", "cancelRejected")
        blocked { exchange.reconcile(record) }
        assertTrue(exchange.record()!!.pending)
        status = status.replace("cancelRejected", "filled")
        exchange.reconcile(record)
        assertFalse(exchange.record()!!.pending)
        assertEquals(1, receipts)
    }

    @Test fun contradictoryOrMismatchedFillsStayPending() = runBlocking {
        val fill = outcome
        for (reply in listOf(fill.replaceFirst("{", """{"error":"Rejected","""),
            fill.replaceFirst("{", """{"resting":{"oid":13},"""), fill.replace(id, "0x" + "00".repeat(16)))) {
            raw = null
            outcome = reply
            blocked { exchange.submit(review()) }
            assertTrue(exchange.record()!!.pending)
            blocked { review() }
        }
        assertEquals(3, receipts)
    }

    @Test fun releaseRiskAndSessionChecksFailClosed() = runBlocking {
        available = false
        blocked { review() }
        available = true
        role = "agent"
        blocked { review() }
        role = "user"
        loss = "-90"
        blocked { review() }
        loss = "0"
        leverage = 3
        blocked { exchange.prepare("BTC", PerpAction.Open, PerpInput(margin = "90", leverage = 3)) }
        leverage = 1
        assertEquals(0, requests)
        refused = true
        val declined = review()
        val failure = runCatching { exchange.submit(declined) }.exceptionOrNull()
        assertTrue(failure is PerpError && "Nothing was submitted" in failure.message.orEmpty())
        assertNull(raw)
        refused = false
        blocked { exchange.submit(declined) }
        afterApproval = { chain = "0x2105" }
        blocked { exchange.submit(review()) }
        afterApproval = { canWrite = false }
        blocked { exchange.submit(review()) }
        canWrite = true
        afterApproval = { active = false }
        blocked { exchange.submit(review()) }
        active = true
        afterApproval = { loss = "-90" }
        blocked { exchange.submit(review()) }
        position = """{"type":"oneWay","position":{"coin":"BTC","szi":"-0.0005","entryPx":"52000","marginUsed":"26",
            "unrealizedPnl":"1","liquidationPx":null,"cumFunding":{"sinceOpen":"0"},"leverage":{"type":"isolated","value":1}}}"""
        val close = exchange.prepare("BTC", PerpAction.Close, input)
        assertTrue(close.quote!!.buy && close.quote.closing)
        assertEquals(0, receipts)
        assertNull(raw)
    }
}
