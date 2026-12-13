package com.swapper.android

import com.reown.sign.client.Sign
import org.junit.Assert.*
import org.junit.Test

class EvmSessionTest {
    private val address = "0x" + "1".repeat(40)
    private val second = "0x" + "2".repeat(40)
    private val ns = Sign.Model.Namespace.Session(
        chains = listOf("eip155:1", "eip155:8453"),
        accounts = listOf("eip155:1:$address", "eip155:8453:$second"),
        methods = emptyList(), events = listOf("accountsChanged", "chainChanged")
    )
    private val approved = Sign.Model.Session(
        pairingTopic = "requested", topic = "settled", expiry = 200,
        requiredNamespaces = emptyMap(), optionalNamespaces = null,
        namespaces = mapOf("eip155" to ns), metaData = null
    )

    @Test fun lateOrUnrelatedApprovalsAreNeverAdopted() {
        val request = EvmProposal("requested", 150)
        assertTrue(request.matches(approved, 149))
        assertFalse(request.matches(approved, 150))
        assertFalse(request.matches(approved.copy(pairingTopic = "cancelled"), 149))
        assertFalse(request.matches(approved.copy(expiry = 149), 149))
        assertFalse(EvmProposal("", 150).matches(approved.copy(pairingTopic = ""), 149))
        assertNull(EvmSession.from(approved, null, 200))
    }

    @Test fun accountsAreScopedToApprovedSupportedChainsAndDeduplicated() {
        val mixed = ns.copy(accounts = ns.accounts + listOf(
            "eip155:1:$address", "eip155:01:$address", "eip155:56:$second", "eip155:8453:0x123",
            "eip155:1:0x" + "0".repeat(40), "eip155:1:ethereum:$address", "solana:1:$address"
        ))
        val session = approved.copy(namespaces = mapOf("eip155" to mixed, "solana" to ns))
        val verified = requireNotNull(EvmSession.from(session, "eip155:8453:$second", 100))
        assertEquals(listOf(EvmAccount(FeeChain.Ethereum, address), EvmAccount(FeeChain.Base, second)), verified.accounts)
        assertEquals(second, verified.selected.address)
        assertNull(EvmSession.from(approved.copy(namespaces = mapOf("eip155:56" to ns)), null, 100))
        assertNull(EvmSession.from(approved.copy(namespaces = mapOf("eip155" to
            ns.copy(chains = null, accounts = listOf("eip155:11155111:$address")))), null, 100))
    }

    @Test fun updatesRemoveRevokedSelectionsWithoutAssumingAnAddressIsUniversal() {
        val updated = approved.copy(namespaces = mapOf("eip155:8453" to ns.copy(chains = null)))
        val verified = requireNotNull(EvmSession.from(updated, "eip155:1:$address", 100))
        assertEquals(listOf(EvmAccount(FeeChain.Base, second)), verified.accounts)
        assertEquals(FeeChain.Base, verified.selected.chain)
        assertNull(EvmSession.from(approved.copy(namespaces = emptyMap()), null, 100))
    }

    @Test fun walletEventsCannotIntroduceAnUnapprovedAccountOrNetwork() {
        val session = requireNotNull(EvmSession.from(approved, null, 100))
        val event = Sign.Model.Event("settled", "accountsChanged", "[\"$second\"]", "eip155:8453")
        assertEquals(second, session.selectionFor(event)?.address)
        assertNull(session.selectionFor(event.copy(data = "[]")))
        assertNull(session.selectionFor(event.copy(topic = "previous")))
        assertNull(session.selectionFor(event.copy(chainId = "eip155:1")))
        assertEquals(FeeChain.Base, session.selectionFor(event.copy(name = "chainChanged", data = "0x2105"))?.chain)
        assertNull(session.selectionFor(event.copy(name = "chainChanged", data = "56")))
    }
}
