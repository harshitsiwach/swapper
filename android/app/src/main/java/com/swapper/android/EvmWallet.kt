package com.swapper.android

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.reown.android.Core
import com.reown.android.CoreClient
import com.reown.sign.client.Sign
import com.reown.sign.client.SignClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant

class SwapperApplication : Application() {
    internal val orders by lazy { OrderBook.onDevice(this) }
    internal lateinit var evm: EvmWallet
        private set

    override fun onCreate() {
        super.onCreate()
        evm = EvmWallet(this)
        evm.restore()
    }
}

internal enum class EvmProvider(val label: String, val icon: Int, val appId: String? = null, val scheme: String? = null) {
    MetaMask("MetaMask", R.drawable.walletmetamask, "io.metamask", "metamask"),
    Rainbow("Rainbow", R.drawable.walletrainbow, "me.rainbow", "rainbow"),
    Coinbase("Coinbase Wallet", R.drawable.walletcoinbase, "org.toshi", "cbwallet"),
    WalletConnect("WalletConnect", R.drawable.walletwalletconnect)
}

// The SDK has a single process-wide delegate. Keep it independent of activity recreation and wallet app switches.
internal class EvmWallet(private val app: Application) : SignClient.DappDelegate {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = app.getSharedPreferences("evm-connection", 0)
    private var ready = false
    private var proposal: EvmProposal? = null
    private var timer: Job? = null
    private var setup: Job? = null
    private var read: Job? = null
    private var sending: EvmDepositRequest? = null
    // Restoring a wallet restores account access only. The separate deposit
    // session belongs to one selected account and never survives process death.
    private var depositSession by mutableStateOf<EvmSession?>(null)
    var unsupportedNetwork by mutableStateOf(false)
        private set
    private var attempt = 0
    private val now get() = Instant.now().epochSecond
    private val storedTopic get() = prefs.getString("session", null)
    val configured get() = BuildConfig.WALLETCONNECT_PROJECT_ID.isNotEmpty()
    var provider by mutableStateOf(EvmProvider.WalletConnect)
        private set
    var session by mutableStateOf<EvmSession?>(null)
        private set
    var pending by mutableStateOf(false)
        private set
    var restoring by mutableStateOf(false)
        private set
    var pairingUri by mutableStateOf<String?>(null)
        private set
    var message by mutableStateOf<String?>(null)
        private set
    var online by mutableStateOf(false)
        private set

    private fun initialize(): Boolean {
        if (ready) return true
        if (!configured) return false
        try {
            val metadata = Core.Model.AppMetaData(
                name = "Swapper", description = "Cross-chain swaps via Rift",
                url = "https://github.com/harshitsiwach/swapper",
                icons = listOf("https://raw.githubusercontent.com/harshitsiwach/swapper/web/public/icons/icon-192.png"),
                redirect = "swapper-android://wallet"
            )
            CoreClient.initialize(application = app, projectId = BuildConfig.WALLETCONNECT_PROJECT_ID,
                metaData = metadata, telemetryEnabled = false) {
                scope.launch {
                    if (ready && pending) message = "Relay unavailable. Check your connection or cancel and try again."
                }
            }
            SignClient.initialize(Sign.Params.Init(CoreClient), onSuccess = {
                SignClient.setDappDelegate(this)
                ready = true
            }, onError = { ready = false })
        } catch (_: Exception) {
            return false
        }
        return ready
    }

    fun restore() {
        val pairing = prefs.getString("pairing", null)
        if (!configured || (storedTopic == null && pairing == null)) return
        if (!initialize()) {
            message = "WalletConnect is unavailable. Check your configuration and restart Swapper."
            return
        }
        provider = EvmProvider.entries.find { it.name == prefs.getString("provider", null) } ?: EvmProvider.WalletConnect
        restoring = storedTopic != null
        if (pairing != null && !restoring) {
            val deadline = prefs.getLong("deadline", 0)
            proposal = EvmProposal(pairing, deadline)
            pending = true
            schedule()
        }
        refresh()
    }

