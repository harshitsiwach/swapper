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
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.time.Instant
import java.util.UUID
import java.util.concurrent.TimeUnit

internal data class PriceWatch(
    val asset: Asset, val above: Boolean, val target: String,
    val id: String = UUID.randomUUID().toString(), val hitAt: Instant? = null
) {
    init {
        require(asset in PulseQuery.supported && exactAmount(target, 18) == target)
    }
    val summary get() = "${asset.ticker} at or ${if (above) "above" else "below"} $$target"

    fun matches(prices: MarketRates, requested: Set<String>, now: Instant): Boolean =
        hitAt == null && id in requested && meetsTarget(prices, now)

    fun meetsTarget(prices: MarketRates, now: Instant): Boolean {
        if (!prices.fresh(now)) return false
        val units = prices.rates[asset.ticker]?.takeIf { it.signum() > 0 } ?: return false
        // 1 / units >= target iff 1 >= units * target. Do not round the reciprocal.
        val comparison = BigDecimal.ONE.compareTo(units * target.toBigDecimal())
        return if (above) comparison >= 0 else comparison <= 0
    }

    fun encode(): JSONObject = JSONObject().put("symbol", asset.ticker).put("above", above).put("target", target)
        .put("id", id).put("hit", hitAt?.toEpochMilli())

    companion object {
        fun decode(value: JSONObject) = runCatching {
            val asset = PulseQuery.supported.single { it.ticker == value.get("symbol") }
            val id = UUID.fromString(value.getString("id")).toString()
            PriceWatch(asset, value.get("above") as Boolean, value.get("target") as String, id,
                if (value.has("hit")) Instant.ofEpochMilli(value.getLong("hit")) else null)
        }.getOrNull()
    }
}

internal object PriceTracker {
    private const val KEY = "swapper.price-alerts.v1"
    private val saved = MutableStateFlow<List<PriceWatch>>(emptyList())
    val watches = saved.asStateFlow()
    private var restored = false

    @Synchronized fun restore(context: Context) {
        if (restored) return
        val raw = context.getSharedPreferences(KEY, 0).getString(KEY, "[]")
        val data = runCatching { JSONArray(raw) }.getOrDefault(JSONArray())
        saved.value = (0 until data.length()).mapNotNull { data.optJSONObject(it)?.let(PriceWatch::decode) }
            .distinctBy { it.id }
        restored = true
    }

    private fun persist(context: Context, rows: List<PriceWatch>) {
        val json = JSONArray()
        rows.forEach { json.put(it.encode()) }
        context.getSharedPreferences(KEY, 0).edit { putString(KEY, json.toString()) }
        saved.value = rows
    }

    @Synchronized fun add(context: Context, watch: PriceWatch): Boolean {
        restore(context)
        if (saved.value.any { it.hitAt == null && it.asset == watch.asset && it.above == watch.above && it.target == watch.target })
            return false
        persist(context, listOf(watch) + saved.value)
        schedule(context)
        return true
    }

    @Synchronized fun remove(context: Context, id: String) {
        persist(context, saved.value.filterNot { it.id == id })
        schedule(context)
    }

    @Synchronized fun schedule(context: Context) {
        val manager = WorkManager.getInstance(context)
        if (saved.value.any { it.hitAt == null }) {
            val work = PeriodicWorkRequestBuilder<PriceWorker>(15, TimeUnit.MINUTES)
                .setInitialDelay(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build()
            manager.enqueueUniquePeriodicWork(KEY, ExistingPeriodicWorkPolicy.KEEP, work)
        } else manager.cancelUniqueWork(KEY)
    }

    // A worker and the foreground may finish the same request. Claim a hit once,
    // and never apply an in-flight response to a newly created target.
    suspend fun check(context: Context): List<PriceWatch> {
        restore(context)
        val requested = saved.value.filter { it.hitAt == null }.map { it.id }.toSet()
        if (requested.isEmpty()) return emptyList()
        val rates = try { MarketRates.fetch() } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            return emptyList()
        }
        currentCoroutineContext().ensureActive()
        return synchronized(this) {
            val now = Instant.now()
            val hits = saved.value.filter { it.matches(rates, requested, now) }
            if (hits.isNotEmpty()) persist(context, saved.value.map { if (it in hits) it.copy(hitAt = now) else it })
            hits
        }
    }
}

class PriceWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val hits = PriceTracker.check(applicationContext)
        if (hits.isNotEmpty() && (Build.VERSION.SDK_INT < 33 ||
                applicationContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)) {
            val manager = applicationContext.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(NotificationChannel("prices", "Price alerts", NotificationManager.IMPORTANCE_DEFAULT))
            manager.notify(2, NotificationCompat.Builder(applicationContext, "prices")
                .setSmallIcon(R.drawable.coin_mono).setContentTitle("Price target reached")
                .setContentText("Open Swappy to review your price alerts.").setAutoCancel(true).build())
        }
        PriceTracker.schedule(applicationContext)
        return Result.success()
    }
}
