package com.swapper.android

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.viewModelScope
import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import com.solana.mobilewalletadapter.clientlib.ConnectionIdentity
import com.solana.mobilewalletadapter.clientlib.MobileWalletAdapter
import com.solana.mobilewalletadapter.clientlib.Solana
import com.solana.mobilewalletadapter.clientlib.TransactionResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.math.BigInteger
import java.time.Instant

class SwapModel internal constructor(
    app: Application,
    internal val book: OrderBook,
    privyClient: PrivyClient? = null,
    private val requestQuote: suspend (SwapPair, String, Boolean) -> Quote
) : AndroidViewModel(app) {
    constructor(app: Application) : this(app, (app as SwapperApplication).orders, app.privy, Rift::quote)

    internal val evm = (app as SwapperApplication).evm
    internal val deposits = DepositFlow(book, ::payingAccount)
    internal val statusErrors = mutableStateMapOf<String, String>()
    internal val lastChecks = mutableStateMapOf<String, Instant>()
    internal var viewingOrders by mutableStateOf(false)
        private set
    internal var showingIntro by mutableStateOf(false)
    internal var showingSwappy by mutableStateOf(false)
        private set
    internal var selectedOrder by mutableStateOf<String?>(null)
        private set
    internal var creating by mutableStateOf(false)
        private set
    internal var creationProblem by mutableStateOf<String?>(null)
        private set
    private val prefs = app.getSharedPreferences("pairs", 0)
    var hideBalances by mutableStateOf(prefs.getBoolean("hideBalances", false))
        private set
    var address by mutableStateOf<String?>(null)
        private set
    private var pendingSolana by mutableStateOf<Job?>(null)
    val connecting get() = pendingSolana != null
    internal val externalWallet get() = evm.pending || evm.restoring || evm.session != null || connecting || address != null
    internal val privy = privyClient?.let { client ->
        PrivyWallet(client, viewModelScope, { !externalWallet && deposits.stage !is DepositStage.Waiting }) {
            prefs.edit().putBoolean("privy", it).apply()
        }
    }
    internal val balanceScope get() = privy?.accounts?.let { BalanceScope(null, it.solana, it.ethereum) }
        ?: BalanceScope(evm.session, address)

    fun changeBalancePrivacy(hidden: Boolean) {
        if (hidden) endDepositReview()
        hideBalances = hidden
        prefs.edit().putBoolean("hideBalances", hidden).apply()
    }
    var saved by mutableStateOf(prefs.getStringSet("saved", emptySet()).orEmpty().mapNotNull(SwapPair::restore))
        private set
    // Quotes are not orders. Only keep reviewed amounts for this session.
    var recent by mutableStateOf<List<SwapDraft>>(emptyList())
        private set
    var pair by mutableStateOf(SwapPair(Asset.Ether, Asset.BaseUSD))
        private set
    var input by mutableStateOf("0.05")
        private set
    var quote by mutableStateOf<Quote?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var reviewing by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private var work: Job? = null
    val amount get() = exactAmount(input, pair.from.decimals)

    init {
        fetch()
        if (privy != null && prefs.getBoolean("privy", false) && !externalWallet) {
            viewModelScope.launch { privy.open(restore = true) }
        }
    }

    fun bookmark() {
        saved = if (pair in saved) saved - pair else saved + pair
        prefs.edit().putStringSet("saved", saved.map { it.key }.toSet()).apply()
    }

    fun choose(value: SwapPair) {
        if (creating) return
        if (pair.from != value.from) input = ""
        pair = value
        fetch()
    }

    fun applyDraft(draft: SwapDraft) {
        if (creating) return
        require(exactAmount(draft.amount, draft.pair.from.decimals) == draft.amount)
        pair = draft.pair
        input = draft.amount
        fetch()
    }

    internal fun openSwappy() {
        if (creating || reviewing || viewingOrders) return
        showingSwappy = true
        // Leave completed quotes (and their expiry timer) available for explanations.
        if (loading) {
            work?.cancel()
            loading = false
        }
    }

    internal fun closeSwappy(draft: SwapDraft? = null) {
        if (!showingSwappy) return
        showingSwappy = false
        if (draft != null) applyDraft(draft)
        else if (quote == null && error == null && amount != null) fetch()
    }

    fun edit(text: String, typing: Boolean = true) {
        if (creating) return
        val previous = amount
        input = text
        if (previous != null && amount == previous && quote?.expires?.isAfter(Instant.now()) == true) return
        fetch(debounce = typing)
    }

    fun fetch(optimal: Boolean = false, debounce: Boolean = false) {
        if (creating || showingSwappy) return
        creationProblem = null
        work?.cancel()
        quote = null
        error = null
        reviewing = optimal
        loading = false
        val request = pair
        val value = amount ?: return
        loading = true
        work = viewModelScope.launch {
            if (debounce) delay(300)
            try {
                val result = requestQuote(request, value, optimal)
                ensureActive()
                quote = result
                if (optimal) recent = (listOf(SwapDraft(request, value)) + recent).distinct().take(6)
                loading = false
                while (Instant.now() < result.expires) {
                    delay((result.expires.toEpochMilli() - System.currentTimeMillis()).coerceIn(1L, 30_000L))
                }
                expire()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ensureActive()
                loading = false
                error = when (e) {
                    is QuoteError -> e.message
                    is IOException -> "Can't reach Rift. Check your connection and retry."
                    else -> "The response didn't match this quote. Please refresh."
                }
            }
        }
    }

    fun expire() {
        if (quote?.expires?.isAfter(Instant.now()) == false) {
            quote = null
            error = "Quote expired. Refresh to see a new estimate."
        }
    }

    fun closeReview() {
        if (creating) return
        reviewing = false
        if (quote == null) fetch()
    }

    internal fun openOrders(id: String? = null) {
        if (id != null && book.orders.value.none { it.id == id }) return
        if (selectedOrder != id) endDepositReview()
        selectedOrder = id
        viewingOrders = true
    }

    internal fun closeOrders() {
        endDepositReview()
        viewingOrders = false
        selectedOrder = null
    }

    private fun endDepositReview() {
        selectedOrder?.let { deposits.dismiss(it) }
        privy?.interruptReview()
        evm.endReview()
    }

    internal fun pausePrivyReview() {
        if (privy?.accounts != null && viewingOrders) endDepositReview()
    }

    override fun onCleared() {
        endDepositReview()
        super.onCleared()
    }

    internal fun createOrder(review: OrderReview) {
        if (creating || showingSwappy) return
        if (!reviewing || loading || quote != review.quote || pair != review.quote.pair ||
            amount != review.quote.amount || review.quote.expires <= Instant.now()) {
            creationProblem = "Quote changed or expired. Review a new quote."
            return
        }
        creating = true
        creationProblem = null
        viewModelScope.launch {
            try {
                val record = book.create(review)
                reviewing = false
                openOrders(record.id)
            } catch (e: Exception) {
                ensureActive()
                creationProblem = e.orderMessage()
            } finally {
                creating = false
            }
        }
    }

    internal suspend fun checkOrder(id: String): Boolean = try {
        book.refresh(id)
        statusErrors.remove(id)
        lastChecks[id] = Instant.now()
        true
    } catch (e: Exception) {
        currentCoroutineContext().ensureActive()
        statusErrors[id] = e.orderMessage()
        false
    }

    private fun newAdapter() = MobileWalletAdapter(ConnectionIdentity(
        "https://github.com/harshitsiwach/swapper".toUri(), "/favicon.ico".toUri(), "Swapper"
    )).apply { blockchain = Solana.Mainnet }
    private var adapter = newAdapter()
    internal var walletIssue by mutableStateOf<SolanaIssue?>(null)
        private set

    private fun payingAccount(item: TrackedOrder): PaymentAccount? = when {
        !viewingOrders || selectedOrder != item.id || hideBalances || connecting || privy?.progress != null -> null
        privy?.accounts != null -> if (externalWallet) null else privy.payer(item.from.chain)
        item.from.chain == FeeChain.Solana -> address?.let { PaymentAccount(FeeChain.Solana, it) }
        else -> evm.payer(item)
    }

    internal fun approveDeposit(review: DepositReview, sender: ActivityResultSender, lifecycle: Lifecycle) {
        fun foreground() = viewingOrders && selectedOrder == review.item.id &&
            lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        viewModelScope.launch {
            deposits.approve(review, ::foreground) { transfer, valid ->
                if (review.account.privySession != null) {
                    privy?.submit(review, { foreground() && valid() }) ?: WalletOutcome.NotSent
                } else when (transfer) {
                    is EvmTransfer -> evm.submit(transfer, ::foreground, valid)
                    is SolanaTransfer -> adapter.submit(sender, transfer, valid)
                }
            }
        }
    }

    internal fun stopWalletRequest() {
        evm.cancel()
        pendingSolana?.cancel()
    }

    fun wallet(sender: ActivityResultSender) {
        if (connecting || evm.pending || privy?.accounts != null || privy?.progress != null ||
            deposits.stage is DepositStage.Waiting) return
        endDepositReview()
        walletIssue = null
        val disconnect = address != null
        viewModelScope.launch {
            pendingSolana = coroutineContext.job
            try {
                val result = withTimeoutOrNull(60_000) {
                    if (disconnect) adapter.disconnect(sender) else adapter.connect(sender)
                }
                // MWA can return a result even after the user closes the sheet.
                ensureActive()
                when (result) {
                    is TransactionResult.Success -> if (!disconnect) {
                        val account = result.authResult.accounts.firstOrNull()
                        address = mainnetAccount(account?.publicKey, account?.chains)
                        if (address == null) walletIssue = SolanaIssue.WrongAccount
                    }
                    is TransactionResult.NoWalletFound -> walletIssue = SolanaIssue.Missing
                    is TransactionResult.Failure -> walletIssue = solanaFailure(result.e)
                    null -> walletIssue = SolanaIssue.Timeout
                }
            } catch (e: Exception) {
                ensureActive()
                walletIssue = solanaFailure(e)
            } finally {
                if (!isActive) walletIssue = SolanaIssue.Cancelled
                if (disconnect) {
                    address = null
                    if (walletIssue != null) walletIssue = SolanaIssue.Disconnected
                }
                // MWA remembers the wallet URL as well as the auth token. Retry with fresh discovery.
                if (address == null) adapter = newAdapter()
                pendingSolana = null
            }
        }
    }
}

internal fun publicAddress(key: ByteArray): String {
    require(key.size == 32 && key.any { it != 0.toByte() })
    return base58String(key)
}

internal fun base58String(key: ByteArray): String {
    val alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
    val base = BigInteger.valueOf(58)
    var value = BigInteger(1, key)
    val digits = StringBuilder()
    while (value > BigInteger.ZERO) {
        val (quotient, remainder) = value.divideAndRemainder(base)
        digits.append(alphabet[remainder.toInt()])
        value = quotient
    }
    return "1".repeat(key.takeWhile { it == 0.toByte() }.size) + digits.reverse()
}
