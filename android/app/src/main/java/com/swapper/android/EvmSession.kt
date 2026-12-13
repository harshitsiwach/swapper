package com.swapper.android

import com.reown.sign.client.Sign
import java.time.Instant

internal val evmNetworks = FeeChain.entries.filter { it.chainId != null }
internal val FeeChain.caip get() = "eip155:${requireNotNull(chainId)}"

internal data class EvmAccount(val chain: FeeChain, val address: String) {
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
        fun from(session: Sign.Model.Session, preferred: String?, now: Long = Instant.now().epochSecond): EvmSession? {
            if (session.expiry <= now || session.topic.isBlank()) return null
            val accounts = session.namespaces.flatMap { (name, namespace) ->
                namespace.accounts.mapNotNull { value ->
                    val chain = evmNetworks.firstOrNull { value.startsWith("${it.caip}:") } ?: return@mapNotNull null
                    if (name != "eip155" && name != chain.caip) return@mapNotNull null
                    if (namespace.chains?.contains(chain.caip) == false) return@mapNotNull null
                    val address = value.substringAfter("${chain.caip}:")
                    if (!AddressQR.evm(address)) return@mapNotNull null
                    EvmAccount(chain, address)
                }
            }.distinctBy { it.id }.sortedBy { it.chain.ordinal }
            val selected = accounts.find { it.id == preferred } ?: accounts.firstOrNull() ?: return null
            return EvmSession(session.topic, session.expiry, accounts, selected)
        }
    }

    fun selectionFor(event: Sign.Model.Event): EvmAccount? {
        if (event.topic != topic) return null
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

internal data class EvmProposal(val pairingTopic: String, val deadline: Long) {
    fun matches(session: Sign.Model.Session, now: Long): Boolean =
        pairingTopic.isNotBlank() && session.pairingTopic == pairingTopic && now < deadline && now < session.expiry
}
