package com.swapper.android

import android.app.Application
import io.privy.auth.AuthState
import io.privy.auth.PrivyUser
import io.privy.logging.PrivyLogLevel
import io.privy.sdk.Privy
import io.privy.sdk.PrivyConfig
import io.privy.wallet.EmbeddedWallet
import io.privy.wallet.ethereum.EmbeddedEthereumWallet
import io.privy.wallet.ethereum.EthereumChain
import io.privy.wallet.ethereum.EthereumRpcRequest
import io.privy.wallet.solana.EmbeddedSolanaWallet
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import java.util.Base64

internal data class PrivyAccounts(
    val owner: String, val ethereum: String, val solana: String,
    val ethereumId: String? = null, val solanaId: String? = null
) {
    init {
        require(owner.isNotBlank() && AddressQR.evm(ethereum) && AddressQR.parse(solana, Asset.Sol) == solana)
    }
}

internal class PrivyEvmRequest(val chainId: String, val send: suspend () -> String)

internal interface PrivyClient {
    val accounts: PrivyAccounts?
    val changes: Flow<PrivyAccounts?>
    suspend fun open(createMissing: Boolean): PrivyAccounts?
    suspend fun sendCode(email: String)
    suspend fun verify(email: String, code: String): PrivyAccounts
    suspend fun logout()
    suspend fun prepareEvm(accounts: PrivyAccounts, transfer: EvmTransfer): PrivyEvmRequest
    suspend fun sign(accounts: PrivyAccounts, transfer: SolanaTransfer): ByteArray
    suspend fun perpsChain(accounts: PrivyAccounts): String = error("Privy trading not available")
    suspend fun signPerps(accounts: PrivyAccounts, chain: String, action: HyperAction, valid: () -> Boolean): String =
        error("Privy trading not available")
}

internal fun EvmTransfer.privyRequest() = EthereumRpcRequest.ethSendTransaction(payload().toString())

// Application-scoped. First use is on the UI thread, after selection or an opted-in restore.
internal class AndroidPrivyClient(app: Application) : PrivyClient {
    private val sdk by lazy {
        Privy.init(app.applicationContext, PrivyConfig(
            appId = BuildConfig.PRIVY_APP_ID,
            appClientId = BuildConfig.PRIVY_CLIENT_ID,
            logLevel = PrivyLogLevel.NONE
        ))
    }

    private class Pair(val accounts: PrivyAccounts, val evm: EmbeddedEthereumWallet, val sol: EmbeddedSolanaWallet)

    private fun pair(state: AuthState): Pair? {
        val user = (state as? AuthState.Authenticated)?.user ?: return null
        fun primary(wallet: EmbeddedWallet) = !wallet.imported && wallet.userCanSign && wallet.hdWalletIndex == 0
        val evm = user.embeddedEthereumWallets.singleOrNull(::primary) ?: return null
        val sol = user.embeddedSolanaWallets.singleOrNull(::primary) ?: return null
        val accounts = runCatching { PrivyAccounts(user.id, evm.address, sol.address, evm.id, sol.id) }.getOrNull() ?: return null
        return Pair(accounts, evm, sol)
    }

    private fun current(expected: PrivyAccounts) =
        checkNotNull(pair(sdk.authState.value)?.takeIf { it.accounts == expected })

    override val accounts get() = pair(sdk.authState.value)?.accounts
    override val changes get() = sdk.authState.map { pair(it)?.accounts }

    override suspend fun open(createMissing: Boolean): PrivyAccounts? {
        val state = sdk.getAuthState()
        if (state == AuthState.Unauthenticated) return null
        check(state is AuthState.Authenticated)
        return if (createMissing) connect(state.user) else checkNotNull(pair(state)?.accounts)
    }

    override suspend fun sendCode(email: String) {
        check(sdk.getAuthState() == AuthState.Unauthenticated)
        currentCoroutineContext().ensureActive()
        sdk.email.sendCode(email).getOrThrow()
    }

    override suspend fun verify(email: String, code: String) =
        connect(sdk.email.loginWithCode(code = code, email = email).getOrThrow())

    private suspend fun connect(user: PrivyUser): PrivyAccounts {
        suspend fun live(): PrivyUser {
            currentCoroutineContext().ensureActive()
            val state = sdk.authState.value
            check(state is AuthState.Authenticated && state.user.id == user.id)
            return state.user
        }
        val eth = live()
        if (eth.embeddedEthereumWallets.isEmpty()) eth.createEthereumWallet(allowAdditional = false).getOrThrow()
        val sol = live()
        if (sol.embeddedSolanaWallets.isEmpty()) sol.createSolanaWallet(allowAdditional = false).getOrThrow()
        return checkNotNull(accounts?.takeIf { it.owner == user.id })
    }

    override suspend fun logout() {
        sdk.logout()
        check(sdk.authState.value == AuthState.Unauthenticated)
    }

    override suspend fun prepareEvm(accounts: PrivyAccounts, transfer: EvmTransfer): PrivyEvmRequest {
        val chain = transfer.account.chain
        require(chain in evmNetworks && transfer.account.address == accounts.ethereum)
        val provider = current(accounts).evm.provider
        provider.switchChain(EthereumChain.Custom(chain.rpcUrl))
        val network = provider.request(EthereumRpcRequest("eth_chainId", emptyList())).getOrThrow()
        check(network.method == "eth_chainId")
        // Pin the checked provider and payload while the caller rechecks the payment lock.
        val request = transfer.privyRequest()
        return PrivyEvmRequest(network.data) {
            currentCoroutineContext().ensureActive()
            check(this.accounts == accounts)
            val result = provider.request(request).getOrThrow()
            check(result.method == SEND_TRANSACTION)
            result.data
        }
    }

    override suspend fun sign(accounts: PrivyAccounts, transfer: SolanaTransfer): ByteArray {
        require(transfer.authorized(accounts.solana))
        val signed = current(accounts).sol.provider.signTransaction(transfer.bytes()).getOrThrow()
        return Base64.getDecoder().decode(signed)
    }

    override suspend fun perpsChain(accounts: PrivyAccounts): String {
        val result = current(accounts).evm.provider.request(EthereumRpcRequest("eth_chainId", emptyList())).getOrThrow()
        check(this.accounts == accounts && result.method == "eth_chainId" && result.data.matches(Regex("0x[0-9a-fA-F]{1,8}")))
        return result.data
    }

    override suspend fun signPerps(accounts: PrivyAccounts, chain: String, action: HyperAction, valid: () -> Boolean): String {
        val provider = current(accounts).evm.provider
        val request = action.request(accounts.ethereum)
        check(chain == perpsChain(accounts) && valid())
        currentCoroutineContext().ensureActive()
        val result = provider.request(request).getOrThrow()
        check(result.method == "eth_signTypedData_v4" && valid() && chain == perpsChain(accounts))
        return result.data
    }
}
