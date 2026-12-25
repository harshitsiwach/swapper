package com.swapper.android

import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import com.solana.mobilewalletadapter.clientlib.MobileWalletAdapter
import com.solana.mobilewalletadapter.clientlib.Solana
import com.solana.mobilewalletadapter.clientlib.TransactionParams
import com.solana.mobilewalletadapter.clientlib.TransactionResult
import com.solana.mobilewalletadapter.clientlib.protocol.JsonRpc20Client
import com.solana.mobilewalletadapter.common.ProtocolContract
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.net.SocketTimeoutException
import java.util.concurrent.TimeoutException

internal enum class SolanaIssue(val message: String) {
    Missing("No compatible Solana wallet found. Install and set up Phantom or Solflare, then try again."),
    Cancelled("Wallet request cancelled or declined."),
    Timeout("Wallet timed out. Return here and retry."),
    Failed("Couldn't connect to the wallet. Open it, check your connection and try again."),
    WrongAccount("Choose a mainnet Solana account and connect again."),
    Disconnected("Disconnected locally. Revoke access in your wallet too.")
}

internal fun solanaFailure(error: Exception): SolanaIssue {
    for (cause in generateSequence<Throwable>(error) { it.cause }) {
        when (cause) {
            is TimeoutException, is TimeoutCancellationException, is SocketTimeoutException -> return SolanaIssue.Timeout
            is CancellationException, is InterruptedException -> return SolanaIssue.Cancelled
            is JsonRpc20Client.JsonRpc20RemoteException ->
                if (cause.code == ProtocolContract.ERROR_AUTHORIZATION_FAILED) return SolanaIssue.Cancelled
        }
    }
    return SolanaIssue.Failed
}

internal fun mainnetAccount(key: ByteArray?, chains: Array<out String>?): String? {
    // Legacy MWA omits the optional account chains and uses the requested cluster.
    if (chains != null && ProtocolContract.CHAIN_SOLANA_MAINNET !in chains) return null
    if (key == null || key.size != 32 || key.all { it == 0.toByte() }) return null
    return AddressQR.parse(publicAddress(key), Asset.Sol)
}

internal suspend fun MobileWalletAdapter.submit(
    sender: ActivityResultSender, transfer: SolanaTransfer, valid: () -> Boolean
): WalletOutcome {
    if (blockchain != Solana.Mainnet || !valid()) return WalletOutcome.NotSent
    var dispatched = false
    fun failure(error: Exception): WalletOutcome {
        if (!dispatched) return WalletOutcome.NotSent
        val code = generateSequence<Throwable>(error) { it.cause }
            .filterIsInstance<JsonRpc20Client.JsonRpc20RemoteException>().firstOrNull()?.code
        return if (code == ProtocolContract.ERROR_NOT_SIGNED) WalletOutcome.Declined else WalletOutcome.Uncertain
    }
    return try {
        val result = transact(sender) { authorization ->
            val current = authorization.accounts.firstOrNull()
            val approved = mainnetAccount(current?.publicKey, current?.chains)
            currentCoroutineContext().ensureActive()
            if (dispatched || blockchain != Solana.Mainnet || !transfer.authorized(approved) || !valid()) {
                return@transact if (dispatched) WalletOutcome.Uncertain else WalletOutcome.NotSent
            }
            val params = TransactionParams(null, "confirmed", false, null, null)
            dispatched = true
            val signatures = signAndSendTransactions(arrayOf(transfer.bytes()), params).signatures
            signatures.singleOrNull()?.let(transfer::receipt) ?: WalletOutcome.Uncertain
        }
        when (result) {
            is TransactionResult.Success -> result.payload
            is TransactionResult.NoWalletFound -> if (dispatched) WalletOutcome.Uncertain else WalletOutcome.NotSent
            is TransactionResult.Failure -> failure(result.e)
        }
    } catch (e: Exception) {
        currentCoroutineContext().ensureActive()
        failure(e)
    }
}
