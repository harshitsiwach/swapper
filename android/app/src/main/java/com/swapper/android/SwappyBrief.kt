package com.swapper.android

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.edit
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.math.BigDecimal
import java.math.BigInteger
import java.math.RoundingMode
import java.time.Duration
import java.time.ZonedDateTime
import java.util.concurrent.TimeUnit

internal data class BriefMove(val current: BigInteger, val previous: BigInteger) {
    val label get() = labMoney(current) + " / " + (if (current > previous) "+" else "") + labMoney(current - previous)

    companion object {
        fun estimate(holding: Holding, readings: List<PulseReading>): BriefMove? {
            val units = holding.amount ?: return null
            val row = readings.singleOrNull { it.asset.ticker == holding.asset.ticker } ?: return null
            fun cents(price: BigDecimal) = (price * units).movePointRight(2).setScale(0, RoundingMode.HALF_UP).toBigIntegerExact()
            return BriefMove(cents(row.last.value), cents(row.first.value))
        }
    }
}

internal object BriefReminder {
    private const val KEY = "swappy.daily.brief"
    private const val ID = 905

    fun next(now: ZonedDateTime): ZonedDateTime {
        val morning = now.toLocalDate().atTime(9, 0).atZone(now.zone)
        return if (now < morning) morning else morning.plusDays(1)
    }

    fun enabled(context: Context) = context.getSharedPreferences(KEY, 0).getBoolean("enabled", false)

    fun allowed(context: Context): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() && manager.getNotificationChannel(KEY)?.importance != NotificationManager.IMPORTANCE_NONE &&
            (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
    }

    @Synchronized fun change(context: Context, on: Boolean) {
        val work = WorkManager.getInstance(context)
        val prefs = context.getSharedPreferences(KEY, 0)
        val manager = context.getSystemService(NotificationManager::class.java)
        val now = ZonedDateTime.now()
        prefs.edit { putBoolean("enabled", on) }
        if (!on) {
            work.cancelUniqueWork(KEY)
            manager.cancel(ID)
            return
        }
        // Check local wall time after zone/DST changes. Never fetch prices or
        // wallet data in the worker, and never post yesterday's missed reminder.
        manager.createNotificationChannel(NotificationChannel(KEY, "Daily brief", NotificationManager.IMPORTANCE_DEFAULT))
        val request = PeriodicWorkRequestBuilder<BriefWorker>(1, TimeUnit.HOURS)
            .setInitialDelay(Duration.between(now, next(now)).toMillis(), TimeUnit.MILLISECONDS).build()
        work.enqueueUniquePeriodicWork(KEY, ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE, request)
    }

    @Synchronized fun remind(context: Context) {
        val now = ZonedDateTime.now()
        val date = now.toLocalDate().toString()
        val prefs = context.getSharedPreferences(KEY, 0)
        if (now.hour !in 9..10 || !enabled(context) || prefs.getString("last", null) == date || !allowed(context)) return
        val intent = PendingIntent.getActivity(context, ID, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        context.getSystemService(NotificationManager::class.java).notify(ID, NotificationCompat.Builder(context, KEY)
            .setSmallIcon(R.drawable.coin_mono).setContentTitle("Swappy daily brief")
            .setContentText("Open Swappy for your market update.").setContentIntent(intent).setAutoCancel(true).build())
        prefs.edit { putString("last", date) }
    }
}

class BriefWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        BriefReminder.remind(applicationContext)
        return Result.success()
    }
}
