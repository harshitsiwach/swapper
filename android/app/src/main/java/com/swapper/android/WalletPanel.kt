package com.swapper.android

import android.content.Intent
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BarcodeFormat
import com.journeyapps.barcodescanner.BarcodeEncoder
import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant

@Composable
private fun StoreLink(label: String, appId: String) {
    val browser = LocalUriHandler.current
    var failed by remember(appId) { mutableStateOf(false) }
    TextButton(onClick = {
        failed = runCatching { browser.openUri("https://play.google.com/store/apps/details?id=$appId") }.isFailure
    }) { Title(label, 16) }
    if (failed) Text("Couldn't open Google Play. Search for the wallet there.", color = Red)
}

@Composable
internal fun WalletPanel(model: SwapModel, sender: ActivityResultSender) {
    val evm = model.evm
    val session = evm.session
    val context = LocalContext.current
    var missing by remember { mutableStateOf<EvmProvider?>(null) }
    if (evm.pending) {
        PairingPanel(evm) {
            evm.cancel()
            missing = it
        }
        return
    }
    Text("Quotes don't require a wallet. Connecting shares public addresses, not keys. Review and approve each deposit separately in Orders.",
        fontSize = 14.sp, color = Muted)
    val privy = model.privy
    if (privy != null) {
        PrivyPanel(privy, model.externalWallet, model.deposits.stage is DepositStage.Waiting)
        if (privy.progress != null) return
    }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .toggleable(model.hideBalances, role = Role.Switch, onValueChange = model::changeBalancePrivacy),
        verticalAlignment = Alignment.CenterVertically) {
        Title("Hide balances", 17, Modifier.weight(1f))
        Switch(checked = model.hideBalances, onCheckedChange = null)
    }
    if (!model.hideBalances && (privy?.accounts != null || session != null || model.address != null)) {
        var show by remember { mutableStateOf(false) }
        Action("View wallet balances", Gold) { show = true }
        if (show) InsightSheet(SwappyQuestion.Portfolio, model) { show = false }
    }
    if (privy?.accounts != null) return
    Title("EVM wallets", 20)
    if (evm.restoring) Busy("Checking saved wallet...")
    else if (session == null) {
        Text(evmNetworks.joinToString(" · ") { it.token.network }, fontSize = 14.sp)
        if (!evm.configured) Text("WalletConnect is not configured in this build. Solana is still available.", color = Red)
        else {
            evm.message?.let { Text(it, color = Red) }
            missing?.let { wallet ->
                AlertDialog(onDismissRequest = { missing = null }, containerColor = Paper,
                    title = { Title("Can't open ${wallet.label}", 21) },
                    text = {
                        Column {
                            Text("Install or update ${wallet.label} and open it once. Or use WalletConnect with another app or a second device.")
                            StoreLink("View in Google Play", requireNotNull(wallet.appId))
                        }
                    },
                    confirmButton = {
                        TextButton(onClick = {
                            missing = null
                            evm.connect(EvmProvider.WalletConnect)
                        }) { Text("Use WalletConnect") }
                    },
                    dismissButton = { TextButton(onClick = { missing = null }) { Text("Cancel") } })
            }
            Column(Modifier.fillMaxWidth().sticker(Color.White), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                EvmProvider.entries.forEach { provider ->
                    Row(Modifier.fillMaxWidth().clickable(enabled = !model.connecting, role = Role.Button) {
                        // An empty wc: probe is not a valid pairing and can miss installed handlers.
                        if (provider.appId != null && context.packageManager.getLaunchIntentForPackage(provider.appId) == null)
                            missing = provider
                        else evm.connect(provider)
                    }.heightIn(min = 60.dp).padding(horizontal = 16.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Image(painterResource(provider.icon), null, Modifier.size(32.dp))
                        Column(Modifier.weight(1f)) {
                            Title(provider.label, 18)
                            if (provider.appId == null) Text("Other wallets or QR code", fontSize = 13.sp, color = Muted)
                        }
                        Icon(Icons.AutoMirrored.Filled.ArrowForward, null)
                    }
                }
            }
        }
    } else {
        val orders by model.book.orders.collectAsState()
        val order = orders.firstOrNull { it.id == model.selectedOrder && it.canPay(Instant.now()) &&
            it.from.chain == session.selected.chain && !model.hideBalances }
        val authorised = order != null && evm.payer(order) != null
        Column(Modifier.fillMaxWidth().sticker(Mint).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Image(painterResource(evm.provider.icon), null, Modifier.size(32.dp))
                Title(evm.provider.label, 20)
            }
            Text(if (evm.online) "Approved accounts" else "Saved accounts · Relay offline")
            for (account in session.accounts) {
                val selected = session.selected == account
                Row(Modifier.fillMaxWidth().sticker(if (selected) Aqua else Color.White, 14, 2)
                    .clickable(role = Role.Button) { evm.select(account) }.padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Image(painterResource(account.chain.token.badge), null, Modifier.size(24.dp))
                    Column(Modifier.weight(1f)) {
                        Title(account.chain.token.network + if (selected && authorised) " (one deposit)" else " (read only)", 16)
                        Text(account.address.take(6) + "..." + account.address.takeLast(4), fontFamily = FontFamily.Monospace)
                    }
                    if (selected) Icon(Icons.Default.CheckCircle, "Selected account")
                }
            }
            OrderField("Selected address", session.selected.address, copy = true)
            Text("Selection is local. It doesn't switch the network in your wallet.", fontSize = 13.sp)
            if (evm.unsupportedNetwork) {
                Text("Switch to ${session.selected.chain.token.network} in your wallet or reconnect to enable deposit requests.")
            } else evm.message?.let { Text(it, color = Muted) }
            if (authorised) {
                Text("One request allowed for this order. Return to Orders to review the transfer and fees before approving in your wallet.")
                TextButton(onClick = evm::disableDeposits) { Title("Cancel deposit access", 17) }
            } else if (order != null && !evm.unsupportedNetwork) {
                Text("Allow one request for ${order.order.amount} ${order.from.ticker} on ${order.from.network}? This opens a separate connection and sends no funds.")
                Action("Allow deposit access", Gold, enabled = evm.online && !model.connecting) {
                    evm.connect(evm.provider, order)
                }
            }
            TextButton(onClick = evm::disconnect) { Title("Disconnect EVM", 17) }
        }
    }
    Title("Solana", 20)
    model.address?.let { OrderField("Mainnet account", it, copy = true) }
    model.walletIssue?.let { issue ->
        Text(issue.message, color = Red)
        if (issue == SolanaIssue.Missing) {
            StoreLink("Get Phantom", "app.phantom")
            StoreLink("Get Solflare", "com.solflare.mobile")
        }
    }
    if (model.connecting) {
        Busy("Waiting for Solana wallet...")
        TextButton(onClick = model::stopWalletRequest) { Title("Stop waiting", 17) }
    } else Action(if (model.address == null) "Connect Solana wallet" else "Disconnect Solana", Aqua) { model.wallet(sender) }
}

