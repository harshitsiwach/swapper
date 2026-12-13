package com.swapper.android

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.math.BigInteger
import java.time.Instant

internal data class BalanceScope(val evm: EvmSession?, val solana: String?) {
    fun owners(now: Instant): Map<FeeChain, List<String>> {
        val accounts = evm?.takeIf { it.expiry > now.epochSecond }?.accounts.orEmpty()
        val grouped = accounts.groupBy({ it.chain }, { it.address.lowercase() }).mapValues { it.value.distinct() }
        return if (solana == null) grouped else grouped + (FeeChain.Solana to listOf(solana))
    }
}

internal data class Holding(val asset: Asset, val amount: BigDecimal?)

internal object WalletBalances {
    // Same mainnet registry as iPhone. Only a chain's native asset may omit its contract or mint.
    private val tokens = mapOf(
        Asset.BaseUSD to "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913",
        Asset.ArbUSD to "0xaf88d065e77c8cc2239327c5edb3a432268e5831",
        Asset.EthUSD to "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48",
        Asset.EthTether to "0xdac17f958d2ee523a2206206994597c13d831ec7",
        Asset.SolUSD to "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v",
        Asset.SolTether to "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    )

    private suspend fun <T> available(block: suspend () -> T): T? = try {
        currentCoroutineContext().ensureActive()
        block()
    } catch (_: Exception) {
        currentCoroutineContext().ensureActive()
        null
    }

    suspend fun read(scope: BalanceScope, question: SwappyQuestion): SwappyAnswer = coroutineScope {
        val owners = scope.owners(Instant.now())
        val selected = owners.mapValues { (chain, _) ->
            Asset.entries.filter { it.network == chain.token.network && question.matches(it) }
        }.filterValues { it.isNotEmpty() }
        if (selected.isEmpty()) return@coroutineScope SwappyAnswer.noWallet
        val rows = selected.map { (chain, assets) -> async {
            val verified = available { chain.verifyNetwork() } != null
            assets.map { asset ->
                val total = if (!verified) null else available {
                    owners.getValue(chain).fold(BigInteger.ZERO) { sum, owner ->
                        currentCoroutineContext().ensureActive()
                        sum + units(chain, asset, owner)
                    }
                }
                Holding(asset, total?.let { BigDecimal(it, asset.decimals).stripTrailingZeros() })
            }
        } }.awaitAll().flatten()
        val rates = if (rows.any { it.amount?.signum() == 1 }) available {
            val data = readPublicJson("https://api.coinbase.com/v2/exchange-rates?currency=USD").getJSONObject("data")
            val values = data.getJSONObject("rates")
            require(data.getString("currency") == "USD" && values.getString("USD").toBigDecimal().compareTo(BigDecimal.ONE) == 0)
            rows.map { it.asset.ticker }.distinct().mapNotNull { symbol ->
                exactAmount(values.opt(symbol) as? String ?: "", 18)?.let { symbol to it.toBigDecimal() }
            }.toMap()
        } else null
        SwappyAnswer.portfolio(question, rows, rates.orEmpty())
    }

    private suspend fun units(chain: FeeChain, asset: Asset, owner: String): BigInteger {
        require(AddressQR.parse(owner, asset) == owner)
        if (chain == FeeChain.Solana) {
            val options = JSONObject().put("commitment", "confirmed")
            val params = JSONArray().put(owner)
            if (asset == Asset.Sol) {
                val value = (chain.rpc("getBalance", params.put(options)) as JSONObject).get("value")
                require(value is Long || value is Int)
                return value.toString().toBigInteger().also { require(it.signum() >= 0) }
            }
            params.put(JSONObject().put("mint", tokens.getValue(asset))).put(options.put("encoding", "jsonParsed"))
            val data = chain.rpc("getTokenAccountsByOwner", params) as JSONObject
            return splUnits(data.getJSONArray("value"), owner, asset)
        }
        val native = chain.token == asset
        val result = if (native) chain.rpc("eth_getBalance", JSONArray().put(owner).put("latest"))
        else {
            val call = JSONObject().put("to", tokens.getValue(asset))
                .put("data", "0x70a08231" + owner.drop(2).padStart(64, '0'))
            chain.rpc("eth_call", JSONArray().put(call).put("latest"))
        }
        return evmUnits(result as String, native)
    }

    internal fun evmUnits(raw: String, native: Boolean): BigInteger {
        require(raw.matches(Regex("0x[0-9a-fA-F]{1,64}")) && (native || raw.length == 66))
        return raw.drop(2).toBigInteger(16)
    }

    internal fun splUnits(accounts: JSONArray, owner: String, asset: Asset): BigInteger {
        val seen = mutableSetOf<String>()
        return (0 until accounts.length()).fold(BigInteger.ZERO) { total, i ->
            val entry = accounts.getJSONObject(i)
            require(seen.add(entry.getString("pubkey")))
            val account = entry.getJSONObject("account")
            require(account.getString("owner") == "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA")
            val info = account.getJSONObject("data").getJSONObject("parsed").getJSONObject("info")
            require(info.getString("mint") == tokens.getValue(asset) && info.getString("owner") == owner)
            val amount = info.getJSONObject("tokenAmount")
            require(amount.get("decimals") == asset.decimals)
            val raw = amount.get("amount") as String
            require(raw.matches(Regex("[0-9]{1,20}")) && raw.toULongOrNull() != null)
            total + raw.toBigInteger()
        }
    }
}
