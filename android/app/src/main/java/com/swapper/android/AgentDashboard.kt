package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonNull
import java.math.BigInteger
import java.time.Instant

private fun BigInteger.pnl() = (if (signum() > 0) "+" else "") + labMoney(this)

@Composable
internal fun AgentDashboard(
    tracks: List<StrategyTrack>?, files: DeskStorage, revision: Int, online: Boolean, refreshing: Boolean, partial: Boolean,
    enabled: Boolean, show: (StrategyPage) -> Unit, inspect: (PracticeStrategy) -> Unit,
    begin: (String) -> Unit, openPilot: () -> Unit
) {
    if (tracks != null) {
        val records by produceState<List<Pair<StrategyTrack, StrategyPerformance?>>?>(null, tracks) {
            value = withContext(Dispatchers.Default) { tracks.map { it to it.report() } }
        }
        val items = records
        if (items == null) Busy("Checking saved results...")
        else {
            val status = when {
                items.isEmpty() -> null
                !online -> "Offline. Showing saved checks only."
                refreshing -> "Checking Coinbase prices..."
                partial -> "Some prices are unavailable. Refresh to retry."
                else -> null
            }
            Scoreboard(items.mapNotNull { it.second }, items.size, status)
            if (items.isNotEmpty()) {
                for ((track, report) in items) key(track.plan.code) {
                    ForwardCard(track, report, enabled, begin, inspect)
                }
            }
            Action(if (items.isEmpty()) "Copy a strategy" else "Manage copies", Gold) {
                show(if (items.isEmpty()) StrategyPage.Explore else StrategyPage.Copies)
            }
            if (items.isNotEmpty()) Text("Coinbase USD prices after saving, not a backtest. Checks run here, not in the background. " +
                "$0.50 per simulated fill. Open holdings exclude exit fees and slippage.", fontSize = 14.sp, color = Muted)
        }
    }
    PilotSummary(files, revision, openPilot)
}

@Composable
private fun Scoreboard(reports: List<StrategyPerformance>, total: Int, status: String?) {
    PerpCard(Mint) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("PAPER ONLY", Modifier.sticker(Lime, 16, 1).padding(horizontal = 10.dp, vertical = 4.dp),
                    fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                Title(if (total == 0) "Your first agent" else "Spot copies / net P&L", 21)
                if (total > 0) Text(if (reports.isEmpty()) "--" else reports.sumOf { it.net }.pnl(),
                    fontFamily = FontFamily.Monospace, fontSize = 29.sp, fontWeight = FontWeight.Bold)
            }
            Image(painterResource(R.drawable.swappyready), null, Modifier.width(80.dp).aspectRatio(1.2f))
        }
        Text(when {
            total == 0 -> "Copy a spot rule to see how it does from today against buying once. No wallet needed."
            reports.isEmpty() -> "Waiting for prices. No copies counted yet."
            reports.size != total -> "Only ${reports.size} of $total copies have prices. Unpriced copies are excluded."
            total == 1 -> "One spot copy at its last check."
            else -> "$total spot copies with separate budgets."
        })
        if (reports.isNotEmpty()) PerpFact("Win rate on exits",
            winLabel(reports.sumOf { it.wins }, reports.sumOf { it.run.exits.size }))
        if (status != null) Text(status, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun ForwardCard(
    track: StrategyTrack, report: StrategyPerformance?, enabled: Boolean, begin: (String) -> Unit,
    inspect: (PracticeStrategy) -> Unit
) {
    val plan = track.plan
    val ended = track.end?.let { Instant.now() >= it } == true
    PerpCard {
        StrategyLabel(plan)
        if (track.since == null) {
            Text("This older copy has no saved start date. No past results will be added.")
            Action("Track from today", Gold, enabled) { begin(plan.code) }
        } else {
            Text("Since ${strategyTime.format(track.since)}", fontSize = 14.sp, color = Muted)
            if (report == null) Text(if (ended) "Window ended without a recorded price."
                else "Waiting for the first post-copy price. Refresh when online.")
            else {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Score("Copy", report.run, report.start, Aqua, Modifier.weight(1f))
                    Score("Buy once", report.once, report.start, Gold, Modifier.weight(1f))
                }
                if (track.samples.size > 1) EquityChart(report.points, report.start, report.once, report.run, true)
                PerpFact("Net P&L", report.net.pnl())
                Text(if (ended) "Tracking ended. Showing the last available value." else report.decision,
                    fontWeight = FontWeight.Bold)
                val last = report.points.last()
                Text("As of ${strategyTime.format(last.time)} / ${last.price}", color = Muted, fontSize = 14.sp)
                if (!ended) {
                    val spacing = when (plan.period) {
                        PulsePeriod.Week -> "30 min"
                        PulsePeriod.Month -> "2 hours"
                        else -> "1 day"
                    }
                    Text("Decision samples: ${track.samples.size} / at least $spacing apart.", color = Muted, fontSize = 14.sp)
                    if (track.samples.size == 1) {
                        val next = track.samples.first().time.plus(plan.spacing)
                        Text(if (next > track.end) "No more scheduled prices in this window."
                            else "The chart starts with the next scheduled price, no earlier than ${strategyTime.format(next)}.",
                            color = Muted, fontSize = 14.sp)
                    }
                }
                if (report.gaps.isNotEmpty()) Text("Price gaps. Missed signals and scheduled buys were skipped.", color = Red)
                var details by remember { mutableStateOf(false) }
                CoachButton(if (details) "Hide risk & decisions" else "Risk & decisions", Mint, Modifier.fillMaxWidth()) {
                    details = !details
                }
                if (details) SpotJournal(plan, report)
            }
        }
        TextButton(onClick = { inspect(plan) }, modifier = Modifier.fillMaxWidth()) { Text("Inspect rules & historical replay") }
    }
}

