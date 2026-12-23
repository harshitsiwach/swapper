package com.swapper.android

import android.content.ClipData
import android.content.ClipboardManager
import android.os.PersistableBundle
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val orderTime = DateTimeFormatter.ofPattern("MMM d, yyyy HH:mm z").withZone(ZoneId.systemDefault())
private const val storageWarning = "Couldn't read the order history. Don't send funds. Check your wallet history and contact Rift."

@Composable
internal fun WatchOrders(model: SwapModel) {
    if (model.showingSwappy || model.reviewing) return
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val orders by model.book.orders.collectAsState()
    val active = orders.filterNot { it.order.status.terminal }.map { it.id }
    if (active.isEmpty()) return
    LaunchedEffect(active, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            var interval = 9_000L
            while (true) {
                var failed = false
                for (id in active) if (!model.checkOrder(id)) failed = true
                interval = if (failed) (interval * 2).coerceAtMost(72_000L) else 9_000L
                delay(interval)
            }
        }
    }
}

@Composable
internal fun OrdersShortcut(model: SwapModel, open: () -> Unit) {
    val orders by model.book.orders.collectAsState()
    val active = orders.count { !it.order.status.terminal }
    val needsHelp = orders.any { it.order.status == OrderStatus.Underfunded || it.order.status == OrderStatus.Frozen }
    val color = when { needsHelp -> Pink; active > 0 -> Gold; else -> Color.White }
    Row(Modifier.fillMaxWidth().sticker(color, 17, 2)
        .clickable(role = Role.Button, onClick = open).heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Title("Orders", 18)
        Text(when { needsHelp -> "Needs Rift support"; active > 0 -> "$active in progress"; else -> "Track or recover a swap" },
            Modifier.weight(1f), fontSize = 14.sp, color = if (needsHelp) Ink else Muted)
        Icon(Icons.AutoMirrored.Filled.ArrowForward, null)
    }
}

@Composable
internal fun OrderForm(quote: Quote, model: SwapModel) {
    val (from, to) = quote.pair
    val focus = LocalFocusManager.current
    var destination by remember(quote.id) { mutableStateOf("") }
    var refund by remember(quote.id) { mutableStateOf("") }
    var confirmation by remember(quote.id) { mutableStateOf<OrderReview?>(null) }
    if (!model.book.readable) {
        Text(storageWarning, color = Red)
        return
    }
    if (model.creating) {
        Busy("Creating your order...")
        return
    }
    val accounts = model.balanceScope.owners(Instant.now())
    fun connected(asset: Asset): String? {
        val addresses = accounts[asset.chain] ?: return null
        val selected = model.evm.session?.selected?.takeIf { it.chain == asset.chain }?.address?.lowercase()
        return selected?.takeIf { it in addresses } ?: addresses.singleOrNull()
    }
    Title("Where should it go?", 21)
    OrderAddressField(to, "Recipient on ${to.network}", destination, connected(to)) { destination = it }
    OrderAddressField(from, "Refund on ${from.network} (optional)", refund, connected(from)) { refund = it }
    Text("Without a refund address, funds go back to the sender. If paying from an exchange, use your own refund address.",
        color = Muted, fontSize = 14.sp)
    val receiver = AddressQR.parse(destination.trim(), to)
    val returnTo = AddressQR.parse(refund.trim(), from)
    Action("Review order", Gold, enabled = receiver != null && (refund.isBlank() || returnTo != null)) {
        focus.clearFocus()
        if (receiver != null) confirmation = OrderReview(quote, receiver, returnTo)
    }
    confirmation?.let { review ->
        var feesAccepted by remember(review) { mutableStateOf(false) }
        AlertDialog(onDismissRequest = { confirmation = null }, title = { Title("Create Rift order?", 23) },
            properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn), containerColor = Paper,
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Title("${quote.amount} ${from.ticker} on ${from.network}", 18)
                    Title("Est. ${quote.output} ${to.ticker} on ${to.network}", 18)
                    Text("Includes ${quote.cost} ${to.ticker} in route costs. The rate is not locked.")
                    Text("Quote expires ${orderTime.format(quote.expires)}", fontSize = 14.sp, color = Muted)
                    OrderField("Receive on ${to.network}", review.recipient)
                    OrderField("Refund on ${from.network}", review.refund ?: "Original sender")
                    Text("Rift receives these addresses and your quote ID. No funds move until you deposit.")
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(feesAccepted, role = Role.Checkbox,
                        onValueChange = { feesAccepted = it }), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Checkbox(feesAccepted, onCheckedChange = null)
                        Text("I've checked the addresses and understand wallet fees are separate.")
                    }
                }
            }, confirmButton = {
                TextButton(enabled = feesAccepted, onClick = { confirmation = null; model.createOrder(review) }) {
                    Text("Create order", fontSize = 17.sp)
                }
            }, dismissButton = { TextButton(onClick = { confirmation = null }) { Text("Edit") } })
    }
}