private enum class LoginStep { Start, Email, Code }

@Composable
internal fun PrivyPanel(wallet: PrivyWallet, external: Boolean, paying: Boolean) {
    val scope = rememberCoroutineScope()
    val accounts = wallet.accounts
    val progress = wallet.progress
    // Never persist the email or a one-time code in the saved instance state.
    var step by remember(accounts) { mutableStateOf(LoginStep.Start) }
    var email by remember(accounts) { mutableStateOf("") }
    var code by remember(accounts) { mutableStateOf("") }
    Column(Modifier.fillMaxWidth().sticker(Mint, 22, 4).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title(if (accounts == null) "One sign-in, two wallets" else "Privy connected", 21)
        wallet.error?.let { Text(it, color = Red) }
        when {
            progress != null -> {
                Busy(progress)
                Text("Connecting never sends a deposit.", fontSize = 14.sp)
                TextButton(onClick = wallet::stopWaiting) { Title("Stop waiting", 17) }
            }
            paying -> Text("Finish the pending wallet request before changing wallets.")
            external -> Text("Disconnect your external EVM and Solana wallets first to use Privy.")
            accounts != null -> {
                OrderField("Ethereum, Base, Arbitrum and BNB Chain", accounts.ethereum, copy = true)
                OrderField("Solana mainnet", accounts.solana, copy = true)
                Text("Sign out to disconnect both accounts. Orders stay on this phone.", fontSize = 14.sp)
                TextButton(onClick = { scope.launch { wallet.logout() } }) { Title("Sign out of Privy", 17) }
            }
            step == LoginStep.Start -> {
                Text("Use an email code to open or create your EVM and Solana wallets. This won't import funds from another wallet.")
                Action("Continue with Privy") {
                    scope.launch { if (wallet.open() && wallet.accounts == null) step = LoginStep.Email }
                }
            }
            else -> {
                if (step == LoginStep.Email) {
                    val address = email.trim()
                    OutlinedTextField(email, { email = it.take(254) }, Modifier.fillMaxWidth(),
                        label = { Text("Email address") }, singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email))
                    Action("Send email code", enabled = address.matches(Regex("[^\\s@]+@[^\\s@]+"))) {
                        scope.launch {
                            if (wallet.sendCode(address)) {
                                email = address
                                step = LoginStep.Code
                            }
                        }
                    }
                } else {
                    Text("Enter the six-digit code sent to $email.")
                    OutlinedTextField(code, { code = it.filter { digit -> digit in '0'..'9' }.take(6) },
                        Modifier.fillMaxWidth(), label = { Text("Email code") }, singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
                    Action("Verify and connect", enabled = code.length == 6) {
                        val entered = code
                        code = ""
                        scope.launch { wallet.verify(email, entered) }
                    }
                    TextButton(onClick = {
                        code = ""
                        scope.launch { wallet.sendCode(email) }
                    }) { Title("Resend code", 17) }
                }
                TextButton(onClick = { code = ""; step = LoginStep.Start }) { Title("Back to wallets", 17) }
            }
        }
    }
}

