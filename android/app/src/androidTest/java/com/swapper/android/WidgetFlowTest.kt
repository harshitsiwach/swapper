package com.swapper.android

import android.content.Context
import android.os.Build
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.TextView
import androidx.core.view.allViews
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class WidgetFlowTest {
    @Test fun launcherCanInflateBothWidgetsAndStaleOrMissingQuotesNeverBecomeZero() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val now = Instant.now()
        val rates = MarketRates(now, mapOf("BTC" to "0.00002".toBigDecimal(), "ETH" to "0.0005".toBigDecimal()))
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
            fun labels(views: RemoteViews) = views.apply(context, FrameLayout(context)).allViews
                .filterIsInstance<TextView>().map { it.text.toString() }.toList()
            val partial = labels(MarketWidget.views(context, rates, now))
            assertTrue(partial.containsAll(listOf("BTC", "$50,000.00", "ETH", "$2,000.00", "SOL", "Unavailable")))
            for (time in listOf(now.minusSeconds(1), now.plusSeconds(91))) {
                val stale = labels(MarketWidget.views(context, rates, time))
                assertEquals(3, stale.count { it == "Unavailable" })
                assertFalse(stale.any { it.startsWith("As of") || it.contains("$") })
            }
            assertTrue(labels(OrderWidget.views(context, null, false)).contains("Unavailable"))
            assertTrue(labels(OrderWidget.views(context, null, true)).contains("No swaps yet"))
        }
    }

    @Test fun pendingIntentsAreSeparateImmutableActivityDestinations() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val intents = (WidgetLinks.markets.map(WidgetLinks::chart) + WidgetLinks.orders)
            .map { WidgetLinks.open(context, it) }
        assertEquals(4, intents.distinct().size)
        for (intent in intents) {
            assertEquals(context.packageName, intent.creatorPackage)
            if (Build.VERSION.SDK_INT >= 31) assertTrue(intent.isImmutable && intent.isActivity)
        }
        assertThrows(IllegalArgumentException::class.java) {
            WidgetLinks.open(context, "${WidgetLinks.orders}?send=true")
        }
    }
}