@Composable
internal fun OrderPanel(
    model: SwapModel, flow: DepositFlow, openWallet: () -> Unit, approve: (DepositReview) -> Unit
) {
    val orders by model.book.orders.collectAsState()
    val selected = orders.find { it.id == model.selectedOrder }
    val back = { if (selected != null) model.openOrders() else model.closeOrders() }
    BackHandler(onBack = back)
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        PaperBackground()
        Column(Modifier.widthIn(max = 540.dp).fillMaxWidth().safeDrawingPadding().imePadding()
            .padding(start = 18.dp, end = 21.dp, top = 10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                IconButton(onClick = back, Modifier.sticker(Color.White, 24)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, if (selected == null) "Back to swap" else "All orders")
                }
                Title(if (selected == null) "Orders" else "Swap details", 28, Modifier.weight(1f))
                if (selected != null) IconButton(onClick = model::closeOrders) { Icon(Icons.Default.Close, "Back to swap") }
            }
            key(selected?.id) {
                val scroll = rememberScrollState()
                LaunchedEffect(selected?.state) {
                    if (selected?.state == PaymentState.Submitted) scroll.scrollTo(0)
                }
                Column(Modifier.fillMaxWidth().verticalScroll(scroll).padding(top = 20.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    when {
                        !model.book.readable -> {
                            Text(storageWarning, Modifier.sticker(Color.White).padding(16.dp), color = Red)
                            SupportLink()
                        }
                        selected == null -> OrderHistory(orders, model)
                        else -> OrderDetail(selected, model, flow, openWallet, approve)
                    }
                }
            }
        }
    }
}

@Composable
private fun OrderHistory(orders: List<TrackedOrder>, model: SwapModel) {
    var recovering by remember { mutableStateOf(orders.isEmpty()) }
    if (!recovering) Action("Recover a swap", Mint) { recovering = true }
    else RecoverOrder(model)
    if (orders.isEmpty()) {
        Row(Modifier.fillMaxWidth().sticker(Mint).padding(16.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Image(painterResource(R.drawable.swappyhello), null, Modifier.size(65.dp))
            Column {
                Title("No orders yet", 21)
                Text("Orders you create or recover will appear here. Quotes and paper trades stay separate.")
            }
        }
        Action("Back to swap", onClick = model::closeOrders)
    } else {
        Title("On this device", 20)
        orders.forEach { item ->
            Column(Modifier.fillMaxWidth().sticker(Color.White).clickable(role = Role.Button) { model.openOrders(item.id) }
                .padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Token(item.from)
                    Title("${item.from.ticker} to ${item.to.ticker}", 20, Modifier.weight(1f))
                    Token(item.to)
                    Icon(Icons.AutoMirrored.Filled.ArrowForward, null)
                }
                Text("${item.from.network} to ${item.to.network}  /  ${item.id.take(8)}...${item.id.takeLast(4)}", fontSize = 14.sp)
                Title(item.progress(Instant.now()).first, 17)
                Text(orderTime.format(item.order.created), color = Muted, fontSize = 13.sp)
                if (model.statusErrors[item.id] != null) Text("Couldn't refresh. Showing last saved status.", color = Red)
            }
        }
    }
    SupportLink()
}

