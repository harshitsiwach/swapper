package com.swapper.android

import com.reown.sign.client.Sign
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test

class EvmSessionTest {
    private val address = "0x" + "1".repeat(40)
    private val second = "0x" + "2".repeat(40)
    private val ns = Sign.Model.Namespace.Session(
        chains = listOf("eip155:1", "eip155:8453"),
        accounts = listOf("eip155:1:$address", "eip155:8453:$second"),
        methods = listOf("eth_accounts", "eth_chainId"), events = listOf("accountsChanged", "chainChanged")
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
        assertNull(session.selectionFor(event.copy(name = "chainChanged", data = "0x1", chainId = "eip155:56")))
        assertNull(session.selectionFor(event.copy(name = "chainChanged", data = "56")))
    }

    @Test fun payingRequiresExplicitPermissionForTheSelectedChainAndAccount() {
        val f = OrderFixture()
        val order = TrackedOrder(f.server, PaymentState.Open, f.quote.output)
        val readOnly = requireNotNull(EvmSession.from(approved, "eip155:8453:$second", 100))
        assertNull(readOnly.payer(FeeChain.Ethereum, 100))
        val view = EvmProposal("view", 110)
        assertEquals(setOf("eth_accounts", "eth_chainId"), view.namespace.methods.toSet())
        val account = readOnly.selected
        val deposit = EvmProposal("deposit", 110, readOnly, order.copy(order = f.server.copy(
            pair = SwapPair(Asset.BaseUSD, Asset.Ether))))
        assertEquals(listOf("eip155:8453"), deposit.namespace.chains)
        assertEquals(view.namespace.methods + "eth_sendTransaction", deposit.namespace.methods)
        assertNull(EvmSession.from(approved, account.id, 100, account))
        val signing = ns.copy(chains = listOf(account.chain.caip), accounts = listOf(account.id),
            methods = deposit.namespace.methods)
        val mixed = approved.copy(namespaces = mapOf("eip155" to ns, "eip155:8453" to signing))
        assertNull(EvmSession.from(mixed, null, 100))
        assertNull(EvmSession.from(mixed, null, 100, account))
        val grant = approved.copy(namespaces = mapOf("eip155:8453" to signing))
        assertNull(EvmSession.from(grant, account.id, 100))
        assertNull(EvmSession.from(grant, null, 100, account.copy(address = address)))
        assertNull(EvmSession.from(grant, null, 100, account.copy(chain = FeeChain.Ethereum)))
        val base = requireNotNull(EvmSession.from(grant, null, 100, account))
        assertEquals(listOf(account.id), base.accounts.filter { it.canSend }.map { it.id })
        assertEquals(PaymentAccount(FeeChain.Base, second, approved.topic), base.payer(FeeChain.Base, 199))
        assertNull(base.payer(FeeChain.Base, 200))
        assertNull(base.copy(selected = EvmAccount(FeeChain.Base, address, true)).payer(FeeChain.Base, 100))
    }

    @Test fun depositAccessPinsTheOriginalReadSessionAndOneExactInvoice() {
        val f = OrderFixture()
        val seconds = f.now.epochSecond
        val item = TrackedOrder(f.server, PaymentState.Open, f.quote.output)
        val session = approved.copy(expiry = seconds + 600)
        val read = requireNotNull(EvmSession.from(session, null, seconds))
        val request = EvmProposal("deposit", seconds + 120, read, item, setOf("settled", "restored"))
        val scope = ns.copy(chains = listOf("eip155:1"), accounts = listOf(read.selected.id),
            methods = request.namespace.methods)
        val grant = session.copy(topic = "grant", pairingTopic = "deposit", namespaces = mapOf("eip155" to scope))
        for (bad in listOf(grant.copy(topic = "settled"), grant.copy(topic = "restored"),
            grant.copy(pairingTopic = "other"), grant.copy(expiry = seconds))) {
            assertNull(request.approve(read, bad, f.now))
        }
        for (bad in listOf(scope.copy(accounts = ns.accounts), scope.copy(chains = ns.chains),
            scope.copy(methods = scope.methods + "personal_sign"), scope.copy(methods = ns.methods))) {
            assertNull(request.approve(read, grant.copy(namespaces = mapOf("eip155" to bad)), f.now))
        }
        val access = requireNotNull(request.approve(read, grant, f.now))
        assertTrue(access.matches(read, grant, seconds))
        assertFalse(access.matches(read, grant.copy(pairingTopic = "other"), seconds))
        assertFalse(access.matches(read, null, seconds))
        assertNull(access.payer(read, item, f.now.plusSeconds(120)))
        for (changed in listOf(read.copy(topic = "replacement"), read.copy(pairingTopic = "replacement"),
            read.copy(selected = read.accounts.last()), read.copy(accounts = listOf(read.selected)))) {
            assertNull(request.approve(changed, grant, f.now))
            assertNull(access.payer(changed, item, f.now))
        }
        val account = requireNotNull(access.payer(read, item, f.now))
        assertEquals(PaymentAccount(FeeChain.Ethereum, address, "grant"), account)
        for (changed in listOf(f.server.copy(id = f.server.quoteId), f.server.copy(amount = "0.04"),
            f.server.copy(vaultId = f.server.id), f.server.copy(refund = null),
            f.server.copy(recipient = address), f.server.copy(deposit = f.recipient))) {
            val other = item.copy(order = changed)
            assertNull(access.payer(read, other, f.now))
            assertFalse(access.consume(read, EvmTransfer.build(other, account), f.now))
        }
        assertNull(access.payer(read, item.copy(state = PaymentState.External), f.now))
        assertNull(access.payer(read, item.copy(state = PaymentState.TrackingOnly), f.now))
        val tx = EvmTransfer.build(item, account)
        assertTrue(access.consume(read, tx, f.now))
        assertFalse(access.consume(read, tx, f.now))
        assertNull(access.payer(read, item, f.now))
    }

