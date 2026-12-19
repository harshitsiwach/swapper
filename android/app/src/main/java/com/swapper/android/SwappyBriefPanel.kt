package com.swapper.android

import android.Manifest
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant
import java.time.LocalDate
import java.time.format.DateTimeFormatter

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BriefSheet(memory: SwappyMemory, modelState: NanoState, model: SwapModel, close: () -> Unit,
                        explore: (MarketBoard) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember { mutableIntStateOf(0) }
    var snapshot by remember { mutableStateOf<PulseSnapshot?>(null) }
    // Keep the open report alive when the file picker pauses the brief and prices reload.
    var research by remember { mutableStateOf<Asset?>(null) }
    val board = MarketBoard(memory.favorites)
    LaunchedEffect(memory, attempt, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            snapshot = null
            while (true) {
                val result = loadPulse(memory.favorites, PulsePeriod.Day)
                ensureActive()
                snapshot = result
                delay(60_000)
            }
        }
    }
    ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
        properties = ModalBottomSheetProperties(securePolicy = SecureFlagPolicy.SecureOn),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            Title("Daily brief", 24)
            TextButton(onClick = close) { Title("Done", 16) }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            ReplyHeading("The last 24 hours", LocalDate.now().format(DateTimeFormatter.ofPattern("EEE, MMM d")), R.drawable.swappyhello)
            val data = snapshot
            if (data == null) Busy("Checking Coinbase...") else {
                BriefPrices(memory, data, modelState, research = { research = it }) { attempt++ }
                if (model.hideBalances) Text("Wallet balances are hidden in Settings.", color = Muted)
                else if (data.rows.isNotEmpty()) {
                    val scope = model.balanceScope
                    key(scope) { BriefPositions(scope, data.rows) }
                }
            }
            Action("Explore charts") { explore(board) }
            MarketIntelCard(BoardSection.News, memory.favorites, attempt)
            MarketIntelCard(BoardSection.Sentiment, memory.favorites, attempt)
            ReminderOptions()
            Text("Choose your markets and briefing style in Swappy Memory. Prices are sampled USD references, not Rift quotes or a forecast.",
                color = Muted, fontSize = 14.sp)
        }
    }
    research?.let { asset -> ResearchSheet(ResearchQuery(asset, PulsePeriod.Day), close = { research = null }) }
}

@Composable
private fun BriefPrices(memory: SwappyMemory, data: PulseSnapshot, state: NanoState, research: (Asset) -> Unit, retry: () -> Unit) {
    val board = MarketBoard(memory.favorites)
    Column(Modifier.fillMaxWidth().sticker(Color.White, 20, 4).padding(15.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title(PulseReading.boardBrief(board, data.rows), 18)
        memory.favorites.forEach { asset ->
            Box(Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Research ${asset.ticker}") { research(asset) }) {
                PulseRow(asset, data.rows.find { it.asset == asset }, PulseLens.Move, true, Icons.AutoMirrored.Filled.KeyboardArrowRight)
            }
        }
        val complete = memory.favorites.size == data.rows.size
        if (complete) {
            Text(PulseReading.boardBrief(board.copy(lens = PulseLens.Dip), data.rows))
            if (memory.guided) {
                val request = remember(data) { CoachRequest.briefingLesson(data.rows) }
                var lens by remember(data) { mutableStateOf((request.action as CoachAction.Pulse).query.lens) }
                var engine by remember(data) { mutableStateOf("Local rules") }
                LaunchedEffect(request, state) {
                    val (answer, name) = Swappy.coach(request, state)
                    lens = (answer as? CoachAction.Pulse)?.query?.lens ?: return@LaunchedEffect
                    engine = name
                }
                Column(Modifier.fillMaxWidth().sticker(Mint, 16, 2).padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Title("Swappy explains / $engine", 14)
                    Text(lens.explanation, fontSize = 14.sp)
                }
            }
        }
        data.checked?.let { Text("Coinbase / Checked ${boardClock.format(it)}", color = Muted, fontSize = 13.sp) }
        TextButton(onClick = retry) { Text(if (complete) "Refresh brief" else "Retry missing prices") }
    }
}

@Composable
private fun BriefPositions(scope: BalanceScope, readings: List<PulseReading>) {
    val symbols = readings.map { it.asset.ticker }
    val chains = scope.owners(Instant.now()).keys.filter { chain ->
        Asset.entries.any { it.network == chain.token.network && it.ticker in symbols }
    }
    var requested by remember(symbols) { mutableStateOf(false) }
    var holdings by remember(symbols) { mutableStateOf<List<Holding>?>(null) }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { requested = false; holdings = null }
    LaunchedEffect(symbols, requested) {
        if (!requested) return@LaunchedEffect
        val result = withTimeoutOrNull(30_000) { WalletBalances.holdings(scope) { it.ticker in symbols } }
        ensureActive()
        holdings = if (scope.owners(Instant.now()).keys.containsAll(chains)) result.orEmpty() else emptyList()
        delay(90_000)
        requested = false
        holdings = null
    }
    Column(Modifier.fillMaxWidth().sticker(Paper, 18, 3).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title("What moved in my wallet?", 18)
        val rows = holdings
        if (chains.isEmpty()) Text("Connect a wallet from the swap screen to check supported holdings.")
        else if (!requested) {
            Text(chains.joinToString(", ") { it.token.network } +
                ". Public RPCs receive your connected addresses. No addresses go to Swappy AI, price providers or Rift.")
            Action("Check balances", Aqua) { requested = true }
        } else {
            if (rows == null) Busy("Checking balances...") else {
                if (rows.isEmpty()) Text("Balances unavailable. Hide, then retry.")
                rows.forEach { holding ->
                    Text("${holding.asset.ticker} on ${holding.asset.network}\n" +
                        (BriefMove.estimate(holding, readings)?.label ?: "Unavailable"))
                }
                Text("Current value / 24h price effect on today's units. Not P&L. Excludes trades, fees and transfers.",
                    color = Muted, fontSize = 14.sp)
            }
            TextButton(onClick = { requested = false; holdings = null }) { Text("Hide balances") }
        }
    }
}

@Composable
private fun ReminderOptions() {
    val context = LocalContext.current
    var enabled by remember { mutableStateOf(BriefReminder.enabled(context)) }
    var denied by remember { mutableStateOf(false) }
    fun enable() {
        denied = !BriefReminder.allowed(context)
        if (!denied) { BriefReminder.change(context, true); enabled = true }
    }
    val notifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) enable() else denied = true
    }
    Title("9 AM reminder", 19)
    Text("Around 9 AM local time, subject to Android scheduling. No financial data in notifications. Separate from Swappy Memory.",
        fontSize = 14.sp, color = Muted)
    Action(if (enabled) "Turn off reminder" else "Remind me daily") {
        if (enabled) {
            BriefReminder.change(context, false)
            enabled = false
        } else if (Build.VERSION.SDK_INT >= 33) notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        else enable()
    }
    if (denied) Text("Allow daily brief notifications in Android Settings.", color = Red)
}
