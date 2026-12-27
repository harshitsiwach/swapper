package com.swapper.android

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import androidx.core.net.toUri
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.TimeUnit

internal object WidgetLinks {
    val markets = listOf(Asset.Bitcoin, Asset.Ether, Asset.Sol)
    const val orders = "swapper-android://orders"
    fun chart(asset: Asset) = "swapper-android://market/${asset.ticker}"
    fun market(link: String?) = markets.singleOrNull { chart(it) == link }

    fun open(context: Context, link: String): PendingIntent {
        require(link == orders || market(link) != null)
        val intent = Intent(Intent.ACTION_VIEW, link.toUri(), context, WidgetActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }
}

class MarketWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        manager.updateAppWidget(ids, views(context, null, Instant.now(), loading = true))
        refresh(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == REFRESH) refresh(context) else super.onReceive(context, intent)
    }

    override fun onDisabled(context: Context) {
        WorkManager.getInstance(context).cancelUniqueWork(REFRESH)
    }

    private fun refresh(context: Context) {
        // One fetch for all instances. A manual check restarts the 15-minute schedule.
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(REFRESH,
            ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE,
            PeriodicWorkRequestBuilder<MarketWidgetWorker>(15, TimeUnit.MINUTES).build())
    }

    companion object {
        private const val REFRESH = "com.swapper.android.REFRESH_WIDGET"

        internal fun views(context: Context, rates: MarketRates?, now: Instant, loading: Boolean = false): RemoteViews {
            val quotes = WidgetLinks.markets.associateWith { rates?.point(it, now)?.price }
            val asOf = rates?.checked?.takeIf { quotes.values.any { price -> price != null } }
            val stamp = DateTimeFormatter.ofPattern("MMM d, HH:mm").withZone(ZoneId.systemDefault())
            return RemoteViews(context.packageName, R.layout.widget_prices).apply {
                setTextViewText(R.id.widget_time, when {
                    loading -> context.getString(R.string.widget_loading)
                    asOf != null -> context.getString(R.string.widget_as_of, stamp.format(asOf))
                    else -> context.getString(R.string.widget_retry)
                })
                val refresh = Intent(context, MarketWidget::class.java).setAction(REFRESH)
                setOnClickPendingIntent(R.id.widget_refresh,
                    PendingIntent.getBroadcast(context, 0, refresh, PendingIntent.FLAG_IMMUTABLE))
                removeAllViews(R.id.widget_prices)
                for ((asset, price) in quotes) {
                    val text = price ?: if (loading) "..." else context.getString(R.string.widget_unavailable)
                    addView(R.id.widget_prices, RemoteViews(context.packageName, R.layout.widget_quote).apply {
                        setImageViewResource(R.id.widget_icon, asset.icon)
                        setTextViewText(R.id.widget_ticker, asset.ticker)
                        setTextViewText(R.id.widget_price, text)
                        setContentDescription(R.id.widget_quote,
                            context.getString(R.string.widget_price_label, asset.ticker, text))
                        setOnClickPendingIntent(R.id.widget_quote, WidgetLinks.open(context, WidgetLinks.chart(asset)))
                    })
                }
            }
        }
    }
}

class MarketWidgetWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val provider = ComponentName(applicationContext, MarketWidget::class.java)
        val manager = AppWidgetManager.getInstance(applicationContext)
        if (manager.getAppWidgetIds(provider).isEmpty()) return Result.success()
        // Run even offline to clear old values. Never render an old check as current.
        val rates = available { MarketRates.fetch() }
        currentCoroutineContext().ensureActive()
        manager.updateAppWidget(provider, MarketWidget.views(applicationContext, rates, Instant.now()))
        return Result.success()
    }
}

// Only registry tickers and local labels cross the launcher boundary. Even the
// tap target contains no order ID, address, user-entered text or payment data.
internal data class SavedSwap(val pair: String, val status: String) {
    companion object {
        fun current(orders: List<TrackedOrder>) = orders.firstOrNull { !it.order.status.terminal } ?: orders.firstOrNull()

        fun from(item: TrackedOrder): SavedSwap {
            val label = when {
                item.order.status != OrderStatus.Awaiting -> item.order.status.label
                item.order.depositTx != null || item.state != PaymentState.Open -> "Not yet confirmed"
                else -> "Awaiting deposit"
            }
            return SavedSwap("${item.from.ticker} to ${item.to.ticker}", label)
        }
    }
}

class OrderWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        update(context, (context.applicationContext as SwapperApplication).orders)
    }

    companion object {
        internal fun update(context: Context, book: OrderBook) {
            val provider = ComponentName(context, OrderWidget::class.java)
            val manager = AppWidgetManager.getInstance(context)
            if (manager.getAppWidgetIds(provider).isEmpty()) return
            val snapshot = SavedSwap.current(book.orders.value)?.let(SavedSwap::from)
            manager.updateAppWidget(provider, views(context, snapshot, book.readable))
        }

        internal fun views(context: Context, swap: SavedSwap?, readable: Boolean) =
            RemoteViews(context.packageName, R.layout.widget_order).apply {
                setTextViewText(R.id.widget_pair, swap?.pair ?: context.getString(R.string.widget_orders))
                setImageViewResource(R.id.widget_pose, if (readable && swap == null) R.drawable.swappyhello else R.drawable.swappythink)
                setTextViewText(R.id.widget_status, when {
                    !readable -> context.getString(R.string.widget_unavailable)
                    swap == null -> context.getString(R.string.widget_no_orders)
                    else -> swap.status
                })
                setTextViewText(R.id.widget_hint, context.getString(if (swap == null) R.string.widget_open else R.string.widget_saved))
                setOnClickPendingIntent(android.R.id.background, WidgetLinks.open(context, WidgetLinks.orders))
            }
    }
}
