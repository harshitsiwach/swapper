package com.swapper.android

import com.reown.sign.client.Sign
import kotlinx.coroutines.CompletableDeferred
import org.json.JSONArray
import java.time.Instant

internal val evmNetworks = FeeChain.entries.filter { it.chainId != null }
internal val FeeChain.caip get() = "eip155:${requireNotNull(chainId)}"
internal const val SEND_TRANSACTION = "eth_sendTransaction"

internal data class EvmAccount(val chain: FeeChain, val address: String, val canSend: Boolean = false) {
    val id get() = "${chain.caip}:${address.lowercase()}"
}

internal data class EvmSession(
    val topic: String,
    val expiry: Long,
    val accounts: List<EvmAccount>,
    val selected: EvmAccount
) {
    companion object {
        // Approval is per CAIP-10 account. Access to an address on Ethereum does not imply access on Base.
        fun from(
            session: Sign.Model.Session, preferred: String?, now: Long = Instant.now().epochSecond,
            depositAccount: EvmAccount? = null
        ): EvmSession? {
            if (session.expiry <= now || session.topic.isBlank()) return null
            val accounts = session.namespaces.flatMap { (name, namespace) ->
                namespace.accounts.mapNotNull { value ->
                    val chain = evmNetworks.firstOrNull { value.startsWith("${it.caip}:") } ?: return@mapNotNull null
                    if (name != "eip155" && name != chain.caip) return@mapNotNull null
                    if (namespace.chains?.contains(chain.caip) == false) return@mapNotNull null
                    val address = value.substringAfter("${chain.caip}:")
                    if (!AddressQR.evm(address)) return@mapNotNull null
                    // Some peers offer more methods than we requested. Account
                    // discovery must never inherit a transaction capability.
                    val canSend = depositAccount?.chain == chain && depositAccount.address.equals(address, true) &&
                        SEND_TRANSACTION in namespace.methods
                    EvmAccount(chain, address, canSend)
                }
            }.groupBy { it.id }.values.map { accounts -> accounts.firstOrNull { it.canSend } ?: accounts.first() }
                .sortedBy { it.chain.ordinal }
            val selected = if (depositAccount != null) accounts.singleOrNull { it.canSend } ?: return null
                else accounts.find { it.id == preferred } ?: accounts.firstOrNull() ?: return null
            return EvmSession(session.topic, session.expiry, accounts, selected)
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

internal data class EvmProposal(val pairingTopic: String, val deadline: Long, val depositAccount: EvmAccount? = null) {
    val namespace = Sign.Model.Namespace.Proposal(
        chains = depositAccount?.let { listOf(it.chain.caip) } ?: evmNetworks.map { it.caip },
        methods = listOf("eth_accounts", "eth_chainId") + if (depositAccount == null) emptyList() else listOf(SEND_TRANSACTION),
        events = listOf("accountsChanged", "chainChanged")
    )

    fun matches(session: Sign.Model.Session, now: Long): Boolean =
        pairingTopic.isNotBlank() && session.pairingTopic == pairingTopic && now < deadline && now < session.expiry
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
        if (request.sessionTopic != parameters.sessionTopic || request.method != parameters.method ||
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
