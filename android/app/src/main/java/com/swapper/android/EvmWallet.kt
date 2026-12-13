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
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant

class SwapperApplication : Application() {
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
                name = "Swapper", description = "Cross-chain quotes via Rift",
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
            schedule(deadline)
        }
        refresh()
    }

    fun connect(wallet: EvmProvider) {
        if (pending || restoring || session != null) return
        message = null
        pending = true
        provider = wallet
        val id = ++attempt
        setup = scope.launch {
            if (!initialize()) {
                clear("Couldn't start WalletConnect. Check the project ID and restart Swapper.")
                return@launch
            }
            try {
                // The first pairing subscription starts Reown's socket; waiting for it first deadlocks cold starts.
                val pairing = withTimeoutOrNull(20_000) {
                    withContext(Dispatchers.IO) { CoreClient.Pairing.create() }
                }
                if (pairing == null) {
                    clear("Couldn't reach WalletConnect. Check your connection and retry.")
                    return@launch
                }
                val deadline = minOf(pairing.expiry, now + 120)
                proposal = EvmProposal(pairing.topic, deadline)
                prefs.edit {
                    putString("provider", wallet.name)
                    putString("pairing", pairing.topic)
                    putLong("deadline", deadline)
                }
                schedule(deadline)
                val namespace = Sign.Model.Namespace.Proposal(
                    chains = evmNetworks.map { it.caip },
                    methods = listOf("eth_accounts", "eth_chainId"),
                    events = listOf("accountsChanged", "chainChanged")
                )
                val params = Sign.Params.ConnectParams(mapOf("eip155" to namespace), pairing = pairing)
                SignClient.connect(params, onSuccess = { uri ->
                    scope.launch {
                        if (id == attempt && proposal?.pairingTopic == pairing.topic && now < deadline) pairingUri = uri
                    }
                }, onError = {
                    scope.launch { if (id == attempt && pending) clear("Pairing failed. Check your connection and retry.") }
                })
            } catch (_: Exception) {
                ensureActive()
                if (id == attempt) clear("Couldn't prepare a connection. Please retry.")
            }
        }
    }

    fun refresh() {
        if (!ready || (storedTopic == null && proposal == null)) return
        if ((proposal?.deadline ?: session?.expiry ?: Long.MAX_VALUE) <= now) {
            clear("Wallet connection expired. Reconnect to continue.")
            return
        }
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
            // A wallet can approve after a timeout or cancellation. Never adopt an unrelated settled session.
            sessions.filter { it.topic != match?.topic }.forEach { revoke(it.topic) }
            if (match == null) {
                if (saved != null) clear("Wallet session ended. Reconnect to continue.")
                return@launch
            }
            val verified = EvmSession.from(match, session?.selected?.id, now)
            if (verified == null) {
                clear("No supported EVM account was approved. Try another network or wallet.")
                revoke(match.topic)
                return@launch
            }
            prefs.edit {
                remove("pairing")
                remove("deadline")
                putString("session", verified.topic)
            }
            proposal = null
            pending = false
            restoring = false
            pairingUri = null
            session = verified
            message = null
            schedule(verified.expiry)
        }
    }

    fun select(account: EvmAccount) {
        val current = session ?: return
        if (account in current.accounts && current.expiry > now) {
            session = current.copy(selected = account)
            message = null
        }
    }

    private fun schedule(expiry: Long) {
        timer?.cancel()
        timer = scope.launch {
            delay((expiry - now).coerceIn(0, 86_400) * 1000)
            if (expiry > now) schedule(expiry)
            else clear(if (pending) "Wallet timed out. Start a new connection." else "Wallet session expired.")
        }
    }

    private fun clear(reason: String?) {
        ++attempt
        timer?.cancel()
        read?.cancel()
        setup?.cancel()
        prefs.edit { clear() }
        proposal = null
        pending = false
        restoring = false
        pairingUri = null
        session = null
        message = reason
    }

    fun cancel(reason: String? = null) {
        if (pending) clear(reason)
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
            if (proposal == null && approvedSession.topic != storedTopic) revoke(approvedSession.topic)
            else refresh()
        }
    }

    override fun onSessionRejected(rejectedSession: Sign.Model.RejectedSession) {
        scope.launch {
            if (proposal?.pairingTopic == rejectedSession.topic) clear("Connection declined. No account was connected.")
        }
    }

    override fun onSessionDelete(deletedSession: Sign.Model.DeletedSession) {
        scope.launch {
            if (deletedSession is Sign.Model.DeletedSession.Success && deletedSession.topic == storedTopic)
                clear("Your wallet ended the session.")
        }
    }

    override fun onSessionUpdate(updatedSession: Sign.Model.UpdatedSession) {
        scope.launch { if (updatedSession.topic == storedTopic) refresh() }
    }

    override fun onSessionExtend(session: Sign.Model.Session) {
        scope.launch { if (session.topic == storedTopic) refresh() }
    }

    override fun onSessionEvent(sessionEvent: Sign.Model.Event) {
        scope.launch {
            val current = session ?: return@launch
            if (current.topic != sessionEvent.topic || sessionEvent.name !in listOf("accountsChanged", "chainChanged")) return@launch
            val account = current.selectionFor(sessionEvent)
            if (account != null) select(account)
            else if (sessionEvent.name == "accountsChanged") {
                disconnect()
                message = "Wallet accounts changed. Reconnect to confirm your account."
            } else message = "Wallet switched to a network outside this connection."
        }
    }

    override fun onProposalExpired(proposal: Sign.Model.ExpiredProposal) {
        scope.launch { if (this@EvmWallet.proposal?.pairingTopic == proposal.pairingTopic) clear("Pairing expired. Please retry.") }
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
    override fun onSessionRequestResponse(response: Sign.Model.SessionRequestResponse) = Unit
    override fun onRequestExpired(request: Sign.Model.ExpiredRequest) = Unit
}
