package com.swapper.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import java.math.BigDecimal

@Composable
internal fun LiveLocked(testnet: () -> Unit) {
    PerpCard {
        Title("Live trading locked", 24)
        Text("Real-money orders are off on this build. Paper uses mainnet prices. Privy testnet uses separate test funds.")
        Action("Try testnet", Mint, onClick = testnet)
    }
}

@Composable
internal fun WalletPerps(
    mode: PerpMode, wallet: PrivyWallet?, external: Boolean, files: DeskStorage, coin: String, prices: PerpSnapshot?,
    now: Long, active: () -> Boolean, block: (Boolean) -> Unit, testnet: () -> Unit
) {
    val live = mode == PerpMode.Live
    var allowed by remember { mutableStateOf<Boolean?>(if (live) null else true) }
    LaunchedEffect(live) {
        if (live) while (true) {
            allowed = try { Hyperliquid.released(mode.net) } catch (_: Exception) { ensureActive(); false }
            delay(30_000)
        }
    }
    if (allowed != true) {
        if (allowed == null) Busy("Checking live availability...") else LiveLocked(testnet)
        return
    }
    val handler = LocalUriHandler.current
    PerpCard(if (live) Pink else Mint) {
        Title(if (live) "Live / real funds at risk" else "Hyperliquid testnet", 22)
        Text(if (live) "Each action changes your real account." else "Separate prices and test funds, not a paper simulation.")
        Text("Use an already-funded Standard account. No deposits or automatic trades. Each action needs review and a Privy signature.")
    }
    if (wallet == null) {
        PerpCard { Text("Privy is not configured on this build.") }
        return
    }
    val pair = wallet.accounts
    if (pair == null || external) {
        PrivyPanel(wallet, external, false)
        return
    }
    val signer = remember(pair) { wallet.perpsSigner() }
    if (signer == null || !signer.current()) {
        PerpCard { Text("Privy account changed. Reopen the desk and verify your wallet.") }
        return
    }
    val exchange = remember(signer) { PerpExchange(mode.net, signer, files, active) }
    var busy by remember { mutableStateOf<String?>(null) }
    var sending by remember { mutableStateOf(false) }
    var checking by remember { mutableStateOf(false) }
    var task by remember { mutableStateOf<Job?>(null) }
    var review by remember { mutableStateOf<PerpReview?>(null) }
    var account by remember { mutableStateOf<PerpAccount?>(null) }
    var input by remember { mutableStateOf(PerpInput(margin = "20", leverage = 1)) }
    var record by remember { mutableStateOf<PerpRecord?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var storageReady by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    suspend fun loadRecord() {
        try { record = exchange.record(); storageReady = true }
        catch (_: Exception) { storageReady = false; problem = invalidHistory }
    }
    LaunchedEffect(exchange) { loadRecord() }
    DisposableEffect(exchange) {
        onDispose { exchange.invalidate(); task?.cancel(); block(false) }
    }
    fun work(label: String, action: suspend () -> Unit) {
        if (busy != null || !active() || !storageReady) return
        busy = label
        block(true)
        problem = null
        task = scope.launch {
            try {
                action()
            } catch (e: Exception) {
                ensureActive()
                problem = e.perpMessage()
            } finally {
                if (active()) {
                    sending = false
                    checking = false
                    busy = null
                    block(false)
                }
            }
        }
    }
    fun prepare(kind: PerpAction) {
        work("Checking account, price and risk...") {
            val next = exchange.prepare(coin, kind, input)
            account = next.account
            review = next
        }
    }
    PerpCard {
        OrderField("Privy Ethereum", pair.ethereum, copy = true)
        problem?.let { Text(it, color = Red, fontWeight = FontWeight.Bold) }
        val last = record
        if (last != null) {
            Text(last.message, color = if (last.pending) Red else Ink)
            PerpCoinLine(last.coin, Alignment.Top) {
                OrderField("${mode.name} / ${last.coin} ${if (last.setting) "setting" else "order"}", last.id, copy = true)
            }
            if (last.pending || !last.setting) CoachButton(
                if (last.pending) "Check original action" else "Check order status", Gold, Modifier.fillMaxWidth(),
                enabled = busy == null && storageReady
            ) {
                work("Checking original action...") {
                    account = null
                    exchange.reconcile(last)
                    loadRecord()
                }
            }
        }
        val loading = busy
        val balance = account?.takeIf { now - it.checked in 0..34_999 }
        if (loading != null) {
            Busy(loading)
            if (checking && !sending) TextButton(onClick = {
                task?.cancel()
                exchange.invalidate()
                account = null
                problem = "Stopped waiting. Check the original action if shown."
                scope.launch { loadRecord() }
            }) { Text("Cancel before submission") }
        } else if (storageReady) {
            if (balance == null) Text("Share this public address with Hyperliquid to read margin, open orders, fees and 24h losses.")
            else AccountTicket(balance, prices, input, last?.pending != true, { input = it }, ::prepare)
            CoachButton(if (balance == null) "Check ${mode.name.lowercase()} account" else "Refresh account",
                Mint, Modifier.fillMaxWidth()) {
                work("Reading ${mode.name.lowercase()} account...") {
                    account = null
                    account = exchange.account(coin)
                    loadRecord()
                }
            }
        }
        Text("One isolated position, 3x and $250 maximum. The $100 entry check includes 24h losses, fees, funding paid and new margin. It is not a guaranteed loss cap.",
            fontSize = 14.sp, color = Muted)
        TextButton(enabled = busy == null, onClick = {
            val host = if (live) "app.hyperliquid.xyz" else "app.hyperliquid-testnet.xyz"
            runCatching { handler.openUri("https://$host/trade") }.onFailure { problem = "No browser available." }
        }) { Text("Manage positions on Hyperliquid ${mode.net.name.lowercase()}") }
        TextButton(enabled = busy == null, onClick = { scope.launch { wallet.logout() } }) { Text("Sign out of Privy") }
    }
    review?.let { r ->
        WalletReview(r, now, prices != null, close = { review = null; exchange.invalidate() }) {
            review = null
            account = null
            checking = true
            work("Waiting for Privy and final checks...") {
                try {
                    exchange.submit(r) {
                        sending = true
                        busy = "Sent once. Waiting for Hyperliquid..."
                    }
                } finally { loadRecord() }
            }
        }
    }
}

@Composable
private fun AccountTicket(
    account: PerpAccount, prices: PerpSnapshot?, input: PerpInput, ready: Boolean,
    update: (PerpInput) -> Unit, prepare: (PerpAction) -> Unit
) {
    PerpFact("Equity", account.equity.usd())
    PerpFact("Leverage", account.setting.label)
    PerpFact("Available to trade", account.available[input.side.ordinal].usd())
    PerpFact("Positions / orders", "${account.positions.size} / ${account.openOrders}")
    PerpFact("24h allowance left", account.spent?.let { (perpRiskLimit - it).max(BigDecimal.ZERO).usd() } ?: "Unknown")
    val position = account.position
    if (position != null) {
        PerpCoinLine(position.coin) { Title("${position.coin} ${position.side} / ${position.setting.label}", 18) }
        PerpFact("Size", position.size.wire())
        PerpFact("Entry", position.entry.price())
        PerpFact("Margin", position.margin.usd())
        PerpFact("Open P&L", position.pnl.usd())
        PerpFact("Funding", position.funding.usd())
        PerpFact("Liquidation", position.liquidation?.price() ?: "--")
        if (position.setting.type != "isolated") Text("Manage cross positions on Hyperliquid.")
        else Action("Review reduce-only close", Gold, ready && prices != null) { prepare(PerpAction.Close) }
        return
    }
    if (!ready) return
    PerpTicket(account.coin, input, false, update)
    val setting = account.setting != PerpSetting("isolated", input.leverage)
    val preview = prices?.let { s ->
        runCatching {
            account.checkEntry(s.row, input.leverage)
            if (setting) null else s.ticket(input, System.currentTimeMillis(), rate = account.rate).also(account::checkOrder)
        }
    }
    preview?.getOrNull()?.let { PerpTerms(it) }
    preview?.exceptionOrNull()?.let { Text(it.perpMessage(), color = Red) }
    if (setting) Text("Change to ${input.leverage}x isolated first. This is a separate signature, not an order.")
    Action(if (setting) "Review isolated leverage" else "Review ${input.side.name.lowercase()}", Gold, preview?.isSuccess == true) {
        prepare(if (setting) PerpAction.Isolate else PerpAction.Open)
    }
}

@Composable
private fun WalletReview(review: PerpReview, now: Long, fresh: Boolean, close: () -> Unit, submit: () -> Unit) {
    var checked by remember(review) { mutableStateOf(false) }
    val live = review.market.net == PerpNet.Mainnet
    val label = if (live) "live" else "testnet"
    val seconds = (review.expires - now + 999) / 1000
    val q = review.quote
    PerpModal("Review $label action", close) {
        Text(if (live) "MAINNET / REAL FUNDS AT RISK" else "TESTNET / TEST FUNDS ONLY",
            color = if (live) Red else Ink, fontWeight = FontWeight.Bold)
        OrderField("Privy Ethereum", review.account.user)
        PerpCoinLine(review.market.coin) {
            Title(if (q == null) "Change ${review.market.coin} setting" else
                "${if (q.closing) "Close" else "Open"} ${q.row.coin} ${q.side}", 20)
        }
        PerpFact("Current setting", review.account.setting.label)
        PerpFact("Isolated leverage", "${review.leverage}x")
        PerpFact("Mark", review.market.mark.price())
        PerpFact("Hourly funding", review.market.fundingLabel)
        if (q == null) Text("No order included. Review each trade separately.")
        else {
            PerpTerms(q)
            Text(if (q.closing) "Reduce-only. This cannot reverse the position." else "You can lose all isolated margin. No automatic stop or exit.")
            Text("Immediate or cancel within 0.50% of mark. A partial fill can leave an open position.")
        }
        Text("Privy signs a HyperCore action called Agent on domain 1337. This does not authorize a bot.", fontSize = 14.sp)
        Row(Modifier.fillMaxWidth().toggleable(checked, role = Role.Checkbox) { checked = it }.heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked, onCheckedChange = null, modifier = Modifier.padding(10.dp))
            Text(if (live) "I understand this changes my real account." else "I checked the testnet account and action.")
        }
        Action(if (fresh && seconds > 0) "Sign $label action (${seconds}s)" else "Review expired",
            if (live) Pink else Aqua, checked && fresh && seconds > 0, submit)
    }
}