@Composable
private fun PairingPanel(evm: EvmWallet, unavailable: (EvmProvider) -> Unit) {
    val provider = evm.provider
    val uri = evm.pairingUri
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var missing by remember(uri) { mutableStateOf(false) }
    fun open() {
        if (uri == null || uri != evm.pairingUri || provider != evm.provider ||
            !lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        missing = !provider.openPairing(uri) { link, target ->
            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri()).setPackage(target)) }.isSuccess
        }
        if (missing && provider.appId != null && evm.session == null) unavailable(provider)
    }
    val account = evm.session?.selected
    if (account != null) {
        Title("Deposit permission", 20)
        Text("Approve only ${account.chain.token.network} for this account. This step doesn't send a transaction.")
        Text(account.address, fontFamily = FontFamily.Monospace, fontSize = 14.sp)
    } else Text("Read-only connection. No transaction access requested.", color = Muted)
    if (uri == null) {
        Busy("Connecting to ${provider.label}...")
    } else {
        if (provider.appId != null) {
            LaunchedEffect(uri) { open() }
            Text("Confirm the connection in ${provider.label}, then return here. No payment or signature is needed.")
            Action("Open ${provider.label}", Aqua) { open() }
        } else {
            val qr by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, uri) {
                value = withContext(Dispatchers.Default) {
                    BarcodeEncoder().encodeBitmap(uri, BarcodeFormat.QR_CODE, 768, 768).asImageBitmap()
                }
            }
            Column(Modifier.fillMaxWidth().sticker(Color.White).padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Title("WalletConnect", 21)
                qr?.let {
                    Image(it, "Pairing QR code", Modifier.sizeIn(maxWidth = 260.dp, maxHeight = 260.dp)
                        .fillMaxWidth().aspectRatio(1f), filterQuality = FilterQuality.None)
                } ?: Busy("Preparing QR code...")
                Text("Scan with a wallet on another device. Keep this code private.", color = Muted, fontSize = 14.sp)
            }
            Action("Open a wallet app", Aqua) { open() }
        }
        if (missing) Text(if (account == null) "No compatible app found. Scan the QR with a wallet on another device."
            else "Couldn't open the wallet. Cancel and retry with the original account.", color = Red)
    }
    evm.message?.let { Text(it, color = Red) }
    TextButton(onClick = { evm.cancel() }, modifier = Modifier.fillMaxWidth()) { Title("Cancel connection", 18) }
}
