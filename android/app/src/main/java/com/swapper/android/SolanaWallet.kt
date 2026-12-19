package com.swapper.android

import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import com.solana.mobilewalletadapter.clientlib.MobileWalletAdapter
import com.solana.mobilewalletadapter.clientlib.Solana
import com.solana.mobilewalletadapter.clientlib.TransactionParams
import com.solana.mobilewalletadapter.clientlib.TransactionResult
import com.solana.mobilewalletadapter.clientlib.protocol.JsonRpc20Client
import com.solana.mobilewalletadapter.common.ProtocolContract
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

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
