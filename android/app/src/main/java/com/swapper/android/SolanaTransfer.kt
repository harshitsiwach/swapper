package com.swapper.android

import com.solana.programs.SystemProgram
import com.solana.publickey.ProgramDerivedAddress
import com.solana.publickey.SolanaPublicKey
import com.solana.transaction.Instruction
import com.solana.transaction.LegacyMessage
import com.solana.transaction.Transaction
import org.bouncycastle.math.ec.rfc8032.Ed25519
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigInteger
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64

internal class SolanaTransfer private constructor(
    private val payer: SolanaPublicKey, private val message: LegacyMessage,
    private val nativeAmount: BigInteger, private val rent: BigInteger, private val tokens: TokenChanges? = null
) : Transfer {
    private class TokenChanges(
        val source: SolanaPublicKey, val destination: SolanaPublicKey, val mint: SolanaPublicKey,
        val recipient: SolanaPublicKey, val remaining: BigInteger, val received: BigInteger
    ) {
        // Classic SPL account layout: mint, owner, little-endian u64 amount and state at byte 108.
        fun verify(row: JSONObject, owner: SolanaPublicKey, expected: BigInteger) {
            require(row.get("owner") == TOKEN)
            val data = row.getJSONArray("data")
            require(data.length() == 2 && data.get(1) == "base64")
            val bytes = Base64.getDecoder().decode(data.getString(0))
            require(bytes.size == 165 && bytes[108] == 1.toByte() &&
                bytes.copyOfRange(0, 32).contentEquals(mint.bytes) &&
                bytes.copyOfRange(32, 64).contentEquals(owner.bytes) &&
                BigInteger(1, bytes.copyOfRange(64, 72).reversedArray()) == expected)
        }
    }

    // Keep a single immutable message across simulation and wallet handoff.
    private val unsigned = Transaction(listOf(ByteArray(64)), message).serialize()
    fun bytes() = unsigned.copyOf()
    fun authorized(address: String?) = address == payer.base58()

    fun verifySigned(signed: ByteArray): WalletOutcome.Submitted? {
        // One signature: compact count, 64 signature bytes, then the simulated message.
        if (signed.size != unsigned.size || signed[0] != 1.toByte() ||
            !signed.copyOfRange(65, signed.size).contentEquals(message.serialize())) return null
        return receipt(signed.copyOfRange(1, 65)) as? WalletOutcome.Submitted
    }

    fun receipt(signature: ByteArray): WalletOutcome {
        val signedMessage = message.serialize()
        if (signature.size != 64 || !Ed25519.verify(signature, 0, payer.bytes, 0, signedMessage, 0, signedMessage.size))
            return WalletOutcome.Uncertain
        return WalletOutcome.Submitted(base58String(signature))
    }

    suspend fun simulate(balance: BigInteger, read: ChainRead): NetworkCost {
        val addresses = JSONArray().put(payer.base58())
        if (tokens != null) addresses.put(tokens.source.base58()).put(tokens.destination.base58())
        val options = commitment().put("encoding", "base64").put("sigVerify", false)
            .put("accounts", JSONObject().put("encoding", "base64").put("addresses", addresses))
        val encoded = Base64.getEncoder().encodeToString(unsigned)
        val result = (read("simulateTransaction", JSONArray().put(encoded).put(options)) as JSONObject).getJSONObject("value")
        if (!result.has("err") || !result.isNull("err")) {
            throw DepositError("Solana couldn't simulate the deposit. Check your balance and leave SOL for fees and account rent.")
        }
        val data = Base64.getEncoder().encodeToString(message.serialize())
        val fee = lamports((read("getFeeForMessage", JSONArray().put(data).put(commitment())) as JSONObject).get("value"))
        if (result.has("fee")) require(lamports(result.get("fee")) == fee)
        val cost = NetworkCost(fee, rent)
        val expected = nativeAmount + fee + rent
        if (balance < expected) throw DepositError("Not enough SOL for the transfer, fees and account rent.")
        // Older RPCs only return the requested post-simulation account. Never
        // infer account rent from an unexplained debit to the fee payer.
        val after = balance - expected
        val balances = result.has("preBalances") || result.has("postBalances")
        if (balances) {
            require(lamports(result.getJSONArray("preBalances").get(0)) == balance)
            require(lamports(result.getJSONArray("postBalances").get(0)) == after)
        }
        val accounts = result.optJSONArray("accounts")
        if (accounts == null && (!balances || tokens != null)) {
            throw DepositError("The simulation didn't report the requested accounts. Check the deposit again.")
        }
        if (accounts != null) {
            require(accounts.length() == addresses.length())
            val post = requireNotNull(accounts.optJSONObject(0))
            require(post.get("owner") == SystemProgram.PROGRAM_ID.base58() && lamports(post.get("lamports")) == after)
            if (tokens != null) {
                tokens.verify(requireNotNull(accounts.optJSONObject(1)), payer, tokens.remaining)
                val target = requireNotNull(accounts.optJSONObject(2))
                tokens.verify(target, tokens.recipient, tokens.received)
                if (rent.signum() > 0) require(lamports(target.get("lamports")) == rent)
            }
        }
        return cost
    }

    companion object {
        private const val TOKEN = "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA"
        private const val ASSOCIATED = "ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL"

        private fun commitment() = JSONObject().put("commitment", "confirmed")

        private fun lamports(raw: Any): BigInteger {
            require(raw is Long || raw is Int)
            return raw.toString().toBigInteger().also { require(it.signum() >= 0) }
        }

        private suspend fun accountInfo(address: String, read: ChainRead): JSONObject? {
            val params = JSONArray().put(address).put(commitment().put("encoding", "jsonParsed"))
            val value = (read("getAccountInfo", params) as JSONObject).get("value")
            return if (value === JSONObject.NULL) null else value as JSONObject
        }

        suspend fun prepare(item: TrackedOrder, account: PaymentAccount, read: ChainRead): SolanaTransfer {
            val asset = item.from
            require(asset.chain == FeeChain.Solana && account.chain == FeeChain.Solana)
            require(account.address != item.order.deposit && AddressQR.parse(account.address, asset) == account.address &&
                AddressQR.parse(item.order.deposit, asset) == item.order.deposit)
            val payer = SolanaPublicKey.from(account.address)
            val recipient = SolanaPublicKey.from(item.order.deposit)
            require(Ed25519.validatePublicKeyFull(payer.bytes, 0))
            val units = item.baseUnits(64)
            val system = SystemProgram.PROGRAM_ID
            suspend fun blockhash(): SolanaPublicKey {
                val block = read("getLatestBlockhash", JSONArray().put(commitment())) as JSONObject
                val hash = block.getJSONObject("value").get("blockhash") as String
                require(AddressQR.base58(hash)?.size == 32)
                return SolanaPublicKey.from(hash)
            }
            if (asset == Asset.Sol) {
                // SystemInstruction::Transfer = little-endian u32 tag 2 + u64 lamports.
                // The bundled web3 helper uses a JVM-only Borsh buffer on Android.
                val data = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN)
                    .putInt(2).putLong(units.toLong()).array()
                val message = LegacyMessage(1u, 0u, 1u, listOf(payer, recipient, system), blockhash(),
                    listOf(Instruction(2u, byteArrayOf(0, 1), data)))
                return SolanaTransfer(payer, message, units, BigInteger.ZERO)
            }
            val token = SolanaPublicKey.from(TOKEN)
            val mint = SolanaPublicKey.from(WalletBalances.token(asset))
            val associated = SolanaPublicKey.from(ASSOCIATED)
            suspend fun ata(owner: SolanaPublicKey) =
                ProgramDerivedAddress.find(listOf(owner.bytes, token.bytes, mint.bytes), associated).getOrThrow()
            val source = ata(payer)
            val destination = ata(recipient)
            suspend fun tokenBalance(address: SolanaPublicKey, owner: String): BigInteger? {
                val info = accountInfo(address.base58(), read) ?: return null
                val parsed = info.getJSONObject("data").getJSONObject("parsed")
                require(parsed.getString("type") == "account" && parsed.getJSONObject("info").getString("state") == "initialized")
                val entry = JSONObject().put("pubkey", address.base58()).put("account", info)
                return WalletBalances.splUnits(JSONArray().put(entry), owner, asset)
            }
            val available = tokenBalance(source, account.address)
                ?: throw DepositError("No ${asset.ticker} in the sending wallet's associated account.")
            if (available < units) throw DepositError("Not enough ${asset.ticker} in the associated account.")
            val previous = tokenBalance(destination, item.order.deposit)
            val rent = if (previous != null) BigInteger.ZERO else {
                // Both registered mints use classic 165-byte SPL token accounts.
                val params = JSONArray().put(165).put(commitment())
                lamports(read("getMinimumBalanceForRentExemption", params)).also { require(it.signum() > 0) }
            }

            // Payer signs; only payer and the two ATAs are writable. CreateIdempotent
            // and TransferChecked are atomic, with a single wallet approval.
            val keys = listOf(payer, source, destination, recipient, mint, system, token, associated)
            require(keys.distinctBy { it.base58() }.size == keys.size)
            val create = Instruction(7u, byteArrayOf(0, 2, 3, 4, 5, 6), byteArrayOf(1))
            val data = ByteBuffer.allocate(10).order(ByteOrder.LITTLE_ENDIAN)
                .put(12).putLong(units.toLong()).put(asset.decimals.toByte()).array()
            val transfer = Instruction(6u, byteArrayOf(1, 4, 2, 0), data)
            val message = LegacyMessage(1u, 0u, 5u, keys, blockhash(), listOf(create, transfer))
            val changes = TokenChanges(source, destination, mint, recipient, available - units, (previous ?: BigInteger.ZERO) + units)
            return SolanaTransfer(payer, message, BigInteger.ZERO, rent, changes)
        }
    }
}