@Composable
private fun RecoverOrder(model: SwapModel) {
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var input by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var matches by remember(input) { mutableStateOf(emptyList<RiftOrder>()) }
    val reference = OrderReference.parse(input)
    fun submit(selected: RiftOrder? = null) {
        if (reference == null || busy || (selected != null && selected !in matches)) return
        busy = true
        focus.clearFocus()
        message = null
        matches = emptyList()
        scope.launch {
            try {
                if (selected == null) {
                    val found = model.book.lookup(reference)
                    ensureActive()
                    matches = found
                    if (found.isEmpty()) message = "Not seen yet. Check the network and retry later. Don't send again."
                } else {
                    val tracked = model.book.recover(reference, selected)
                    ensureActive()
                    model.openOrders(tracked.id)
                }
            } catch (e: Exception) {
                ensureActive()
                message = e.orderMessage()
            } finally { busy = false }
        }
    }
    Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title("Recover a swap", 22)
        Text("Look up a Rift order ID or deposit transaction. New swaps are for tracking only.")
        OutlinedTextField(input, { input = it.take(128); message = null }, Modifier.fillMaxWidth(),
            enabled = !busy, label = { Text("Order ID or deposit transaction") }, maxLines = 5,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii))
        if (input.isNotEmpty() && reference == null) Text("Use a UUID, EVM hash, Bitcoin txid or exact Solana signature.", color = Red)
        message?.let { Text(it, color = Muted) }
        if (busy) Busy("Checking your swap...")
        else Action("Look up with Rift", Aqua, enabled = reference != null) { submit() }
        if (matches.isNotEmpty()) Text("Check the pair, date and full recipient. Track only the order you recognize.")
        matches.forEach { order ->
            val (from, to) = order.pair
            HorizontalDivider()
            Title("${order.amount} ${from.ticker} to ${to.ticker}", 19)
            Text("${from.network} to ${to.network} / ${orderTime.format(order.created)}", fontSize = 14.sp)
            OrderField("Recipient on ${to.network}", order.recipient)
            OrderField("Rift order ID", order.id)
            Action("Track this swap", Mint) { submit(order) }
        }
    }
}

