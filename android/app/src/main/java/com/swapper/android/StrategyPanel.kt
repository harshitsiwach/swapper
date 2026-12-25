package com.swapper.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal val strategyTime = DateTimeFormatter.ofPattern("MMM d, yyyy / HH:mm").withZone(ZoneId.systemDefault())
private val templates = listOf(PilotRule.Split, PilotRule.Trend, PilotRule.Dip)
private val tabs = listOf(StrategyPage.Explore, StrategyPage.Copies, StrategyPage.Code)

internal val PilotRule.title get() = when (this) {
    PilotRule.Split -> "Steady buys"
    PilotRule.Trend -> "Follow the trend"
    PilotRule.Dip -> "Dip and rebound"
}

internal val PracticeStrategy.explanation get() = when (rule) {
    PilotRule.Split -> "Buy $${dollars / 4} four times, evenly spaced. Hold to the end. All cash is exposed after buy four."
    PilotRule.Trend -> "Use ${trend.allocation}% of cash when the ${trend.fast}-sample average leads the ${trend.slow}. " +
        "Sell otherwise. Frequent reversals add fees."
    PilotRule.Dip -> "Use half the cash after a $drop% drop. Sell on recovery to the previous high. It may never recover."
}

@Composable
internal fun StrategyLabel(plan: PracticeStrategy) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Image(painterResource(plan.asset.icon), null, Modifier.size(36.dp))
        Column {
            Title(plan.rule.title, 20)
            Text(plan.summary, fontFamily = FontFamily.Monospace, fontSize = 14.sp)
        }
    }
}

private data class StrategyReview(val plan: PracticeStrategy, val original: String? = null)

