package com.swapper.android

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import com.solana.mobilewalletadapter.clientlib.ConnectionIdentity
import com.solana.mobilewalletadapter.clientlib.MobileWalletAdapter
import com.solana.mobilewalletadapter.clientlib.Solana
import com.solana.mobilewalletadapter.clientlib.TransactionResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.math.BigInteger
import java.time.Instant

class SwapModel(app: Application) : AndroidViewModel(app) {
    internal val evm = (app as SwapperApplication).evm
    private val prefs = app.getSharedPreferences("pairs", 0)
    var hideBalances by mutableStateOf(prefs.getBoolean("hideBalances", false))
        private set
    internal val balanceScope get() = BalanceScope(evm.session, address)

    fun changeBalancePrivacy(hidden: Boolean) {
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

    init { fetch() }

    fun bookmark() {
        saved = if (pair in saved) saved - pair else saved + pair
        prefs.edit().putStringSet("saved", saved.map { it.key }.toSet()).apply()
    }

    fun choose(value: SwapPair) {
        if (pair.from != value.from) input = ""
        pair = value
        fetch()
    }

    fun applyDraft(draft: SwapDraft) {
        require(exactAmount(draft.amount, draft.pair.from.decimals) == draft.amount)
        pair = draft.pair
        input = draft.amount
        fetch()
    }

    fun edit(text: String, typing: Boolean = true) {
        val previous = amount
        input = text
        if (previous != null && amount == previous && quote?.expires?.isAfter(Instant.now()) == true) return
        fetch(debounce = typing)
    }

    fun fetch(optimal: Boolean = false, debounce: Boolean = false) {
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
                val result = Rift.quote(request, value, optimal)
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
        reviewing = false
        if (quote == null) fetch()
    }

    private val adapter = MobileWalletAdapter(ConnectionIdentity(
        "https://github.com/harshitsiwach/swapper".toUri(), "/favicon.ico".toUri(), "Swapper"
    )).apply { blockchain = Solana.Mainnet }
    var address by mutableStateOf<String?>(null)
        private set
    var walletMessage by mutableStateOf<String?>(null)
        private set
    var connecting by mutableStateOf(false)
        private set

    fun wallet(sender: ActivityResultSender) {
        if (connecting) return
        connecting = true
        walletMessage = null
        val disconnect = address != null
        viewModelScope.launch {
            try {
                val result = withTimeoutOrNull(60_000) {
                    if (disconnect) adapter.disconnect(sender) else adapter.connect(sender)
                }
                when (result) {
                    is TransactionResult.Success -> if (!disconnect) {
                        address = publicAddress(result.authResult.accounts.first().publicKey)
                    }
                    is TransactionResult.NoWalletFound -> walletMessage =
                        "No compatible wallet found. Install a Solana Mobile Wallet Adapter wallet, then retry."
                    is TransactionResult.Failure -> walletMessage = "Wallet request cancelled or declined."
                    null -> walletMessage = "Wallet timed out. Return here and retry."
                }
            } catch (e: Exception) {
                ensureActive()
                walletMessage = "Couldn't complete the wallet request. Please retry."
            } finally {
                if (disconnect) {
                    address = null
                    if (walletMessage != null) walletMessage = "Disconnected locally. Revoke access in your wallet too."
                }
                if (address == null) adapter.authToken = null
                connecting = false
            }
        }
    }
}

internal fun publicAddress(key: ByteArray): String {
    require(key.size == 32 && key.any { it != 0.toByte() })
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