    fun connect(wallet: EvmProvider, order: TrackedOrder? = null) {
        if (pending || restoring || sending != null) return
        val current = session
        val account = current?.selected
        if (order == null) {
            if (account != null) return
        } else if (current == null || wallet != provider || !online || unsupportedNetwork ||
            depositSession != null || current.expiry <= now || current.selected.chain != order.from.chain ||
            !order.canPay(Instant.now())) return
        read?.cancel()
        message = null
        pending = true
        provider = wallet
        val id = ++attempt
        setup = scope.launch {
            if (!initialize()) {
                cancel("Couldn't start WalletConnect. Check the project ID and restart Swapper.")
                return@launch
            }
            try {
                // The first pairing subscription starts Reown's socket; waiting for it first deadlocks cold starts.
                val pairing = withTimeoutOrNull(20_000) {
                    withContext(Dispatchers.IO) { CoreClient.Pairing.create() }
                }
                if (pairing == null) {
                    cancel("Couldn't reach WalletConnect. Check your connection and retry.")
                    return@launch
                }
                val deadline = minOf(pairing.expiry, now + 120)
                val request = EvmProposal(pairing.topic, deadline, account)
                proposal = request
                if (account == null) prefs.edit {
                    putString("provider", wallet.name)
                    putString("pairing", pairing.topic)
                    putLong("deadline", deadline)
                }
                schedule()
                val params = Sign.Params.ConnectParams(mapOf("eip155" to request.namespace), pairing = pairing)
                SignClient.connect(params, onSuccess = { uri ->
                    scope.launch {
                        if (id == attempt && proposal?.pairingTopic == pairing.topic && now < deadline) pairingUri = uri
                    }
                }, onError = {
                    scope.launch { if (id == attempt && pending) cancel("Pairing failed. Check your connection and retry.") }
                })
            } catch (_: Exception) {
                ensureActive()
                if (id == attempt) cancel("Couldn't prepare a connection. Please retry.")
            }
        }
    }

    fun refresh() {
        if (!ready || (proposal == null && (pending || storedTopic == null)) || expire()) return
        read?.cancel()
        read = scope.launch {
            val sessions = try {
                withContext(Dispatchers.IO) { SignClient.getListOfActiveSessions() }
            } catch (_: Exception) {
                ensureActive()
                clear("Couldn't verify the wallet session. Please reconnect.")
                return@launch
            }
            val saved = storedTopic
            val match = sessions.firstOrNull {
                if (saved != null) it.topic == saved else proposal?.matches(it, now) == true
            }
            val requested = proposal?.depositAccount
            val grant = sessions.firstOrNull {
                it.topic != match?.topic && (if (requested != null) proposal?.matches(it, now) == true
                    else it.topic == depositSession?.topic)
            }
            // A wallet can approve after a timeout or cancellation. Never adopt an unrelated settled session.
            sessions.filter { it.topic != match?.topic && it.topic != grant?.topic }.forEach { revoke(it.topic) }
            if (match == null) {
                if (saved != null) clear("Wallet session ended. Reconnect to continue.")
                return@launch
            }
            val verified = EvmSession.from(match, session?.selected?.id ?: prefs.getString("account", null), now)
            if (verified == null) {
                clear("No supported EVM account was approved. Try another network or wallet.")
                revoke(match.topic)
                return@launch
            }
            session = verified
            restoring = false
            if (saved == null) {
                prefs.edit {
                    remove("pairing")
                    remove("deadline")
                    putString("session", verified.topic)
                }
                finishPairing(null)
                return@launch
            }
            val expected = requested ?: depositSession?.selected
            if (expected == null) {
                schedule()
                return@launch
            }
            val sameAccount = expected.id == verified.selected.id
            if (requested != null && sameAccount && grant == null) return@launch
            depositSession = grant?.takeIf { sameAccount }?.let { EvmSession.from(it, null, now, expected) }
            if (depositSession == null) {
                grant?.let { revoke(it.topic) }
                sending?.result?.complete(WalletOutcome.Uncertain)
                finishPairing("Deposit access wasn't confirmed for this account. Your wallet is still read only.")
            } else finishPairing(null)
        }
    }

