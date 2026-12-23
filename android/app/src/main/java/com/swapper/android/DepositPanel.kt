package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.SecureFlagPolicy
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Duration
import java.time.Instant

@Composable
internal fun TransactionCheck(item: TrackedOrder, flow: DepositFlow) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxWidth().sticker(Color.White).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title("Wallet transaction", 20)
        Text(message ?: "Send only the transaction ID to a public ${item.from.network} provider to check its status.")
        if (busy) Busy("Checking ${item.from.network}...")
        else Action("Check transaction", Aqua) {
            if (busy) return@Action
            busy = true
            message = null
            scope.launch {
                try {
                    message = withTimeoutOrNull(25_000) { flow.confirmation(item) }?.message
                        ?: "The provider timed out. Check the explorer. Don't pay again."
                } catch (_: Exception) {
                    ensureActive()
                    message = "Couldn't verify the wallet transaction. Check the explorer and contact Rift. Don't pay again."
                } finally { busy = false }
            }
        }
    }
}

@Composable
internal fun WalletDeposit(
    item: TrackedOrder, flow: DepositFlow, model: SwapModel, now: Instant,
    openWallet: () -> Unit, approve: (DepositReview) -> Unit
) {
    val scope = rememberCoroutineScope()
    val asset = item.from
    val chain = asset.chain
    val account = flow.payer(item)
    val stage = flow.stage
    if (stage is DepositStage.Ready && stage.id == item.id) {
        val review = stage.review
        ReviewDeposit(review, now, review.item == item && review.valid(account, now),
            cancel = { flow.dismiss(item.id); model.evm.endReview() }, approve = { approve(review) })
    }
    Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Token(asset)
            Title("Pay on ${asset.network}", 21, Modifier.weight(1f))
        }
        when {
            stage is DepositStage.Checking -> Busy("Checking order, funds and fees...")
            stage is DepositStage.Waiting -> Text("Finish the pending wallet request before starting another.")
            account == null -> {
                val wallet = model.evm.session
                Text(when {
                    model.hideBalances -> "Hide balances is on. Turn it off in Wallets to allow a deposit check."
                    chain == FeeChain.Solana -> "Connect a Solana mainnet wallet to review a deposit."
                    wallet == null -> "Connect an EVM wallet with an approved ${asset.network} account."
                    wallet.selected.chain != chain -> "Select an approved ${asset.network} account in Wallets and use that network in your wallet."
                    !model.evm.online -> "WalletConnect is offline. Check your connection and reopen your wallet."
                    model.evm.unsupportedNetwork -> "Switch to ${asset.network} in your wallet or reconnect."
                    else -> "This account is read only. Allow a request for this order in Wallets. Nothing is sent until you review and approve the transfer."
                })
                Action(if (chain.chainId != null && wallet != null) "Open wallets" else "Choose wallet", Aqua, onClick = openWallet)
            }
            else -> {
                OrderField("Sending account", account.address, copy = true)
                Text("Rift will check the order. A public ${asset.network} provider will see the addresses and unsigned transfer to check balances and fees. No payment yet.",
                    color = Muted, fontSize = 14.sp)
                Action("Check deposit", Aqua, enabled = stage !is DepositStage.Ready) {
                    scope.launch { flow.check(item) }
                }
                TextButton(onClick = openWallet, modifier = Modifier.fillMaxWidth()) { Title("Change wallet", 16) }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ReviewDeposit(
    review: DepositReview, now: Instant, valid: Boolean, cancel: () -> Unit, approve: () -> Unit
) {
    val item = review.item
    val order = item.order
    val asset = item.from
    val gas = asset.chain.token
    val cost = review.cost
    val total = if (asset == gas) gas.displayUnits(item.baseUnits(256) + cost.fee)
        else "${order.amount} ${asset.ticker} + ${gas.displayUnits(cost.fee + cost.rent)}"
    ModalBottomSheet(onDismissRequest = cancel, containerColor = Paper,
        properties = ModalBottomSheetProperties(securePolicy = SecureFlagPolicy.SecureOn),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(start = 20.dp, end = 23.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Image(painterResource(R.drawable.swappythink), null, Modifier.size(50.dp))
                Title("Review deposit", 25, Modifier.weight(1f))
                IconButton(onClick = cancel) { Icon(Icons.Default.Close, "Close deposit preview") }
            }
            Column(Modifier.fillMaxWidth().sticker(Mint, 20).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Title("Send ${order.amount} ${asset.ticker} on ${asset.network}", 20)
                Text("Initial estimate: ${item.estimate} ${item.to.ticker} on ${item.to.network}. Rift reprices at execution.")
                HorizontalDivider(color = Ink)
                Text("Estimated network fee: ${gas.displayUnits(cost.fee)}")
                if (asset.chain == FeeChain.Base || asset.chain == FeeChain.Arbitrum) {
                    Text("Rollup data fees and wallet adjustments may change the total.", fontSize = 14.sp)
                }
                if (cost.rent.signum() > 0) Text("Account rent: ${gas.displayUnits(cost.rent)}")
                Title("Estimated total: $total", 18)
            }
            Column(Modifier.fillMaxWidth().sticker(Color.White).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OrderField("From your wallet", review.account.address)
                OrderField("Rift deposit on ${asset.network}", order.deposit)
                if (asset != gas) OrderField(if (asset.chain == FeeChain.Solana) "SPL token mint" else "ERC-20 transfer contract",
                    WalletBalances.token(asset))
                OrderField("Receive on ${item.to.network}", order.recipient)
                OrderField("Refund on ${asset.network}", order.refund ?: "Original sender")
            }
            if (valid) {
                val seconds = Duration.between(now, review.expires).seconds.coerceAtLeast(0)
                Text("Simulation passed. Preview expires in ${seconds}s.", color = Muted)
                if (review.account.privySession != null) {
                    Text("Send with Privy moves funds now. There may be no second prompt. Fees can change and the deposit cannot be reversed.")
                    Action("Send with Privy", Gold, onClick = approve)
                } else {
                    Text("This is a real deposit. Verify the network, addresses, amount and final fees in your wallet. Approval is irreversible. Don't pay separately.")
                    Action("Continue to wallet", Gold, onClick = approve)
                }
            } else {
                Text("Preview expired or wallet changed. Check the deposit again before paying.", color = Red)
                Action("Back to order", Aqua, onClick = cancel)
            }
            TextButton(onClick = cancel, modifier = Modifier.fillMaxWidth()) { Title("Cancel", 18) }
        }
    }
}
