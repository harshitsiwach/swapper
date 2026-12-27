package com.swapper.android

import org.junit.Assert.*
import org.junit.Test

class WidgetTest {
    @Test fun chartLinksAreExactAndCannotCarryAnAction() {
        for (asset in WidgetLinks.markets) assertEquals(asset, WidgetLinks.market(WidgetLinks.chart(asset)))
        for (link in listOf(null, WidgetLinks.orders, "swapper-android://market/ZZZ", "swapper-android://wallet",
            "swapper-android://market/SOL?amount=1", "swapper-android://market/BTC#swap", "https://market/ETH")) {
            assertNull(WidgetLinks.market(link))
        }
    }

    @Test fun savedStatusPrefersAnActiveSwapAndCannotSuggestPaymentOrExposeTheLedger() {
        val fixture = OrderFixture()
        val pending = TrackedOrder(fixture.server, PaymentState.Submitted, "200", fixture.tx)
        val done = TrackedOrder(fixture.server.copy(status = OrderStatus.Delivered), PaymentState.TrackingOnly)
        assertEquals(pending, SavedSwap.current(listOf(done, pending)))
        assertEquals(SavedSwap("ETH to USDC", "Not yet confirmed"), SavedSwap.from(pending))
        assertEquals(SavedSwap.from(pending), SavedSwap.from(pending.copy(state = PaymentState.WalletPending)))
        assertEquals(SavedSwap("ETH to USDC", "Delivered"), SavedSwap.from(done))
        assertNull(SavedSwap.current(emptyList()))
    }
}