    fun select(account: EvmAccount) {
        val current = session ?: return
        if (account in current.accounts && current.expiry > now) {
            if (account.id != current.selected.id) {
                cancel()
                disableDeposits()
            }
            session = current.copy(selected = account)
            prefs.edit { putString("account", account.id) }
            message = null
        }
    }

    fun allowsDeposits(account: EvmAccount) =
        depositSession?.selected?.id == account.id && depositSession?.payer(account.chain, now) != null

    fun disableDeposits() {
        val topic = depositSession?.topic ?: return
        depositSession = null
        sending?.result?.complete(WalletOutcome.Uncertain)
        revoke(topic)
        schedule()
    }

    fun payer(chain: FeeChain): PaymentAccount? {
        val current = session ?: return null
        if (!ready || !online || pending || unsupportedNetwork || current.expiry <= now ||
            current.selected.id != depositSession?.selected?.id) return null
        return depositSession?.payer(chain, now)
    }

    suspend fun submit(tx: EvmTransfer, stillValid: () -> Boolean): WalletOutcome {
        val account = tx.account
        val topic = account.topic ?: return WalletOutcome.NotSent
        if (payer(account.chain) != account || sending != null) return WalletOutcome.NotSent
        val selected = session?.selected ?: return WalletOutcome.NotSent
        val settled = try {
            withContext(Dispatchers.IO) { SignClient.getActiveSessionByTopic(topic) }
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            return WalletOutcome.NotSent
        }
        val verified = settled?.let { EvmSession.from(it, null, now, selected) }
        if (verified?.payer(account.chain, now) != account || payer(account.chain) != account ||
            sending != null || !stillValid()) return WalletOutcome.NotSent
        val request = EvmDepositRequest(tx)
        sending = request
        return try {
            SignClient.request(request.parameters, onSuccess = { sent ->
                scope.launch {
                    if (sending === request && request.published(sent) && stillValid()) {
                        // No transaction data in intents. Other wallets can be opened manually.
                        provider.appId?.let { id ->
                            runCatching { app.packageManager.getLaunchIntentForPackage(id)?.let(app::startActivity) }
                        }
                    }
                }
            }, onError = { request.result.complete(WalletOutcome.Uncertain) })
            request.result.await()
        } finally {
            if (sending === request) sending = null
        }
    }

    private fun expire(): Boolean {
        when {
            (session?.expiry ?: Long.MAX_VALUE) <= now -> clear("Wallet session expired. Reconnect to continue.")
            (proposal?.deadline ?: Long.MAX_VALUE) <= now -> cancel("Wallet timed out. Start a new connection.")
            (depositSession?.expiry ?: Long.MAX_VALUE) <= now -> disableDeposits()
            else -> return false
        }
        return true
    }

    private fun schedule() {
        timer?.cancel()
        val expiry = listOfNotNull(session?.expiry, proposal?.deadline, depositSession?.expiry).minOrNull() ?: return
        timer = scope.launch {
            delay((expiry - now).coerceIn(0, 86_400) * 1000)
            if (!expire()) schedule()
        }
    }

    private fun finishPairing(reason: String?) {
        proposal = null
        pending = false
        pairingUri = null
        message = reason
        schedule()
    }

    private fun clear(reason: String?) {
        ++attempt
        depositSession?.let { revoke(it.topic) }
        depositSession = null
        sending?.result?.complete(WalletOutcome.Uncertain)
        unsupportedNetwork = false
        read?.cancel()
        setup?.cancel()
        prefs.edit { clear() }
        restoring = false
        session = null
        finishPairing(reason)
    }