    @Test fun onlyMatchingPublishedReownRequestCanReturnAHash() = runBlocking {
        val f = OrderFixture()
        val account = PaymentAccount(FeeChain.Ethereum, address, approved.topic)
        val tx = EvmTransfer.build(TrackedOrder(f.server, PaymentState.Open, f.quote.output), account)
        val request = EvmDepositRequest(tx)
        val params = request.parameters
        assertEquals("eth_sendTransaction", params.method)
        assertEquals("eip155:1", params.chainId)
        assertEquals(f.deposit, JSONArray(params.params).getJSONObject(0).get("to"))
        val sent = Sign.Model.SentRequest(42, "settled", "eth_sendTransaction", params.params, "eip155:1")
        val changed = EvmDepositRequest(tx)
        assertFalse(changed.published(sent.copy(params = "[]")))
        assertEquals(WalletOutcome.Uncertain, changed.result.await())
        val response = Sign.Model.SessionRequestResponse("settled", "eip155:1", "eth_sendTransaction",
            Sign.Model.JsonRpcResponse.JsonRpcResult(42, f.tx))
        request.accept(response)
        assertTrue(request.published(sent))
        request.accept(response.copy(topic = "unrelated"))
        request.accept(response.copy(chainId = "eip155:8453"))
        request.accept(response.copy(method = "eth_accounts"))
        request.accept(response.copy(result = Sign.Model.JsonRpcResponse.JsonRpcError(11, 4001, "declined")))
        request.expired(Sign.Model.ExpiredRequest("settled", 11))
        assertFalse(request.result.isCompleted)
        request.accept(response)
        assertEquals(WalletOutcome.Submitted(f.tx), request.result.await())
        assertFalse(request.published(sent))
    }

    @Test fun explicitRefusalIsDistinctFromTimeoutMalformedResponseAndRpcFailure() = runBlocking {
        val f = OrderFixture()
        val tx = EvmTransfer.build(TrackedOrder(f.server, PaymentState.Open, f.quote.output),
            PaymentAccount(FeeChain.Ethereum, address, "settled"))
        suspend fun outcome(reply: Sign.Model.JsonRpcResponse?): WalletOutcome {
            val request = EvmDepositRequest(tx)
            assertTrue(request.published(Sign.Model.SentRequest(42, "settled", "eth_sendTransaction",
                request.parameters.params, "eip155:1")))
            if (reply == null) request.expired(Sign.Model.ExpiredRequest("settled", 42))
            else request.accept(Sign.Model.SessionRequestResponse("settled", "eip155:1", "eth_sendTransaction", reply))
            assertTrue(request.result.isCompleted)
            return request.result.await()
        }
        assertEquals(WalletOutcome.Declined, outcome(Sign.Model.JsonRpcResponse.JsonRpcError(42, 4001, "no")))
        assertEquals(WalletOutcome.Uncertain, outcome(Sign.Model.JsonRpcResponse.JsonRpcError(42, -32603, "error")))
        assertEquals(WalletOutcome.Uncertain, outcome(Sign.Model.JsonRpcResponse.JsonRpcResult(42, "not a hash")))
        assertEquals(WalletOutcome.Uncertain, outcome(null))
    }
}