@Composable
internal fun StrategyPanel(
    initial: CoachAction.Strategies, storage: DeskStorage? = null, prices: StrategyPrices = CoinbaseStrategyPrices,
    online: Boolean = marketOnline(), openPilot: () -> Unit, close: () -> Unit
) {
    val context = LocalContext.current
    val files = remember(storage) { storage ?: DeskFiles(context.noBackupFilesDir) }
    val library = remember(files, prices) { StrategyLibrary(files, prices) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var page by remember { mutableStateOf(initial.page) }
    var review by remember { mutableStateOf(initial.preview?.let { StrategyReview(it) }) }
    var query by remember { mutableStateOf(LabQuery(dollars = 100, period = PulsePeriod.Week)) }
    var seed by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var saving by remember { mutableStateOf(false) }
    var refreshing by remember { mutableStateOf(false) }
    var partial by remember { mutableStateOf(false) }
    var issue by remember { mutableStateOf<String?>(null) }
    val editing = review
    val dashboard = page == StrategyPage.Agents && editing == null
    val title = when {
        dashboard -> StrategyPage.Agents.title
        editing != null -> "Review strategy"
        else -> "Strategy Market"
    }
    val ready = library.tracks != null && library.error == null
    val replayPrices = prices.takeIf { online }
    LaunchedEffect(library) { library.restore() }
    LaunchedEffect(ready, dashboard, seed, retry, lifecycle, online) {
        if (!online || !ready || (!dashboard && seed == null)) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            do {
                refreshing = true
                try { partial = !library.refresh(if (dashboard) null else seed) }
                finally { refreshing = false }
                if (dashboard) delay(60_000)
            } while (dashboard)
        }
    }

    fun show(target: StrategyPage) {
        focus.clearFocus()
        page = target
        review = null
        seed = null
        issue = null
    }
    fun back() {
        if (saving) return
        if (review != null) show(page) else close()
    }
    fun write(action: suspend () -> Boolean, done: () -> Unit = {}) {
        if (saving || !ready) return
        saving = true
        issue = null
        scope.launch {
            try {
                if (action()) done() else issue = "Could not save this change. Reopen My copies and try again."
            } finally { saving = false }
        }
    }
    BackHandler(onBack = ::back)
    Box(Modifier.fillMaxSize().semantics { paneTitle = title }, contentAlignment = Alignment.TopCenter) {
        PaperBackground()
        Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().safeDrawingPadding().imePadding()) {
            Row(Modifier.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(enabled = !saving, onClick = ::back) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, if (editing == null) "Back to Swappy" else "Back to list")
                }
                Title(title, 25, Modifier.weight(1f))
                if (dashboard) IconButton(enabled = online && ready && !refreshing && !saving, onClick = { retry++ }) {
                    Icon(Icons.Default.Refresh, "Refresh dashboard")
                }
            }
            key(page, editing?.plan) {
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
                    .padding(start = 16.dp, top = 6.dp, end = 20.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    val tracks = library.tracks
                    (library.error ?: issue)?.let { Text(it, color = Red, fontWeight = FontWeight.Bold) }
                    if (tracks == null && library.error == null) Busy("Opening saved copies...")
                    if (dashboard) {
                        AgentDashboard(tracks, files, retry, online, refreshing, partial, ready && !saving, ::show,
                            inspect = { review = StrategyReview(it, it.code) },
                            begin = { code -> write({ library.begin(code) }) { retry++ } }, openPilot = openPilot)
                    } else if (editing != null) {
                        StrategyEditor(editing, tracks, ready && !saving, replayPrices, ::show) { plan, original ->
                            write({ library.save(plan, original) }) {
                                review = StrategyReview(plan, plan.code)
                                seed = plan.code
                            }
                        }
                        if (seed != null && (!online || partial)) Text("Copy saved. Check the dashboard when prices are available.", color = Muted)
                    } else {
                        CoachChoices(tabs.map { it.title }, tabs.indexOf(page)) { show(tabs[it]) }
                        CoachButton("Agent dashboard", Mint, Modifier.fillMaxWidth()) { show(StrategyPage.Agents) }
                        when (page) {
                            StrategyPage.Explore -> ExplorePlans(query, replayPrices, { query = it }) { review = StrategyReview(it) }
                            StrategyPage.Code -> StrategyCodeEntry { focus.clearFocus(); review = StrategyReview(it) }
                            StrategyPage.Copies -> if (tracks != null) {
                                SavedPlans(tracks, ready && !saving, { show(StrategyPage.Explore) },
                                    { review = StrategyReview(it, it.code) }, { code -> write({ library.remove(code) }) })
                            }
                            StrategyPage.Agents -> Unit
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MarketControls(query: LabQuery, update: (LabQuery) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        CoachMarketPicker(query.asset) { update(query.copy(asset = it)) }
        CoachChoices(LabQuery.periods.map { it.label }, LabQuery.periods.indexOf(query.period)) {
            update(query.copy(period = LabQuery.periods[it]))
        }
    }
    CoachChoices(listOf("$100", "$500", "$1,000"), LabQuery.sizes.indexOf(query.dollars)) {
        update(query.copy(dollars = LabQuery.sizes[it]))
    }
}

@Composable
private fun HistoricalReplay(query: LabQuery, prices: StrategyPrices?, content: @Composable (Backtest?) -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var retry by remember { mutableIntStateOf(0) }
    var loading by remember(query, retry, prices) { mutableStateOf(prices != null) }
    var report by remember(query, retry, prices) { mutableStateOf<Backtest?>(null) }
    LaunchedEffect(query, retry, lifecycle, prices) {
        if (prices == null) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            loading = true
            report = try {
                val history = prices.history(query.asset, query.period)
                withContext(Dispatchers.Default) { Backtest.run(query, history, Instant.now()) }
            } catch (_: Exception) { ensureActive(); null }
            loading = false
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Title("Historical replay", 20)
        Text("Coinbase USD / ${query.asset.ticker} / ${query.period.label}. Paper only. Not a forecast.", color = Muted, fontSize = 14.sp)
        val result = report
        when {
            prices == null -> Text("Offline. You can save rules now and replay them when you reconnect.")
            loading -> Busy("Checking Coinbase history...")
            result == null -> {
                Text("Not enough prices. You can still inspect and save rules.")
                TextButton(onClick = { retry++ }) { Text("Retry history") }
            }
            else -> {
                Text("Buy once: ${labChange(result.once.end, result.start)} / worst dip ${result.once.drawdown}",
                    fontWeight = FontWeight.Bold)
                Text("Through ${strategyTime.format(result.points.last().time)}", fontSize = 13.sp, color = Muted)
            }
        }
    }
    content(report.takeUnless { loading })
}

@Composable
private fun ExplorePlans(query: LabQuery, prices: StrategyPrices?, update: (LabQuery) -> Unit, open: (PracticeStrategy) -> Unit) {
    PerpCard {
        Title("Compare three rules", 22)
        Text("Same prices, same virtual budget. Each buy or sale costs $0.50. No wallet needed.")
        MarketControls(query, update)
    }
    HistoricalReplay(query, prices) { result ->
        for (rule in templates) {
            val plan = PracticeStrategy(query.asset, query.period, query.dollars, rule)
            val run = remember(result, plan) { result?.let(plan::replay) }
            PerpCard {
                StrategyLabel(plan)
                Text(plan.explanation)
                if (result != null && run != null) {
                    PerpFact("Net return", labChange(run.end, result.start))
                    PerpFact("Worst drawdown", run.drawdown)
                } else if (result != null) Text("Too few samples for this rule.", color = Muted)
                CoachButton("Review ${rule.title}", when (rule) {
                    PilotRule.Split -> Gold
                    PilotRule.Trend -> Aqua
                    PilotRule.Dip -> Pink
                }, Modifier.fillMaxWidth()) { open(plan) }
            }
        }
    }
}

@Composable
private fun StrategyCodeEntry(open: (PracticeStrategy) -> Unit) {
    var code by remember { mutableStateOf("") }
    var invalid by remember { mutableStateOf(false) }
    PerpCard {
        Title("Preview a shared rule", 21)
        Text("Paste a code from Swapper on web, iPhone or Android. Never paste wallet secrets.")
        OutlinedTextField(code, { code = it.take(81); invalid = false }, Modifier.fillMaxWidth(),
            label = { Text("Strategy code") }, placeholder = { Text("SWAPPY1:SOL:1W:100:DIP:5") },
            isError = invalid, maxLines = 4)
        if (invalid) Text("Paste only a supported SWAPPY1 code, without extra instructions.", color = Red)
        Action("Preview code", Aqua, code.isNotBlank()) {
            val plan = runCatching { PracticeStrategy.parse(code) }.getOrNull()
            if (plan == null) invalid = true else open(plan)
        }
        Text("A preview never saves a copy or starts a run.", fontSize = 14.sp, color = Muted)
    }
}

@Composable
private fun SavedPlans(tracks: List<StrategyTrack>, enabled: Boolean, explore: () -> Unit,
                       edit: (PracticeStrategy) -> Unit, remove: (String) -> Unit) {
    var confirm by remember { mutableStateOf<PracticeStrategy?>(null) }
    if (tracks.isEmpty()) {
        PerpCard {
            Title("No copies yet", 22)
            Text("Review a rule, then choose Copy strategy. Only prices after saving count toward your results.")
            Action("Explore strategies", Gold, onClick = explore)
        }
    } else {
        Text("${tracks.size} of ${StrategyLibrary.limit} saved on this device.", fontWeight = FontWeight.Bold)
        for (track in tracks) {
            PerpCard {
                StrategyLabel(track.plan)
                Text(track.plan.explanation)
                Text(track.since?.let { "Tracking since ${strategyTime.format(it)}" } ?: "No start date",
                    fontSize = 14.sp, color = Muted)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    CoachButton("Open copy", Aqua, Modifier.weight(1f)) { edit(track.plan) }
                    TextButton(enabled = enabled, onClick = { confirm = track.plan }) { Text("Remove", color = Red) }
                }
            }
        }
    }
    confirm?.let { plan ->
        PerpModal("Remove this copy?", close = { confirm = null }) {
            StrategyLabel(plan)
            Text("This also removes its performance record. Your paper portfolio and Autopilot are separate.")
            Action("Remove copy", Pink, enabled) { confirm = null; remove(plan.code) }
        }
    }
}

@Composable
private fun StrategyEditor(
    review: StrategyReview, tracks: List<StrategyTrack>?, enabled: Boolean, prices: StrategyPrices?,
    show: (StrategyPage) -> Unit, save: (PracticeStrategy, String?) -> Unit
) {
    var plan by remember { mutableStateOf(review.plan) }
    val saved = tracks?.any { it.plan.code == plan.code } == true
    val full = review.original == null && tracks?.size == StrategyLibrary.limit
    PerpCard {
        StrategyLabel(plan)
        MarketControls(plan.query) { plan = plan.copy(asset = it.asset, period = it.period, dollars = it.dollars) }
        CoachChoices(listOf("4 buys", "Trend", "Dip"), templates.indexOf(plan.rule)) {
            plan = plan.copy(rule = templates[it])
        }
        when (plan.rule) {
            PilotRule.Dip -> {
                Title("Drop from high", 16)
                CoachChoices(pilotDrops.map { "$it%" }, pilotDrops.indexOf(plan.drop)) { plan = plan.copy(drop = pilotDrops[it]) }
            }
            PilotRule.Trend -> RuleEditor(plan.trend) { plan = plan.copy(trend = it) }
            PilotRule.Split -> Unit
        }
        Text(plan.explanation)
        if (saved) {
            Text(if (review.original != null && review.original != plan.code) "Another copy has these rules. The original is unchanged."
                else "Saved in My copies.", fontWeight = FontWeight.Bold)
            Action("View performance", Gold) { show(StrategyPage.Agents) }
        } else {
            Text(when {
                full -> "Remove a copy to make space."
                review.original != null -> "Saving changes replaces this copy and starts a new record today."
                else -> "Track from now on this device. No wallet or live trades."
            }, fontSize = 14.sp, fontWeight = FontWeight.Bold)
            Action(if (review.original == null) "Copy strategy" else "Save changes", Gold, enabled && !full) {
                save(plan, review.original)
            }
        }
        CoachButton("My copies", Mint, Modifier.fillMaxWidth()) { show(StrategyPage.Copies) }
        OrderField("Strategy code", plan.code, copy = true)
        Text("Only the rules, not your results or account.", fontSize = 14.sp, color = Muted)
    }
    HistoricalReplay(plan.query, prices) { result ->
        if (result == null) return@HistoricalReplay
        val run = remember(result, plan) { plan.replay(result) }
        if (run == null) Text("Too few samples. Choose a shorter slow average or a different window.")
        else PerpCard {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Score("Buy once", result.once, result.start, Gold, Modifier.weight(1f))
                Score("Rule", run, result.start, Aqua, Modifier.weight(1f))
            }
            EquityChart(result.points, result.start, result.once, run, true)
            RiskRow("Risk & cost", "Once", "Rule")
            RiskRow("Worst dip", result.once.drawdown, run.drawdown)
            RiskRow("Fees", result.once.fees, run.fees)
            RiskRow("Time invested", result.once.exposure, run.exposure)
            Text("${run.entries.size} buys, ${run.exits.size} sales. Dip and trend signals fill on the next sample. " +
                "$0.50 per fill. No slippage or assumed final sale.", fontSize = 14.sp, color = Muted)
        }
    }
}