@Composable
private fun OrderDetail(
    item: TrackedOrder, model: SwapModel, flow: DepositFlow, openWallet: () -> Unit, approve: (DepositReview) -> Unit
) {
    val scope = rememberCoroutineScope()
    val order = item.order
    DisposableEffect(item.id) { onDispose { flow.dismiss(item.id) } }
    LaunchedEffect(item) {
        if (item.state != PaymentState.WalletPending && !item.canPay(Instant.now())) model.evm.endReview()
    }
    var checking by remember { mutableStateOf(false) }
    val now by produceState(Instant.now()) {
        while (true) { value = Instant.now(); delay(1_000) }
    }
    val (status, guidance) = item.progress(now)
    val issue = model.statusErrors[item.id]
    val success = order.status == OrderStatus.Delivered
    Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Image(painterResource(if (success) R.drawable.swappyready else R.drawable.swappythink), null, Modifier.size(62.dp))
            Column(Modifier.weight(1f)) {
                Title(status, 22)
                Text("${item.from.network} to ${item.to.network}", color = Muted, fontSize = 14.sp)
            }
            if (!order.status.terminal) IconButton(enabled = !checking, onClick = {
                checking = true
                scope.launch { try { model.checkOrder(item.id) } finally { checking = false } }
            }) { Icon(Icons.Default.Refresh, "Update status") }
        }
        Text(guidance, Modifier.fillMaxWidth().sticker(if (success) Lime else Mint, 14, 2).padding(12.dp))
        if (item.state == PaymentState.TrackingOnly) Text("Recovered for tracking only. No payment actions.", color = Muted)
        OrderField("Order amount on ${item.from.network}", "${order.amount} ${item.from.ticker}")
        if (order.settled != null) OrderField(if (success) "Delivered" else "Refunded",
            "${order.settled} ${order.payoutAsset.ticker} on ${order.payoutAsset.network}")
        else if (item.estimate != null && !order.status.terminal)
            OrderField("Initial estimate (not locked)", "${item.estimate} ${item.to.ticker}")
        if (order.status == OrderStatus.Awaiting) Text("Deposit by ${orderTime.format(order.deadline)}", fontSize = 14.sp)
        if (checking) Busy("Checking with Rift...")
        else if (issue != null) Text("$issue Showing last saved status.", color = Red)
        else if (!order.status.terminal) Text(model.lastChecks[item.id]?.let { "Checked ${orderTime.format(it)}" }
            ?: "Saved status. Updates while the app is open.", color = Muted, fontSize = 13.sp)
    }
    val stage = flow.stage
    if (stage is DepositStage.Waiting && stage.id == item.id) {
        Busy(if (model.privy?.accounts != null) "Waiting for Privy..." else "Waiting for your wallet...")
        Text("Leaving this screen doesn't cancel the request. Never approve it twice.")
    } else {
        if (stage is DepositStage.Notice && stage.id == item.id && order.status == OrderStatus.Awaiting) {
            Text(stage.message, Modifier.fillMaxWidth().sticker(Color.White).padding(14.dp),
                color = if (stage.warning) Red else Ink)
        }
        if (item.canPay(now) && item.from.chain != FeeChain.Bitcoin) {
            WalletDeposit(item, flow, model, now, openWallet, approve)
        }
        if (item.submittedTx != null && order.status == OrderStatus.Awaiting && order.depositTx == null) {
            TransactionCheck(item, flow)
        }
        if (item.canRecheck(now) && stage !is DepositStage.Waiting) {
            UnpaidCheck(item, model.book) { flow.dismiss(item.id) }
        }
        if ((item.canPay(now) || item.awaiting(now) && item.state == PaymentState.External) &&
            (stage == null || stage is DepositStage.Notice)) {
            ExternalDeposit(item, model.book, issue == null)
        }
    }
    Column(Modifier.fillMaxWidth().sticker(Color.White).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title("Swap receipt", 21)
        OrderField("Rift order ID", item.id, copy = true)
        OrderField("Recipient on ${item.to.network}", order.recipient)
        OrderField("Refund on ${item.from.network}", order.refund ?: "Original sender")
        val submitted = item.submittedTx
        if (submitted != null && submitted != order.depositTx) TransactionField("Wallet submission", submitted, item.from)
        order.depositTx?.let { TransactionField("Deposit seen by Rift", it, item.from) }
        order.payoutTx?.let { TransactionField(if (success) "Delivery" else "Refund", it, order.payoutAsset) }
        if (submitted != null && order.depositTx != null && order.depositTx != submitted) {
            Text("The funding transaction differs from your wallet submission. Contact Rift. Don't pay twice.", color = Red)
        }
        Text("Keep a private copy of your ID. Reconnecting a wallet won't restore local orders.", color = Muted, fontSize = 14.sp)
    }
    SupportLink()
}

@Composable
private fun UnpaidCheck(item: TrackedOrder, book: OrderBook, cleared: () -> Unit) {
    val scope = rememberCoroutineScope()
    var confirm by remember(item) { mutableStateOf(false) }
    var busy by remember(item) { mutableStateOf(false) }
    var issue by remember(item) { mutableStateOf<String?>(null) }
    if (busy) Busy("Rechecking this order with Rift...")
    else TextButton(onClick = { confirm = true }, modifier = Modifier.fillMaxWidth()) {
        Title("Did the request fail?", 17)
    }
    issue?.let { Text(it, color = Red) }
    if (confirm) {
        var checked by remember { mutableStateOf(false) }
        AlertDialog(onDismissRequest = { confirm = false }, containerColor = Paper,
            title = { Title("Check your wallet first", 22) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("Rift can take time to detect payments. Check your wallet history and outstanding approvals. A second deposit can also be spent.")
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .toggleable(checked, role = Role.Checkbox, onValueChange = { checked = it }),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Checkbox(checked, onCheckedChange = null)
                        Text("I verified no funds were sent and no payment or approval is pending.")
                    }
                }
            },
            confirmButton = {
                TextButton(enabled = checked, onClick = {
                    confirm = false
                    issue = null
                    busy = true
                    scope.launch {
                        try {
                            book.recheckUnpaid(item)
                            cleared()
                        } catch (e: Exception) {
                            ensureActive()
                            issue = e.orderMessage()
                        } finally { busy = false }
                    }
                }) { Text("Recheck unpaid order") }
            },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text("Keep tracking") } })
    }
}

