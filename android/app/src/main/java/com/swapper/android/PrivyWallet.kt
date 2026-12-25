package com.swapper.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.util.Base64
import java.util.UUID

internal class PrivyWallet(
    private val client: PrivyClient,
    private val scope: CoroutineScope,
    private val available: () -> Boolean,
    private val remember: (Boolean) -> Unit
) {
    private var selected by mutableStateOf<PrivyAccounts?>(null)
    private var revision by mutableStateOf(UUID.randomUUID())
    private var observer: Job? = null
    private var pending: Job? = null
    val accounts get() = selected?.takeIf { client.accounts == it }
    var progress by mutableStateOf<String?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    fun interruptReview() { revision = UUID.randomUUID() }

    fun perpsSigner(): PerpSigner? {
        val pair = accounts ?: return null
        val session = revision
        return object : PerpSigner {
            override val user = pair.ethereum.lowercase()
            override fun current() = revision == session && accounts == pair && progress == null && available()
            override suspend fun chain() = client.perpsChain(pair)
            override suspend fun sign(chain: String, action: HyperAction, valid: () -> Boolean) =
                client.signPerps(pair, chain, action) { current() && valid() }
        }
    }

    private fun select(pair: PrivyAccounts?) {
        observer?.cancel()
        interruptReview()
        selected = pair
        remember(pair != null)
        if (pair != null) {
            observer = scope.launch {
                client.changes.collect {
                    if (pair != it) {
                        error = "Privy session changed. Reconnect before reviewing a deposit."
                        select(null)
                    }
                }
            }
        }
    }

    private suspend fun perform(label: String, failure: String, action: suspend () -> Unit): Boolean {
        if (pending != null || !available()) return false
        pending = currentCoroutineContext().job
        progress = label
        error = null
        return try {
            withTimeoutOrNull(60_000) { action(); true } ?: run {
                error = "Privy timed out. Check your connection and try again."
                false
            }
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            error = failure
            false
        } finally {
            progress = null
            pending = null
        }
    }

    fun stopWaiting() { pending?.cancel() }

    private suspend fun connect(pair: PrivyAccounts?) {
        currentCoroutineContext().ensureActive()
        check(available() && selected == null && pair == client.accounts)
        select(pair)
    }

    suspend fun open(restore: Boolean = false) = perform("Checking Privy wallets...",
        "Couldn't verify Privy. Check your connection and try again.") {
        check(selected == null)
        connect(client.open(createMissing = !restore))
    }

    suspend fun sendCode(email: String) = perform("Requesting an email code...",
        "Couldn't send a code. Check the email address and retry in a moment.") {
        check(selected == null)
        client.sendCode(email)
    }

    suspend fun verify(email: String, code: String) = perform("Verifying code and opening wallets...",
        "Couldn't finish sign-in. Check the latest code or go back and reconnect to finish setup.") {
        check(selected == null && code.matches(Regex("[0-9]{6}")))
        connect(client.verify(email, code))
    }

    suspend fun logout() = perform("Signing out of Privy...",
        "Disconnected locally. Reconnect and sign out before sharing this device.") {
        select(null)
        client.logout()
    }

    fun payer(chain: FeeChain): PaymentAccount? {
        if (progress != null) return null
        val pair = accounts ?: return null
        val address = when (chain) {
            FeeChain.Bitcoin -> return null
            FeeChain.Solana -> pair.solana
            else -> pair.ethereum
        }
        return PaymentAccount(chain, address, privySession = revision)
    }

    // DepositFlow has already consumed the preview and committed WalletPending.
    // Only a failure before the first signing call is proof that nothing was sent.
    suspend fun submit(
        review: DepositReview, valid: () -> Boolean, solanaRpc: ChainRead = FeeChain.Solana::rpc
    ): WalletOutcome {
        val pair = accounts ?: return WalletOutcome.NotSent
        val chain = review.item.from.chain
        fun current() = valid() && review.account == payer(chain) && accounts == pair
        if (!current()) return WalletOutcome.NotSent
        var dispatched = false
        return try {
            when (val transfer = review.transfer) {
                is EvmTransfer -> {
                    val request = client.prepareEvm(pair, transfer)
                    currentCoroutineContext().ensureActive()
                    if (!current() || request.chainId != transfer.payload().getString("chainId")) return WalletOutcome.NotSent
                    dispatched = true
                    val hash = request.send()
                    if (accounts != pair || review.account != payer(chain)) return WalletOutcome.Uncertain
                    val tx = OrderReference.forAsset(hash, review.item.from) ?: return WalletOutcome.Uncertain
                    WalletOutcome.Submitted(tx)
                }
                is SolanaTransfer -> {
                    if (!transfer.authorized(pair.solana)) return WalletOutcome.NotSent
                    dispatched = true
                    val signed = client.sign(pair, transfer)
                    val receipt = transfer.verifySigned(signed) ?: return WalletOutcome.Uncertain
                    if (!current()) return WalletOutcome.Uncertain
                    chain.verifyNetwork(solanaRpc)
                    currentCoroutineContext().ensureActive()
                    if (!current()) return WalletOutcome.Uncertain
                    val options = JSONObject().put("encoding", "base64").put("preflightCommitment", "confirmed")
                        .put("skipPreflight", false).put("maxRetries", 0)
                    val params = JSONArray().put(Base64.getEncoder().encodeToString(signed)).put(options)
                    if (solanaRpc("sendTransaction", params) == receipt.transaction) receipt else WalletOutcome.Uncertain
                }
            }
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            if (dispatched) WalletOutcome.Uncertain else WalletOutcome.NotSent
        }
    }
}
