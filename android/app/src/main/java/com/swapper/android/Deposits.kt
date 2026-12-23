package com.swapper.android

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.math.BigDecimal
import java.math.BigInteger
import java.time.Instant
import java.util.UUID

internal data class PaymentAccount(
    val chain: FeeChain, val address: String, val topic: String? = null, val privySession: UUID? = null
)

internal class DepositError(message: String) : IOException(message)

internal sealed interface Transfer

// No arbitrary calldata or allowances. Only the registered gas coin or
// transfer(address,uint256) on a known contract can reach the wallet.
internal class EvmTransfer private constructor(
    val item: TrackedOrder, val account: PaymentAccount, val target: String, val quantity: BigInteger, private val data: String
) : Transfer {
    val value = if (data == "0x") quantity else BigInteger.ZERO

    fun payload(): JSONObject = JSONObject().put("from", account.address).put("to", target)
        .put("value", "0x${value.toString(16)}").put("data", data)
        .put("chainId", "0x${requireNotNull(account.chain.chainId).toString(16)}")

    companion object {
        fun build(item: TrackedOrder, account: PaymentAccount): EvmTransfer {
            val asset = item.from
            require(asset.chain.chainId != null && asset.chain == account.chain)
            val deposit = item.order.deposit
            require(AddressQR.evm(account.address) && AddressQR.evm(deposit) && !deposit.equals(account.address, true))
            val units = item.baseUnits(256)
            if (asset == account.chain.token) return EvmTransfer(item, account, deposit, units, "0x")
            val transfer = "0xa9059cbb" + deposit.drop(2).lowercase().padStart(64, '0') + units.toString(16).padStart(64, '0')
            return EvmTransfer(item, account, WalletBalances.token(asset), units, transfer)
        }
    }
}

internal fun TrackedOrder.baseUnits(maxBits: Int): BigInteger {
    require(exactAmount(order.amount, from.decimals) == order.amount)
    val units = order.amount.toBigDecimal().movePointRight(from.decimals).toBigIntegerExact()
    require(units.signum() > 0 && units.bitLength() <= maxBits)
    return units
}

internal data class NetworkCost(val fee: BigInteger, val rent: BigInteger = BigInteger.ZERO) {
    init { require(fee.signum() > 0 && rent.signum() >= 0) }
}

internal fun Asset.displayUnits(units: BigInteger): String =
    "${BigDecimal(units, decimals).stripTrailingZeros().toPlainString()} $ticker"

internal enum class WalletConfirmation(val message: String) {
    Pending("No confirmed transaction yet. It may be pending or missing from this provider. Don't pay again."),
    Confirmed("The network processed the wallet transaction. Only Rift can confirm the deposit and delivery."),
    Failed("The network reports a failed transaction. Fees may still apply. Check the explorer and contact Rift before taking any action.")
}

// A chain receipt is evidence about one wallet transaction, not an order update.
internal suspend fun TrackedOrder.checkSubmission(read: ChainRead): WalletConfirmation {
    require(state == PaymentState.Submitted && order.status == OrderStatus.Awaiting)
    val tx = requireNotNull(submittedTx)
    require(tx == OrderReference.forAsset(tx, from))
    val chain = from.chain
    require(chain != FeeChain.Bitcoin)
    chain.verifyNetwork(read)
    if (chain == FeeChain.Solana) {
        val params = JSONArray().put(JSONArray().put(tx)).put(JSONObject().put("searchTransactionHistory", true))
        val entries = (read("getSignatureStatuses", params) as JSONObject).getJSONArray("value")
        require(entries.length() == 1)
        if (entries.isNull(0)) return WalletConfirmation.Pending
        val status = entries.getJSONObject(0)
        require(status.has("err"))
        return when (status.get("confirmationStatus")) {
            "processed" -> WalletConfirmation.Pending
            "confirmed", "finalized" -> if (status.isNull("err")) WalletConfirmation.Confirmed else WalletConfirmation.Failed
            else -> throw DepositError("Unknown confirmation status.")
        }
    }
    val result = read("eth_getTransactionReceipt", JSONArray().put(tx))
    if (result === JSONObject.NULL) return WalletConfirmation.Pending
    val receipt = result as JSONObject
    require(OrderReference.forAsset(receipt.get("transactionHash") as String, from) == tx)
    val target = if (from == chain.token) order.deposit else WalletBalances.token(from)
    require(target.equals(receipt.get("to") as String, ignoreCase = true))
    return when (receipt.get("status")) {
        "0x1" -> WalletConfirmation.Confirmed
        "0x0" -> WalletConfirmation.Failed
        else -> throw DepositError("Unknown receipt status.")
    }
}

internal class DepositReview private constructor(
    val item: TrackedOrder, val account: PaymentAccount, val checked: Instant, val cost: NetworkCost, val transfer: Transfer
) {
    val expires: Instant = checked.plusSeconds(if (account.chain == FeeChain.Solana) 35 else 60)

    fun valid(selected: PaymentAccount?, now: Instant) = selected == account && item.canPay(now) &&
        now >= checked && now < expires

    companion object {
        suspend fun prepare(
            item: TrackedOrder,
            account: PaymentAccount,
            read: ChainRead = account.chain::rpc,
            now: () -> Instant = Instant::now
        ): DepositReview {
            val chain = item.from.chain
            require(chain == account.chain && chain != FeeChain.Bitcoin && item.canPay(now()))
            require(AddressQR.parse(account.address, item.from) == account.address)
            chain.verifyNetwork(read)
            val available = WalletBalances.units(chain, chain.token, account.address, read)
            val checked = now()
            val review = if (chain == FeeChain.Solana) {
                val transfer = SolanaTransfer.prepare(item, account, read)
                DepositReview(item, account, checked, transfer.simulate(available, read), transfer)
            } else {
                val transfer = EvmTransfer.build(item, account)
                val cost = simulateEvm(item.from, transfer, available, read)
                DepositReview(item, account, checked, cost, transfer)
            }
            if (!review.valid(account, now())) throw DepositError("The simulation expired. Check the deposit again.")
            return review
        }

        private suspend fun simulateEvm(asset: Asset, tx: EvmTransfer, balance: BigInteger, read: ChainRead): NetworkCost {
            val chain = asset.chain
            val native = asset == chain.token
            suspend fun call(payload: JSONObject) = read("eth_call", JSONArray().put(payload).put("latest")) as String
            if (balance <= tx.value) throw DepositError("Not enough ${chain.token.ticker} on ${asset.network} for the deposit and gas.")
            if (!native) {
                val decimals = call(JSONObject().put("to", tx.target).put("data", "0x313ce567"))
                require(WalletBalances.evmUnits(decimals, false) == asset.decimals.toBigInteger())
                val available = WalletBalances.units(chain, asset, tx.account.address, read)
                if (available < tx.quantity) throw DepositError("Not enough ${asset.ticker} on ${asset.network}.")
            }
            val result = call(tx.payload())
            val succeeded = when {
                native -> result == "0x"
                asset == Asset.EthTether && result == "0x" -> true
                else -> result == "0x" + "1".padStart(64, '0')
            }
            if (!succeeded) throw DepositError("The transfer simulation failed. Check the amount and your sending account.")
            val gas = WalletBalances.evmUnits(read("eth_estimateGas", JSONArray().put(tx.payload())) as String, true)
            val price = WalletBalances.evmUnits(read("eth_gasPrice", JSONArray()) as String, true)
            val cost = NetworkCost(gas * price)
            if (balance < cost.fee + tx.value) throw DepositError("Leave enough ${chain.token.ticker} for network gas on ${asset.network}.")
            return cost
        }
    }
}