@Composable
private fun SpotJournal(plan: PracticeStrategy, report: StrategyPerformance) {
    val run = report.run
    PerpFact("Realised P&L", report.realized.pnl())
    PerpFact("Open P&L", (report.net - report.realized).pnl())
    PerpFact("Worst drawdown", run.drawdown)
    PerpFact("Fees", run.fees)
    PerpFact("Closed trades", run.exits.size.toString())
    PerpFact("Win rate on exits", winLabel(report.wins, run.exits.size))
    Text(plan.explanation)
    Text("Dip and trend signals fill on the next scheduled sample. Refreshing spot prices cannot trigger a trade.",
        color = Muted, fontSize = 14.sp)
    val events = (run.entries + run.exits + report.gaps).distinct().sortedDescending()
    if (events.isEmpty()) Text("No fills yet.", fontWeight = FontWeight.Bold)
    var limit by remember { mutableIntStateOf(6) }
    for (i in events.take(limit)) {
        val point = report.points[i]
        HorizontalDivider()
        Text(strategyTime.format(point.time), fontFamily = FontFamily.Monospace, fontSize = 13.sp, color = Muted)
        if (i in report.gaps) Text("Price gap. Missed signals skipped.")
        if (i in run.entries || i in run.exits) {
            val label = when {
                plan.rule == PilotRule.Split -> "Scheduled buy"
                i in run.entries -> "Paper buy"
                else -> "Paper exit"
            }
            PerpFact(label, point.price)
            if (plan.rule != PilotRule.Split) Text("Previous signal price: ${report.points[i - 1].price}",
                fontSize = 14.sp, color = Muted)
        }
    }
    if (events.size > limit) TextButton(onClick = { limit += 6 }) { Text("Show earlier decisions") }
}

@Composable
private fun PilotSummary(files: DeskStorage, revision: Int, open: () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var run by remember { mutableStateOf<PilotRun?>(null) }
    var failed by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    LaunchedEffect(files, revision, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            try {
                val raw = files.read(pilotKey)
                run = raw?.takeUnless { it == JsonNull.toString() }?.let { PilotRun.decode(perpDocument(it)) }
                failed = false
            } catch (_: Exception) { ensureActive(); failed = true }
            loading = false
        }
    }
    PerpCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title("Swappy Autopilot", 21, Modifier.weight(1f))
            Text("PERPS", Modifier.sticker(Pink, 14, 1).padding(horizontal = 10.dp, vertical = 3.dp),
                fontWeight = FontWeight.Bold, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
        }
        val pilot = run
        when {
            loading -> Busy("Checking the paper run...")
            failed -> Text("Cannot verify this run. Check storage and reopen Autopilot.", color = Red)
            pilot != null -> {
                PerpIconProvider {
                    PerpCoinLine(pilot.plan.coin) { Title("${pilot.plan.coin} / ${pilot.plan.rule.title} / ${pilot.status}", 16) }
                }
                PerpFact("Virtual budget", pilot.plan.budget.toBigDecimal().usd())
                PerpFact("Net at last check", pilot.lastNet?.usd() ?: "--")
                pilot.score?.let { PerpFact("Win rate on exits", winLabel(it.wins, it.closed)) }
                Text("Last check: ${strategyTime.format(Instant.ofEpochMilli(pilot.last))}", fontSize = 14.sp, color = Muted)
                Text(pilot.reason, fontWeight = FontWeight.Bold)
                var journal by remember { mutableStateOf(false) }
                TextButton(onClick = { journal = !journal }) { Text(if (journal) "Hide journal" else "Decision journal") }
                if (journal) PilotJournalEntries(pilot.book)
            }
        }
        Text("Separate paper budget. Swappy watches prices only with Autopilot open. Leaving pauses the run, not the clock.",
            fontSize = 14.sp, color = Muted)
        Action("Open Autopilot", Aqua, onClick = open)
    }
}
