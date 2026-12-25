package com.swapper.android

import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.net.URI
import java.net.URLDecoder
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeoutException

class ExternalWalletTest {
    private val pairing = "wc:example@2?relay-protocol=irn&methods=eth_accounts%2Ceth_chainId"

    @Test fun namedWalletKeepsTheEntirePairingInOneParameterAndNeverFallsBackToAnotherApp() {
        for ((wallet, scheme, app) in listOf(
            Triple(EvmProvider.MetaMask, "metamask", "io.metamask"),
            Triple(EvmProvider.Rainbow, "rainbow", "me.rainbow"),
            Triple(EvmProvider.Coinbase, "cbwallet", "org.toshi")
        )) {
            val attempts = mutableListOf<String>()
            assertTrue(wallet.openPairing(pairing) { link, target ->
                assertEquals(app, target)
                attempts.add(link)
                link == pairing
            })
            val link = URI(attempts.first())
            assertEquals("$scheme://wc", "${link.scheme}://${link.host}")
            assertEquals(pairing, URLDecoder.decode(link.rawQuery.split('&').single().removePrefix("uri="), "UTF-8"))
            assertEquals(listOf(link.toString(), pairing), attempts)
        }
    }

    @Test fun successfulAppLaunchStopsImmediatelyAndOnlyTheExplicitPickerIsUnscoped() {
        var opened = 0
        assertTrue(EvmProvider.MetaMask.openPairing(pairing) { _, target ->
            assertEquals("io.metamask", target)
            opened++
            true
        })
        assertEquals(1, opened)
        assertFalse(EvmProvider.WalletConnect.openPairing(pairing) { link, target ->
            assertNull(target)
            assertEquals(pairing, link)
            false
        })
        assertFalse(EvmProvider.WalletConnect.openPairing("https://example.test") { _, _ -> error("Not a pairing") })
    }

    @Test fun adapterTimeoutAndConnectionLossAreNotUserDeclines() {
        assertEquals(SolanaIssue.Timeout, solanaFailure(ExecutionException(TimeoutException())))
        assertEquals(SolanaIssue.Failed, solanaFailure(IOException()))
        assertEquals(SolanaIssue.Cancelled, solanaFailure(InterruptedException()))
        assertEquals(SolanaIssue.Cancelled, solanaFailure(CancellationException()))
    }
}
