package com.swapper.android

import com.reown.sign.client.Sign
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONArray
import java.time.Instant

internal val evmNetworks = FeeChain.entries.filter { it.chainId != null }
internal val FeeChain.caip get() = "eip155:${requireNotNull(chainId)}"
internal const val SEND_TRANSACTION = "eth_sendTransaction"
private val readMethods = listOf("eth_accounts", "eth_chainId")
private val depositMethods = readMethods + SEND_TRANSACTION

internal data class EvmAccount(val chain: FeeChain, val address: String, val canSend: Boolean = false) {
    val id get() = "${chain.caip}:${address.lowercase()}"
}

internal data class EvmSession(
    val topic: String,
    val expiry: Long,
    val accounts: List<EvmAccount>,
    val selected: EvmAccount,
    val pairingTopic: String? = null
) {
    companion object {
        // Approval is per CAIP-10 account. Access to an address on Ethereum does not imply access on Base.
        fun from(
            session: Sign.Model.Session, preferred: String?, now: Long = Instant.now().epochSecond,
            depositAccount: EvmAccount? = null
        ): EvmSession? {
            if (session.expiry <= now || session.topic.isBlank() || session.pairingTopic.isNullOrBlank()) return null
            // An unsolicited signing method on a read session is not an upgrade.
            val requested = if (depositAccount == null) readMethods else depositMethods
            if (session.namespaces.values.any { it.methods.toSet() != requested.toSet() }) return null
            if (depositAccount != null && session.namespaces.any { (name, scope) ->
                    (name != "eip155" && name != depositAccount.chain.caip) ||
                        (scope.chains != null && scope.chains != listOf(depositAccount.chain.caip)) ||
                        scope.accounts.isEmpty() || scope.accounts.any { it.lowercase() != depositAccount.id }
                }) return null
            val accounts = session.namespaces.flatMap { (name, namespace) ->
                namespace.accounts.mapNotNull { value ->
                    val chain = evmNetworks.firstOrNull { value.startsWith("${it.caip}:") } ?: return@mapNotNull null
                    if (name != "eip155" && name != chain.caip) return@mapNotNull null
                    if (namespace.chains?.contains(chain.caip) == false) return@mapNotNull null
                    val address = value.substringAfter("${chain.caip}:")
                    if (!AddressQR.evm(address)) return@mapNotNull null
                    val canSend = depositAccount?.chain == chain && depositAccount.address.equals(address, true) &&
                        SEND_TRANSACTION in namespace.methods
                    EvmAccount(chain, address, canSend)
                }
            }.groupBy { it.id }.values.map { accounts -> accounts.firstOrNull { it.canSend } ?: accounts.first() }
                .sortedBy { it.chain.ordinal }
            val selected = if (depositAccount != null) accounts.singleOrNull { it.canSend } ?: return null
                else accounts.find { it.id == preferred } ?: accounts.firstOrNull() ?: return null
            return EvmSession(session.topic, session.expiry, accounts, selected, session.pairingTopic)
        }
    }

    fun payer(chain: FeeChain, now: Long): PaymentAccount? {
        if (expiry <= now || selected.chain != chain || !selected.canSend || selected !in accounts) return null
        return PaymentAccount(chain, selected.address, topic)
    }

    fun selectionFor(event: Sign.Model.Event): EvmAccount? {
        if (event.topic != topic || accounts.none { it.chain.caip == event.chainId }) return null
        return when (event.name) {
            "accountsChanged" -> {
                val address = event.data.removeSurrounding("[", "]").substringBefore(',').trim().trim('"')
                accounts.find { it.chain.caip == event.chainId && it.address.equals(address, ignoreCase = true) }
            }
            "chainChanged" -> {
                val value = event.data.trim('"')
                val id = if (value.startsWith("0x")) value.drop(2).toIntOrNull(16)
                         else value.removePrefix("eip155:").toIntOrNull()
                accounts.find { it.chain.chainId == id && it.address.equals(selected.address, ignoreCase = true) }
                    ?: accounts.firstOrNull { it.chain.chainId == id }
            }
            else -> null
        }
    }
}