@Composable
private fun ExternalDeposit(item: TrackedOrder, book: OrderBook, current: Boolean) {
    val scope = rememberCoroutineScope()
    var confirm by remember { mutableStateOf(false) }
    var visible by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var issue by remember { mutableStateOf<String?>(null) }
    val order = item.order
    LaunchedEffect(current) { if (!current) visible = false }
    if (visible && current && item.state == PaymentState.External) {
        Column(Modifier.fillMaxWidth().sticker(Mint).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Title("Manual deposit", 22)
            Text("Send only ${item.from.ticker} on ${item.from.network}. Never reuse this address or make a second payment.")
            if (item.from != item.from.chain.token) OrderField("Verify this token, not the payment address", WalletBalances.token(item.from))
            OrderField("Amount (${item.from.ticker})", order.amount, copy = true)
            OrderField("Deposit on ${item.from.network}", order.deposit, copy = true)
            Text("Keep enough ${item.from.chain.token.ticker} for fees. Check every character in your wallet before sending.")
            if (!busy) Action("I've sent my deposit") {
                busy = true
                scope.launch {
                    try { book.markSent(item.id) }
                    catch (e: Exception) { ensureActive(); issue = e.orderMessage() }
                    finally { busy = false }
                }
            }
        }
    } else if (!busy) Action(if (item.state == PaymentState.External) "Show manual deposit" else "Pay manually", Mint) {
        confirm = true
    }
    if (busy) Busy("Checking deposit status...")
    issue?.let { Text(it, color = Red) }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, containerColor = Paper,
        title = { Title("Pay outside Swapper?", 22) },
        text = { Text("Only continue if you haven't already paid. This permanently switches this order to manual payment. Send ${order.amount} ${item.from.ticker} on ${item.from.network} once, before the deadline.") },
        confirmButton = {
            TextButton(onClick = {
                confirm = false
                busy = true
                issue = null
                scope.launch {
                    try {
                        book.external(item.id)
                        visible = true
                    } catch (e: Exception) { ensureActive(); issue = e.orderMessage() }
                    finally { busy = false }
                }
            }) { Text("I haven't paid") }
        }, dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel") } })
}

@Composable
internal fun OrderField(label: String, value: String, copy: Boolean = false) {
    val context = LocalContext.current
    var copied by remember(value) { mutableStateOf(false) }
    LaunchedEffect(copied) { if (copied) { delay(2_000); copied = false } }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(label, 16, Modifier.weight(1f))
            if (copy) TextButton(modifier = Modifier.semantics { contentDescription = "Copy $label" }, onClick = {
                val clip = ClipData.newPlainText(label, value)
                clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
                context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
                copied = true
            }) { Text(if (copied) "Copied" else "Copy") }
        }
        SelectionContainer { Text(value, fontFamily = FontFamily.Monospace, fontSize = 14.sp) }
    }
}

@Composable
private fun TransactionField(label: String, tx: String, asset: Asset) {
    val explorer = when (asset.chain) {
        FeeChain.Ethereum -> "etherscan.io"
        FeeChain.Base -> "basescan.org"
        FeeChain.Arbitrum -> "arbiscan.io"
        FeeChain.Bnb -> "bscscan.com"
        FeeChain.Solana -> "solscan.io"
        FeeChain.Bitcoin -> "mempool.space"
    }
    OrderField(label, tx, copy = true)
    ExternalLink("View on $explorer", "https://$explorer/tx/$tx")
}

@Composable
private fun SupportLink() {
    Text("For help, share the order ID with Rift support. Never share a private key or recovery phrase.", fontSize = 14.sp)
    ExternalLink("Rift support on Telegram", "https://t.me/riftsupportbot")
}

@Composable
private fun ExternalLink(label: String, url: String) {
    val browser = LocalUriHandler.current
    var failed by remember(url) { mutableStateOf(false) }
    TextButton(onClick = { failed = runCatching { browser.openUri(url) }.isFailure }) { Title(label, 16) }
    if (failed) SelectionContainer { Text("Couldn't open the link: $url", color = Red) }
}
