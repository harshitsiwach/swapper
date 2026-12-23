package com.swapper.android

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.edit
import androidx.work.*
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit

internal typealias ChainRead = suspend (String, JSONArray) -> Any

enum class FeeChain(val token: Asset, val chainId: Int? = null, private val host: String = "") {
    Ethereum(Asset.Ether, 1, "ethereum.reth.rs/rpc"),
    Base(Asset.BaseEther, 8453, "mainnet.base.org"),
    Arbitrum(Asset.ArbEther, 42161, "arb1.arbitrum.io/rpc"),
    Bnb(Asset.Bnb, 56, "56.rpc.thirdweb.com"),
    Bitcoin(Asset.Bitcoin),
    Solana(Asset.Sol, host = "api.mainnet-beta.solana.com");

    val unit get() = when (this) {
        Bitcoin -> "sat/vB"
        Solana -> "micro-lamports/CU"
        else -> "gwei"
    }
    fun limit(raw: String) = exactAmount(raw, if (chainId == null) 0 else 9)

    internal val rpcUrl get() = "https://$host"

    internal suspend fun rpc(method: String, params: JSONArray = JSONArray()): Any {
        val response = readPublicJson(rpcUrl, JSONObject().put("jsonrpc", "2.0").put("id", 1)
            .put("method", method).put("params", params))
        require(!response.has("error") && response.getInt("id") == 1)
        return response.get("result")
    }

    internal suspend fun verifyNetwork(read: ChainRead = this::rpc) {
        if (this == Solana) {
            require(read("getGenesisHash", JSONArray()) == "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d")
        } else {
            val id = read("eth_chainId", JSONArray()) as String
            require(id.matches(Regex("0x[0-9a-fA-F]{1,8}")) && id.drop(2).toInt(16) == chainId)
        }
    }

    suspend fun read(): String {
        if (this == Bitcoin) {
            val value = readPublicJson("https://mempool.space/api/v1/fees/recommended").get("halfHourFee")
            return requireNotNull(exactAmount(value.toString(), 0))
        }
        verifyNetwork()
        if (this == Solana) {
            val samples = rpc("getRecentPrioritizationFees") as JSONArray
            val fees = (0 until samples.length()).map {
                samples.getJSONObject(it).get("prioritizationFee").toString().toULong()
            }.sorted()
            return fees[fees.size / 2].toString()
        }
        val gas = rpc("eth_gasPrice") as String
        require(gas.matches(Regex("0x[0-9a-fA-F]{1,16}")))
        return BigDecimal(gas.drop(2).toBigInteger(16), 9).also { require(it.signum() > 0) }
            .stripTrailingZeros().toPlainString()
    }
}

data class GasWatch(val limit: String, val id: String = UUID.randomUUID().toString(), val hit: String? = null) {
    fun reached(sample: String, requested: GasWatch?): Boolean =
        requested?.id == id && hit == null && sample.toBigDecimal() <= limit.toBigDecimal()
}

data class GasSample(val rate: String, val time: Instant = Instant.now())

// The foreground view and periodic worker share a single one-shot claim.
object GasTracker {
    private const val KEY = "gas-watches"
    val watches = MutableStateFlow<Map<FeeChain, GasWatch>>(emptyMap())
    val samples = MutableStateFlow<Map<FeeChain, GasSample>>(emptyMap())
    val loading = MutableStateFlow<Set<FeeChain>>(emptySet())
    private var loaded = false

    @Synchronized fun restore(context: Context) {
        if (loaded) return
        val prefs = context.getSharedPreferences(KEY, 0)
        watches.value = FeeChain.entries.mapNotNull { chain ->
            val parts = prefs.getString(chain.name, null)?.split('|') ?: return@mapNotNull null
            if (parts.size != 3 || chain.limit(parts[0]) == null) return@mapNotNull null
            chain to GasWatch(parts[0], parts[1], parts[2].ifEmpty { null })
        }.toMap()
        loaded = true
    }

    private fun persist(context: Context, chain: FeeChain, watch: GasWatch?) {
        context.getSharedPreferences(KEY, 0).edit {
            putString(chain.name, watch?.let { "${it.limit}|${it.id}|${it.hit.orEmpty()}" })
        }
        watches.value = if (watch == null) watches.value - chain else watches.value + (chain to watch)
    }

    @Synchronized fun set(context: Context, chain: FeeChain, watch: GasWatch?) {
        persist(context, chain, watch)
        schedule(context)
    }

    @Synchronized fun schedule(context: Context) {
        val manager = WorkManager.getInstance(context)
        if (watches.value.values.any { it.hit == null }) {
            val work = PeriodicWorkRequestBuilder<GasWorker>(15, TimeUnit.MINUTES)
                .setInitialDelay(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build()
            manager.enqueueUniquePeriodicWork(KEY, ExistingPeriodicWorkPolicy.KEEP, work)
        } else manager.cancelUniqueWork(KEY)
    }

    @Synchronized private fun claim(context: Context, chain: FeeChain, rate: String, requested: GasWatch?): Boolean {
        val current = watches.value[chain] ?: return false
        if (!current.reached(rate, requested)) return false
        // Cancelling the last periodic job here can cancel the worker before it posts.
        persist(context, chain, current.copy(hit = rate))
        return true
    }

    suspend fun refresh(context: Context, all: Boolean = false, only: FeeChain? = null): List<String> = coroutineScope {
        restore(context)
        val targets = watches.value.filterValues { it.hit == null }
        val networks = only?.let { listOf(it) } ?: if (all) FeeChain.entries else targets.keys
        networks.map { chain -> async {
            synchronized(this@GasTracker) {
                if (chain in loading.value) return@async null
                loading.update { it + chain }
            }
            try {
                val value = chain.read()
                ensureActive()
                samples.update { it + (chain to GasSample(value)) }
                if (only == null && claim(context, chain, value, targets[chain])) "${chain.token.network} at $value ${chain.unit}" else null
            } catch (_: Exception) {
                ensureActive()
                samples.update { it - chain }
                null
            } finally { loading.update { it - chain } }
        } }.awaitAll().filterNotNull()
    }
}

class GasWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val hits = GasTracker.refresh(applicationContext)
        if (hits.isEmpty() || (Build.VERSION.SDK_INT >= 33 &&
                applicationContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)) {
            GasTracker.schedule(applicationContext)
            return Result.success()
        }
        val manager = applicationContext.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("gas", "Fee alerts", NotificationManager.IMPORTANCE_DEFAULT))
        val message = hits.joinToString("; ")
        manager.notify(1, NotificationCompat.Builder(applicationContext, "gas")
            .setSmallIcon(R.drawable.coin_mono).setContentTitle("Fee target reached").setContentText(message)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message)).setAutoCancel(true).build())
        GasTracker.schedule(applicationContext)
        return Result.success()
    }
}
