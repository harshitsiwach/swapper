package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.math.BigDecimal
import java.time.Instant

@Composable
internal fun PerpTicket(coin: String, input: PerpInput, paper: Boolean, update: (PerpInput) -> Unit) {
    PerpCoinLine(coin) { Title("$coin order ticket", 19) }
    CoachChoices(listOf("Long / up", "Short / down"), input.side.ordinal) { update(input.copy(side = PerpSide.entries[it])) }
    OutlinedTextField(input.margin, { update(input.copy(margin = it.take(10).replace(',', '.'))) }, Modifier.fillMaxWidth(),
        label = { Text(if (paper) "Virtual margin / USDC" else "Margin / USDC") }, singleLine = true,
        trailingIcon = { Image(painterResource(R.drawable.tokenusdc), null, Modifier.size(26.dp)) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
    Title("Isolated leverage", 16)
    val choices = if (paper) perpLeverage else perpLeverage.take(3)
    CoachChoices(choices.map { "${it}x" }, choices.indexOf(input.leverage)) { update(input.copy(leverage = choices[it])) }
}

@Composable
internal fun PerpTerms(q: PerpQuote) {
    PerpFact("Size", "${q.size.wire()} ${q.row.coin}")
    PerpFact("Position value", q.notional.usd())
    PerpFact(if (q.closing) "Est. exit" else "Est. entry", q.price.price())
    PerpFact(if (q.buy) "Max buy" else "Min sell", "$${q.limit.wire()}")
    if (!q.closing) {
        PerpFact("Est. margin", q.margin.usd())
        PerpFact("Est. liquidation", q.position(q.time).liquidation.price())
    }
    PerpFact("Est. taker fee", q.fee.usd())
}

@Composable
private fun PositionRow(p: PaperPosition, mark: BigDecimal?) {
    PerpCoinLine(p.coin) { Title("${p.coin} ${p.side} / ${p.leverage}x isolated", 19) }
    PerpFact("Size", "${p.size.wire()} ${p.coin}")
    PerpFact("Entry", p.entry.price())
    PerpFact("Est. liquidation", p.liquidation.price())
    if (mark != null && p.near(mark)) Text("Near estimated liquidation", color = Red, fontWeight = FontWeight.Bold)
    PerpFact("Funding", p.funding.usd())
    PerpFact("Net P&L", mark?.let { (p.pnl(it) + p.funding - p.fees).usd() } ?: "--")
}

@Composable
private fun PerpJournal(book: VirtualBook) {
    PerpCard {
        Title("Decision journal", 20)
        PilotJournalEntries(book)
    }
}

@Composable
internal fun PilotJournalEntries(book: VirtualBook) {
    var all by remember { mutableStateOf(false) }
    if (book.log.isEmpty()) Text("Your first paper fill will appear here.")
    book.log.take(if (all) 80 else 5).forEach {
        HorizontalDivider()
        Text(strategyTime.format(Instant.ofEpochMilli(it.time)), color = Muted, fontSize = 13.sp, fontFamily = FontFamily.Monospace)
        Text(it.text)
    }
    if (book.log.size > 5) TextButton(onClick = { all = !all }) { Text(if (all) "Show recent" else "Show all ${book.log.size}") }
}

@Composable
internal fun PaperPanel(desk: PaperDesk, prices: PerpSnapshot?, coin: String, now: Long, choose: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val book = desk.book
    var input by remember { mutableStateOf(PerpInput()) }
    var reset by remember { mutableStateOf(false) }
    val position = prices?.let { book.held(it.row.coin) }
    PerpCard {
        Title("Paper account", 22)
        PerpFact("Free virtual cash", book.cash.usd())
        PerpFact("Equity", book.equity(prices?.markets.orEmpty(), now)?.usd() ?: "--")
        Text("Virtual funds only. No login or wallet.", fontSize = 14.sp, color = Muted)
        if (desk.filling) Busy("Checking the next book...")
        else {
            if (position != null) PositionRow(position, prices.row.mark)
            else PerpTicket(coin, input, true) { input = it }
            val preview = prices?.let { s ->
                runCatching {
                    position?.close(s, now) ?: s.ticket(input, now).also {
                        perpCheck(it.margin + it.fee <= book.cash, "Not enough free paper cash for fees and margin.")
                    }
                }
            }
            val quote = preview?.getOrNull()
            if (quote != null && !quote.closing) PerpTerms(quote)
            preview?.exceptionOrNull()?.let { Text(it.perpMessage(), color = Red) }
            Action(if (position != null) "Review paper close" else "Review paper ${input.side.name.lowercase()}",
                Aqua, enabled = quote != null) {
                focus.clearFocus()
                desk.review(quote)
            }
        }
        book.log.firstOrNull()?.let { Text(it.text, fontWeight = FontWeight.Medium) }
    }
    PerpCard {
        Title("Positions (${book.positions.size})", 20)
        if (book.positions.isEmpty()) Text("No open positions. Go long for a rise or short for a fall.")
        book.positions.forEach { p ->
            if (p == position) {
                PerpCoinLine(p.coin) { Text("${p.coin} selected. Review the close in the paper account.") }
            } else {
                PositionRow(p, prices?.markets?.get(p.coin)?.mark)
                CoachButton("View ${p.coin}", Mint, Modifier.fillMaxWidth()) { choose(p.coin) }
            }
        }
        Text("4.5 bps per fill. Funding and liquidation use observed prices only; gaps are not filled in.", fontSize = 14.sp)
        TextButton(enabled = !desk.filling, onClick = { reset = true }) { Text("Reset paper account", color = Red) }
    }
    PerpJournal(book)
    desk.review?.let { q ->
        PerpModal("Review paper ${if (q.closing) "close" else q.side.name.lowercase()}", { desk.review(null) }) {
            PerpCoinLine(q.row.coin) { Title("${q.row.coin} / ${q.side} / ${q.leverage}x isolated", 19) }
            PerpTerms(q)
            Text("Virtual funds only. The next book must fill the entire size within your limit.")
            val enabled = prices != null && now < q.expires
            Action(if (enabled) "Confirm paper fill" else "Price expired", Aqua, enabled) {
                scope.launch { runCatching { desk.confirm(q) } }
            }
        }
    }
    if (reset) PerpModal("Reset paper account?", { reset = false }) {
        Text("Replace paper positions and history with $10,000 in virtual cash. Autopilot and your wallet are separate.")
        Action("Reset virtual cash", Pink) {
            reset = false
            scope.launch { runCatching { desk.reset() } }
        }
    }
}

@Composable
private fun PilotNumbers(label: String, choices: List<Int>, value: Int, suffix: String = "", update: (Int) -> Unit) {
    Title(label, 16)
    CoachChoices(choices.map { if (it == 0) "Off" else "$it$suffix" }, choices.indexOf(value)) { update(choices[it]) }
}

@Composable
private fun PlanEditor(desk: PaperDesk, plan: PilotPlan, prices: PerpSnapshot?, update: (PilotPlan) -> Unit) {
    var prompt by remember { mutableStateOf(pilotExample) }
    var opened by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val focus = LocalFocusManager.current
    val copies by produceState<List<PracticeStrategy>?>(emptyList(), desk) {
        value = try { desk.savedRules() } catch (_: Exception) { ensureActive(); null }
    }
    fun preview(text: String) {
        val proposal = runCatching { PilotPlan.propose(text) }.getOrNull()
        val symbol = prices?.markets?.keys?.singleOrNull { it.equals(proposal?.coin, ignoreCase = true) }
        if (proposal == null) error = "Follow the example or paste only a SWAPPY1 code. Use $100, $500 or $1,000."
        else if (symbol == null) error = "No active ${proposal.coin} perpetual. Choose another contract."
        else {
            focus.clearFocus()
            error = null
            update(proposal.copy(coin = symbol))
            opened = false
        }
    }
    PerpCoinLine(plan.coin) { Title("${plan.coin} paper run", 22) }
    if (copies == null) Text("Cannot verify My copies. Check Strategy Market.", color = Red)
    else if (!copies.isNullOrEmpty()) {
        var menu by remember { mutableStateOf(false) }
        Box {
            CoachButton("Use a saved rule", Gold, Modifier.fillMaxWidth(), enabled = prices != null) { menu = true }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                copies.orEmpty().forEach { copy ->
                    DropdownMenuItem(text = { Text(copy.code.removePrefix("SWAPPY1:")) }, enabled = prices != null, onClick = {
                        menu = false
                        preview(copy.code)
                    })
                }
            }
        }
        Text("Only fills in settings. Starts at 1x with a 10% loss limit and no profit target.", color = Muted, fontSize = 14.sp)
    }
    CoachButton(if (opened) "Hide request" else "Use words or a strategy code", Mint, Modifier.fillMaxWidth()) {
        opened = !opened
    }
    if (opened) {
        OutlinedTextField(prompt, { prompt = it.take(181); error = null }, Modifier.fillMaxWidth(),
            label = { Text("Plan or SWAPPY1 code") }, maxLines = 6)
        CoachButton("Preview rules", Gold, Modifier.fillMaxWidth(), enabled = prices != null) { preview(prompt) }
    }
    error?.let { Text(it, color = Red) }
    CoachChoices(listOf("Dip", "Trend", "4 buys"), plan.rule.ordinal) { update(plan.copy(rule = PilotRule.entries[it])) }
    when (plan.rule) {
        PilotRule.Dip -> PilotNumbers("Drop from high", pilotDrops, plan.drop, "%") { update(plan.copy(drop = it)) }
        PilotRule.Trend -> {
            val trend = plan.trend
            PilotNumbers("Fast samples", TrendRule.fastOptions, trend.fast) { update(plan.copy(trend = trend.copy(fast = it))) }
            PilotNumbers("Slow samples", TrendRule.slowOptions, trend.slow) { update(plan.copy(trend = trend.copy(slow = it))) }
            PilotNumbers("Cash per entry", TrendRule.allocations, trend.allocation, "%") { update(plan.copy(trend = trend.copy(allocation = it))) }
        }
        PilotRule.Split -> Unit
    }
    Text(plan.description)
    PilotNumbers("Virtual budget / USD", LabQuery.sizes, plan.budget) { update(plan.copy(budget = it)) }
    PilotNumbers("Long leverage", listOf(1, 2, 3), plan.leverage, "x") { update(plan.copy(leverage = it)) }
    PilotNumbers("Stop at loss", pilotLosses, plan.loss, "%") { update(plan.copy(loss = it)) }
    PilotNumbers("Take profit", pilotTargets, plan.target, "%") { update(plan.copy(target = it)) }
    Title("Run length", 16)
    CoachChoices(PulsePeriod.entries.map { it.label }, plan.period.ordinal) { update(plan.copy(period = PulsePeriod.entries[it])) }
}

@Composable
private fun Replay(plan: PilotPlan, prices: PerpSnapshot?, feed: PerpFeed) {
    var report by remember { mutableStateOf<PilotReport?>(null) }
    var loading by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    if (loading) Busy("Replaying closed candles...")
    else CoachButton("Replay ${plan.period.label} history", Gold, Modifier.fillMaxWidth(), enabled = prices != null) {
        val row = prices?.row ?: return@CoachButton
        loading = true
        problem = null
        report = null
        scope.launch {
            try {
                val end = System.currentTimeMillis()
                val count = (plan.duration / plan.interval.step).toInt() + 2
                val bars = feed.candles(PerpNet.Mainnet, row.coin, plan.interval, count, end)
                report = withContext(Dispatchers.Default) { plan.replay(row, bars, end) }
            } catch (e: Exception) {
                ensureActive()
                problem = if (e is PerpError) e.message else "No usable history. Try another period."
            } finally { loading = false }
        }
    }
    problem?.let { Text(it, color = Red) }
    report?.let {
        val start = plan.budget.toBigDecimal()
        PerpFact("Virtual balance", it.end.usd())
        PerpFact("Net return", (it.end - start).ratio(start))
        PerpFact("Worst drawdown", it.drawdown)
        PerpFact("Entries", it.entries.toString())
        Text(it.reason, fontWeight = FontWeight.Bold)
    }
    Text("${plan.interval.label} closes, 0.05% adverse fills and 0.045% fees. No historical funding. Not a forecast.",
        fontSize = 14.sp, color = Muted)
}

private enum class RunCommand(val label: String) { Start("Start paper Autopilot"), Resume("Resume paper run"), Stop("End paper run"), Clear("Clear paper run") }

@Composable
internal fun PilotPanel(desk: PaperDesk, prices: PerpSnapshot?, coin: String, now: Long, feed: PerpFeed, choose: (String) -> Unit) {
    var form by remember { mutableStateOf(PilotPlan(coin)) }
    var command by remember { mutableStateOf<RunCommand?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var changing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val pilot = desk.pilot
    val plan = pilot?.plan ?: form.copy(coin = coin)
    fun change(update: (PilotRun?) -> PilotRun?) {
        if (changing) return
        changing = true
        problem = null
        scope.launch {
            try { desk.changePilot(update) }
            catch (e: Exception) { ensureActive(); problem = e.perpMessage() }
            finally { changing = false }
        }
    }
    PerpCard {
        if (pilot == null) {
            PlanEditor(desk, plan, prices) { form = it; choose(it.coin) }
            key(plan) { Replay(plan, prices, feed) }
            Action("Review paper run", Aqua, !changing && prices != null) { command = RunCommand.Start }
        } else {
            Title("${plan.rule} / ${pilot.status}", 22)
            PerpCoinLine(plan.coin, Alignment.Top) { Text(plan.terms) }
            Text(pilot.reason, Modifier.fillMaxWidth().sticker(Mint, 14, 2).padding(12.dp), fontWeight = FontWeight.Bold)
            val value = pilot.book.equity(prices?.markets.orEmpty(), now)
            PerpFact("Virtual equity", value?.usd() ?: "--")
            PerpFact("Net result", value?.let { (it - plan.budget.toBigDecimal()).usd() } ?: "--")
            pilot.score?.let {
                PerpFact("Net at last check", pilot.lastNet?.usd() ?: "--")
                PerpFact("Win rate on exits", winLabel(it.wins, it.closed))
            }
            PerpFact("Observations", pilot.count.toString())
            pilot.book.positions.singleOrNull()?.let { PositionRow(it, prices?.row?.mark) }
            when (pilot.status) {
                PilotStatus.Watching -> Action("Pause Autopilot", Pink, !changing) { change { it?.pause(System.currentTimeMillis()) } }
                PilotStatus.Paused -> Action("Review resume", Aqua, !changing && prices != null) { command = RunCommand.Resume }
                PilotStatus.Finished -> Unit
            }
            if (pilot.status != PilotStatus.Finished) {
                CoachButton("End paper run", Gold, Modifier.fillMaxWidth(), enabled = !changing && prices != null) { command = RunCommand.Stop }
            }
            if (pilot.status != PilotStatus.Watching) TextButton(enabled = !changing, onClick = { command = RunCommand.Clear }) { Text("Clear paper run", color = Red) }
        }
        problem?.let { Text(it, color = Red) }
        Text("Keep this screen open. Leaving pauses the run. Entries and exits wait for the next observed price. Stops can overshoot.",
            color = Muted, fontSize = 14.sp)
    }
    if (pilot != null) PerpJournal(pilot.book)
    command?.let { cmd ->
        PerpModal(cmd.label, { command = null }) {
            PerpCoinLine(plan.coin, Alignment.Top) { Text(plan.terms) }
            Text(when (cmd) {
                RunCommand.Clear -> "Discard this virtual run, including its positions and journal?"
                RunCommand.Resume -> "Check stops on the first fresh price. Missed signals will not run."
                RunCommand.Stop -> "Close any simulated position against the current book and finish."
                RunCommand.Start -> "This is a separate virtual budget. No wallet, deposits or real orders."
            })
            Action(cmd.label, if (cmd == RunCommand.Clear) Pink else Aqua, !changing && (cmd == RunCommand.Clear || prices != null)) {
                command = null
                change { current ->
                    val t = System.currentTimeMillis()
                    when (cmd) {
                        RunCommand.Clear -> { require(current?.status != PilotStatus.Watching); null }
                        RunCommand.Start -> { require(current == null); PilotRun.start(plan, requireNotNull(prices), t) }
                        RunCommand.Resume -> requireNotNull(current).resume(requireNotNull(prices), t)
                        RunCommand.Stop -> requireNotNull(current).stop(requireNotNull(prices), t)
                    }
                }
            }
        }
    }
}