internal data class EvmProposal(
    val pairingTopic: String, val deadline: Long, val read: EvmSession? = null, val order: TrackedOrder? = null,
    private val existingTopics: Set<String> = emptySet()
) {
    init { require((order == null) == (read == null)) }

    val namespace = Sign.Model.Namespace.Proposal(
        chains = read?.let { listOf(it.selected.chain.caip) } ?: evmNetworks.map { it.caip },
        methods = if (read == null) readMethods else depositMethods,
        events = listOf("accountsChanged", "chainChanged")
    )

    fun matches(session: Sign.Model.Session, now: Long): Boolean =
        pairingTopic.isNotBlank() && session.pairingTopic == pairingTopic && session.topic !in existingTopics &&
            now < deadline && now < session.expiry

    fun approve(current: EvmSession, grant: Sign.Model.Session, now: Instant): EvmDepositAccess? {
        val seconds = now.epochSecond
        if (read == null || current != read || read.expiry <= seconds || read.selected.canSend || order == null ||
            read.selected.chain != order.from.chain || !order.canPay(now) || !matches(grant, seconds) ||
            grant.topic == read.topic || pairingTopic == read.pairingTopic) return null
        val signing = EvmSession.from(grant, null, seconds, read.selected) ?: return null
        return EvmDepositAccess(order, read, signing, minOf(read.expiry, signing.expiry, seconds + 120))
    }
}

// A CAIP-10 account is not a capability. The approval also pins the read session
// and the whole verified invoice, and is consumed before calling SignClient.
internal class EvmDepositAccess(
    val order: TrackedOrder, private val read: EvmSession, private val signing: EvmSession, val expiry: Long
) {
    val topic get() = signing.topic
    private var used = false

    fun matches(current: EvmSession?, grant: Sign.Model.Session?, now: Long) =
        now < expiry && current == read && grant != null && EvmSession.from(grant, null, now, read.selected) == signing

    fun payer(current: EvmSession?, item: TrackedOrder, now: Instant): PaymentAccount? {
        if (used || current != read || item != order || !item.canPay(now) || now.epochSecond >= expiry) return null
        return signing.payer(item.from.chain, now.epochSecond)
    }

    fun consume(current: EvmSession?, transfer: EvmTransfer, now: Instant): Boolean {
        if (payer(current, transfer.item, now) != transfer.account) return false
        used = true
        return true
    }

    fun selectionFor(event: Sign.Model.Event) = signing.selectionFor(event)
}

// Only the settled topic and Reown's matching request ID can complete a payment.
// An app link, a stale result or a different chain is never an approval.
internal class EvmDepositRequest(tx: EvmTransfer) {
    val parameters = Sign.Params.Request(
        sessionTopic = requireNotNull(tx.account.topic), method = SEND_TRANSACTION,
        params = JSONArray().put(tx.payload()).toString(), chainId = tx.account.chain.caip
    )
    val result = CompletableDeferred<WalletOutcome>()
    private var requestId: Long? = null

    fun published(request: Sign.Model.SentRequest): Boolean {
        if (result.isCompleted || requestId != null) return false
        if (request.sessionTopic != parameters.sessionTopic || request.method != parameters.method || request.params != parameters.params ||
            request.chainId != parameters.chainId) {
            result.complete(WalletOutcome.Uncertain)
            return false
        }
        requestId = request.requestId
        return true
    }

    fun accept(response: Sign.Model.SessionRequestResponse) {
        if (response.topic != parameters.sessionTopic || response.result.id != requestId ||
            response.chainId != parameters.chainId || response.method != parameters.method) return
        result.complete(when (val reply = response.result) {
            is Sign.Model.JsonRpcResponse.JsonRpcResult -> {
                val tx = (reply.result as? String)?.let { OrderReference.forAsset(it, Asset.Ether) }
                if (tx != null) WalletOutcome.Submitted(tx) else WalletOutcome.Uncertain
            }
            is Sign.Model.JsonRpcResponse.JsonRpcError ->
                if (reply.code == 4001 || reply.code == 5000) WalletOutcome.Declined else WalletOutcome.Uncertain
        })
    }

    fun expired(event: Sign.Model.ExpiredRequest) {
        if (event.topic == parameters.sessionTopic && event.id == requestId) result.complete(WalletOutcome.Uncertain)
    }
}