    fun cancel(reason: String? = null) {
        if (!pending) return
        if (session == null) return clear(reason)
        ++attempt
        read?.cancel()
        setup?.cancel()
        finishPairing(reason)
    }

    fun disconnect() {
        val topic = session?.topic ?: return
        clear(null)
        revoke(topic)
    }

    private fun revoke(topic: String) {
        val id = attempt
        val failure = {
            scope.launch {
                if (attempt == id && session == null && !pending)
                    message = "Disconnected locally. Check connected apps in your wallet to revoke access there."
            }
        }
        try { SignClient.disconnect(Sign.Params.Disconnect(topic), onError = { failure() }) }
        catch (_: Exception) { failure() }
    }

    override fun onSessionApproved(approvedSession: Sign.Model.ApprovedSession) {
        scope.launch {
            if (proposal == null && approvedSession.topic != storedTopic && approvedSession.topic != depositSession?.topic)
                revoke(approvedSession.topic)
            else refresh()
        }
    }

    override fun onSessionRejected(rejectedSession: Sign.Model.RejectedSession) {
        scope.launch {
            if (proposal?.pairingTopic == rejectedSession.topic) cancel(if (session == null)
                "Connection declined. No account was connected." else "Deposit access declined. Your wallet is still read only.")
        }
    }

    override fun onSessionDelete(deletedSession: Sign.Model.DeletedSession) {
        scope.launch {
            if (deletedSession is Sign.Model.DeletedSession.Success) {
                if (deletedSession.topic == storedTopic) clear("Your wallet ended the session.")
                else if (deletedSession.topic == depositSession?.topic) disableDeposits()
            }
        }
    }

    override fun onSessionUpdate(updatedSession: Sign.Model.UpdatedSession) {
        scope.launch { if (updatedSession.topic == storedTopic || updatedSession.topic == depositSession?.topic) refresh() }
    }

    override fun onSessionExtend(session: Sign.Model.Session) {
        scope.launch { if (session.topic == storedTopic || session.topic == depositSession?.topic) refresh() }
    }

    override fun onSessionEvent(sessionEvent: Sign.Model.Event) {
        scope.launch {
            val current = session ?: return@launch
            if (sessionEvent.name !in listOf("accountsChanged", "chainChanged")) return@launch
            if (sessionEvent.topic == depositSession?.topic) {
                if (depositSession?.selectionFor(sessionEvent)?.id != current.selected.id) disableDeposits()
                return@launch
            }
            if (current.topic != sessionEvent.topic) return@launch
            val account = current.selectionFor(sessionEvent)
            if (sessionEvent.name == "chainChanged") unsupportedNetwork = account == null
            if (account != null) select(account)
            else if (sessionEvent.name == "accountsChanged") {
                disconnect()
                message = "Wallet accounts changed. Reconnect to confirm your account."
            } else {
                cancel()
                disableDeposits()
                message = "Wallet switched to a network outside this connection."
            }
        }
    }

    override fun onProposalExpired(proposal: Sign.Model.ExpiredProposal) {
        scope.launch { if (this@EvmWallet.proposal?.pairingTopic == proposal.pairingTopic) cancel("Pairing expired. Please retry.") }
    }

    override fun onConnectionStateChange(state: Sign.Model.ConnectionState) {
        scope.launch {
            online = state.isAvailable
            if (online && pending) message = null
        }
    }

    @Deprecated("Use the event with its session topic")
    override fun onSessionEvent(sessionEvent: Sign.Model.SessionEvent) = Unit
    override fun onError(error: Sign.Model.Error) {
        scope.launch { if (pending) message = "Wallet connection interrupted. If it doesn't resume, cancel and retry." }
    }
    override fun onSessionRequestResponse(response: Sign.Model.SessionRequestResponse) {
        scope.launch { sending?.accept(response) }
    }
    override fun onRequestExpired(request: Sign.Model.ExpiredRequest) {
        scope.launch { sending?.expired(request) }
    }
}
