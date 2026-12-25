package com.swapper.android

import io.privy.wallet.ethereum.EthereumRpcRequest
import kotlinx.serialization.json.*
import org.msgpack.core.MessagePack
import org.msgpack.core.MessagePacker
import org.web3j.crypto.Hash
import org.web3j.crypto.Keys
import org.web3j.crypto.Sign
import org.web3j.crypto.StructuredDataEncoder
import org.web3j.utils.Numeric
import java.nio.ByteBuffer

// HyperCore hashes ordered MessagePack, not the serialized JSON. The same
// fixed action supplies both encodings. No generic wallet RPC or agent grant.
private fun MessagePacker.pack(element: JsonElement) {
    when (element) {
        is JsonObject -> {
            packMapHeader(element.size)
            element.forEach { (name, value) -> packString(name); pack(value) }
        }
        is JsonArray -> { packArrayHeader(element.size); element.forEach(::pack) }
        is JsonPrimitive -> when {
            element.isString -> packString(element.content)
            element.booleanOrNull != null -> packBoolean(element.boolean)
            else -> packInt(element.int)
        }
    }
}

internal class HyperAction(
    private val net: PerpNet, asset: Int, leverage: Int, quote: PerpQuote?, id: String, val nonce: Long
) {
    val expires = nonce + 45_000
    init {
        require(asset in 0..1999 && id.matches(Regex("0x[0-9a-f]{32}")) && nonce > 0)
        if (quote == null) require(leverage in 1..3)
        else require(quote.row.id == asset && quote.row.net == net && quote.row.coin in walletPerps && quote.leverage == leverage)
    }
    private val action = if (quote == null) perpRequest("updateLeverage") {
        put("asset", asset); put("isCross", false); put("leverage", leverage)
    } else perpRequest("order") {
        putJsonArray("orders") {
            addJsonObject {
                put("a", asset); put("b", quote.buy); put("p", quote.limit.wire()); put("s", quote.size.wire())
                put("r", quote.closing); putJsonObject("t") { putJsonObject("limit") { put("tif", "Ioc") } }; put("c", id)
            }
        }
        put("grouping", "na")
    }
    private val connectionId: String by lazy {
        val payload = MessagePack.newDefaultBufferPacker().use { it.pack(action); it.toByteArray() }
        val suffix = ByteBuffer.allocate(18).putLong(nonce).put(0).put(0).putLong(expires).array()
        Numeric.toHexString(Hash.sha3(payload + suffix))
    }
    private val typed by lazy {
        fun JsonArrayBuilder.field(name: String, type: String) = addJsonObject { put("name", name); put("type", type) }
        buildJsonObject {
            putJsonObject("domain") {
                put("name", "Exchange"); put("version", "1"); put("chainId", 1337)
                put("verifyingContract", "0x" + "0".repeat(40))
            }
            put("primaryType", "Agent")
            putJsonObject("types") {
                putJsonArray("EIP712Domain") {
                    field("name", "string"); field("version", "string")
                    field("chainId", "uint256"); field("verifyingContract", "address")
                }
                putJsonArray("Agent") { field("source", "string"); field("connectionId", "bytes32") }
            }
            putJsonObject("message") {
                put("source", if (net == PerpNet.Testnet) "b" else "a")
                put("connectionId", connectionId)
            }
        }.toString()
    }

    fun request(address: String) = EthereumRpcRequest.ethSignTypedDataV4(address, typed)

    fun verifiedBody(signature: String, user: String): JsonObject {
        require(signature.matches(Regex("0x[0-9a-fA-F]{130}")))
        val bytes = Numeric.hexStringToByteArray(signature)
        val v = when (val raw = bytes[64].toInt()) {
            0, 1 -> raw + 27
            27, 28 -> raw
            else -> throw PerpError("Invalid signature. Nothing was sent.")
        }
        val sig = Sign.SignatureData(v.toByte(), bytes.copyOfRange(0, 32), bytes.copyOfRange(32, 64))
        val hash = StructuredDataEncoder(typed).hashStructuredData()
        val recovered = "0x" + Keys.getAddress(Sign.signedMessageHashToKey(hash, sig))
        perpCheck(recovered == user, "Signature did not match the reviewed account. Nothing was sent.")
        return buildJsonObject {
            put("action", action); put("nonce", nonce); put("expiresAfter", expires)
            putJsonObject("signature") {
                put("r", Numeric.toHexString(sig.r)); put("s", Numeric.toHexString(sig.s)); put("v", v)
            }
        }
    }
}
