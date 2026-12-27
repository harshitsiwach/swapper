package com.swapper.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.math.BigInteger
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val labDate = DateTimeFormatter.ofPattern("MMM d, yyyy").withZone(ZoneId.systemDefault())
private val labTime = DateTimeFormatter.ofPattern("HH:mm:ss").withZone(ZoneId.systemDefault())

@Composable
internal fun StrategyLabPanel(initial: LabQuery, preview: ((PracticeStrategy) -> Unit)? = null, close: () -> Unit) {
    var query by remember { mutableStateOf(initial) }
    var retry by remember { mutableIntStateOf(0) }
    var moving by remember { mutableStateOf(initial.moving) }
    var rule by remember { mutableStateOf(TrendRule()) }
    var report by remember(query, retry) { mutableStateOf<Backtest?>(null) }
    var prices by remember(query.paper, retry) { mutableStateOf<Map<Asset, MarketPoint>>(emptyMap()) }
    var loading by remember(query, retry) { mutableStateOf(true) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(query, retry, lifecycle) {
        val request = query
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            loading = true
            prices = emptyMap()
            do {
                try {
                    if (request.paper) {
                        val snapshot = MarketRates.fetch()
                        val now = Instant.now()
                        ensureActive()
                        prices = PulseQuery.supported.mapNotNull { asset -> snapshot.point(asset, now)?.let { asset to it } }.toMap()
                    } else {
                        val points = PriceHistory.series(request.asset, request.period).points
                        report = withContext(Dispatchers.Default) { Backtest.run(request, points, Instant.now()) }
                    }
                } catch (_: Exception) {
                    ensureActive()
                    prices = emptyMap()
                    report = null
                }
                loading = false
                if (request.paper) delay(45_000)
            } while (request.paper)
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = close) { Icon(Icons.Default.Close, "Close Strategy Lab") }
        Title("Strategy Lab", 24, Modifier.weight(1f))
        IconButton(onClick = { retry++ }, enabled = !loading) { Icon(Icons.Default.Refresh, "Refresh prices") }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Image(painterResource(R.drawable.swappythink), null, Modifier.width(72.dp).aspectRatio(1.2f))
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text("SIMULATION ONLY", Modifier.sticker(Pink, 12, 1).padding(horizontal = 10.dp, vertical = 3.dp),
                fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 12.sp)
            Title(if (query.paper) "Virtual portfolio" else if (moving) "Moving average" else "One buy or four?", 22)
            Text("No wallet, quotes or real funds", fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
    CoachChoices(listOf("Backtest", "SMA", "Paper trade"), if (query.paper) 2 else if (moving) 1 else 0) {
        query = query.copy(paper = it == 2)
        moving = it == 1
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        CoachMarketPicker(query.asset) { query = query.copy(asset = it) }
        if (query.paper) {
            Spacer(Modifier.weight(1f))
            prices[query.asset]?.let { Text(it.price, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold) }
        } else CoachChoices(LabQuery.periods.map { it.label }, LabQuery.periods.indexOf(query.period)) {
            query = query.copy(period = LabQuery.periods[it])
        }
    }
    CoachChoices(listOf("$100", "$500", "$1,000"), LabQuery.sizes.indexOf(query.dollars)) {
        query = query.copy(dollars = LabQuery.sizes[it])
    }
    if (moving) RuleEditor(rule) { rule = it }
    if (!query.paper && preview != null) {
        CoachButton("Review in Strategy Market", Gold, Modifier.fillMaxWidth()) {
            preview(PracticeStrategy(query.asset, query.period, query.dollars,
                if (moving) PilotRule.Trend else PilotRule.Split, trend = rule))
        }
    }
    if (loading) Busy(if (query.paper) "Checking Coinbase prices..." else "Replaying price history...")
    else if (if (query.paper) prices[query.asset] == null else report == null) {
        Text("Not enough recent Coinbase data. Try another market or refresh.", color = Red)
        Action("Retry prices", Pink) { retry++ }
    }
    if (query.paper) {
        PaperDesk(query, if (loading) emptyMap() else prices, choose = { query = query.copy(asset = it) }, refresh = { retry++ })
    } else if (!loading) report?.let { result ->
        val other = remember(result, moving, rule) { if (moving) result.trend(rule) else result.split }
        if (other == null) {
            Text("Too few samples. Choose a shorter slow average or a different window.")
            return@let
        }
        val label = if (moving) "SMA ${rule.fast}/${rule.slow}" else "Four buys"
        Column(Modifier.fillMaxWidth().sticker(CardFill, 22, 4).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                Score("Buy once", result.once, result.start, Gold, Modifier.weight(1f))
                Score(label, other, result.start, Aqua, Modifier.weight(1f))
            }
            EquityChart(result.points, result.start, result.once, other, !moving)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(labDate.format(result.points.first().time), fontSize = 12.sp, color = Muted)
                Text(labDate.format(result.points.last().time), fontSize = 12.sp, color = Muted)
            }
            RiskRow("Risk & cost", "Once", label)
            RiskRow("Worst dip", result.once.drawdown, other.drawdown)
            RiskRow("Time invested", result.once.exposure, other.exposure)
            RiskRow("Fees", result.once.fees, other.fees)
            if (moving) Text("${other.entries.size} buys, ${other.exits.size} sales over ${result.points.size} samples",
                fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
        Text(if (moving) result.trendLesson(other) else result.lesson,
            Modifier.fillMaxWidth().sticker(Mint).padding(14.dp), fontWeight = FontWeight.Bold)
        Text(if (moving) "No borrowing or shorting. Includes idle cash and $0.50 per trade. No slippage. Open positions are valued without a final sale."
            else "Both start with $${query.dollars}. Buy once at the start, or split the budget equally across four dates. " +
            "Dots mark the four buys. Includes unspent cash and $0.50 per buy. No exit costs or slippage.")
        Text("Coinbase USD samples, not a forecast or a Rift quote. Try asking: \"Backtest SMA on ETH this week\".",
            fontSize = 14.sp, color = Muted)
    }
}

@Composable
internal fun CoachMarketPicker(selected: Asset, excluding: Asset? = null, choose: (Asset) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.sticker(CardFill, 16, 2).clickable(role = Role.Button) { expanded = true }
            .heightIn(min = 50.dp).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Image(painterResource(selected.icon), null, Modifier.size(26.dp))
            Title(selected.ticker, 17)
            Icon(Icons.Default.ArrowDropDown, if (excluding == null) "Change market" else "Compare against")
        }
        DropdownMenu(expanded, onDismissRequest = { expanded = false }) {
            PulseQuery.supported.filterNot { it == excluding }.forEach { asset ->
                DropdownMenuItem(text = { Title(asset.ticker, 17) }, onClick = {
                    expanded = false
                    choose(asset)
                })
            }
        }
    }
}

@Composable
internal fun RuleEditor(rule: TrendRule, update: (TrendRule) -> Unit) {
    Column(Modifier.fillMaxWidth().sticker(Mint, 18, 3).padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        RulePicker("Fast samples", TrendRule.fastOptions, rule.fast) { update(rule.copy(fast = it)) }
        RulePicker("Slow samples", TrendRule.slowOptions, rule.slow) { update(rule.copy(slow = it)) }
        RulePicker("Cash per entry", TrendRule.allocations, rule.allocation, "%") { update(rule.copy(allocation = it)) }
        Text("Buy when the fast average is above the slow one. Sell at or below it. Fill at the next sample. Averages count samples, not days.",
            fontSize = 14.sp, lineHeight = 18.sp)
    }
}

@Composable
private fun RulePicker(label: String, options: List<Int>, selected: Int, suffix: String = "", set: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Title(label, 15, Modifier.weight(1f))
        Box(Modifier.weight(1.65f)) {
            CoachChoices(options.map { "$it$suffix" }, options.indexOf(selected)) { set(options[it]) }
        }
    }
}

@Composable
internal fun RiskRow(name: String, once: String, other: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Title(name, 14, Modifier.weight(1.4f))
        Text(once, Modifier.weight(1f), fontFamily = FontFamily.Monospace, fontSize = 13.sp)
        Text(other, Modifier.weight(1f), fontFamily = FontFamily.Monospace, fontSize = 13.sp)
    }
}

@Composable
internal fun Score(name: String, run: LabRun, start: BigInteger, fill: Color, modifier: Modifier) {
    Column(modifier.sticker(fill, 14, 2).padding(vertical = 9.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Title(name, 16)
        Text(labMoney(run.end), fontSize = 17.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
        Text(labChange(run.end, start), fontSize = 14.sp, fontFamily = FontFamily.Monospace)
    }
}

@Composable
internal fun EquityChart(points: List<MarketPoint>, start: BigInteger, once: LabRun, other: LabRun, showBuys: Boolean) {
    val palette = SwapperPalette
    Canvas(Modifier.fillMaxWidth().height(122.dp)) {
        val values = once.curve + other.curve + start
        val high = values.max()
        val range = maxOf(BigInteger.ONE, high - values.min()).toDouble()
        val first = points.first().time.toEpochMilli()
        val span = points.last().time.toEpochMilli() - first
        val gap = 6.dp.toPx()
        fun point(index: Int, value: BigInteger): Offset {
            val x = (points[index].time.toEpochMilli() - first).toFloat() / span
            val y = ((high - value).toDouble() / range).toFloat()
            return Offset(gap + x * (size.width - 2 * gap), gap + y * (size.height - 2 * gap))
        }
        drawLine(palette.muted, point(0, start), point(points.lastIndex, start),
            strokeWidth = 1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 5.dp.toPx())))
        for ((run, fill) in listOf(once to BrandGold, other to Color(0xff63e8d1))) {
            val path = Path()
            run.curve.forEachIndexed { i, value ->
                val p = point(i, value)
                if (i == 0) path.moveTo(p.x, p.y) else path.lineTo(p.x, p.y)
            }
            drawPath(path, palette.ink, style = Stroke(4.5.dp.toPx(), join = StrokeJoin.Round))
            drawPath(path, fill, style = Stroke(2.2.dp.toPx(), join = StrokeJoin.Round))
            if (showBuys && run.entries.size > 1) run.entries.forEach { i ->
                val p = point(i, run.curve[i])
                drawCircle(palette.ink, 6.dp.toPx(), p)
                drawCircle(fill, 4.dp.toPx(), p)
            }
        }
    }
}

@Composable
private fun PaperDesk(query: LabQuery, prices: Map<Asset, MarketPoint>, choose: (Asset) -> Unit, refresh: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(PaperBook.KEY, 0) }
    var stored by remember { mutableStateOf(prefs.all[PaperBook.KEY]) }
    val current = remember(stored) { PaperBook.restore(stored) }
    var pending by remember { mutableStateOf<PaperFill?>(null) }
    var showAll by remember { mutableStateOf(false) }
    var reset by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    val now by produceState(Instant.now(), prices) {
        while (true) { value = Instant.now(); delay(5_000) }
    }
    if (current == null) Text("Couldn't read this paper portfolio. Reset it to start again.", color = Red)
    else {
        Column(Modifier.fillMaxWidth().sticker(Mint, 22, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("PAPER VALUE", fontSize = 13.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
            val total = current.value(prices, now)
            if (total != null) {
                Title(labMoney(total), 32)
                Text("${labChange(total, PaperBook.start)} since start", fontFamily = FontFamily.Monospace, fontSize = 15.sp)
            } else Text("Total unavailable until prices refresh.")
            HorizontalDivider()
            Title("Cash: ${labMoney(current.cash)}", 17)
            if (current.positions.isEmpty()) Text("No coins yet. Choose a market and budget to practise.")
            current.positions.forEach { (asset, amount) ->
                Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { choose(asset) }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Image(painterResource(asset.icon), null, Modifier.size(25.dp))
                    Title(asset.ticker, 16, Modifier.weight(1f))
                    Text(amount.stripTrailingZeros().toPlainString(), fontSize = 14.sp, fontFamily = FontFamily.Monospace)
                }
            }
        }
        prices[query.asset]?.let { point ->
            val buy = PaperFill(query.asset, query.dollars, point)
            Text("Coinbase as of ${labTime.format(point.time)}", fontSize = 13.sp)
            if (buy.fresh(now)) {
                val affordable = current.cash >= (query.dollars * 100L).toBigInteger()
                Action("Paper buy ${query.asset.ticker}", enabled = affordable) { pending = buy }
                if (!affordable) Text("Not enough virtual cash. Choose a smaller amount or sell a holding.")
                if (query.asset in current.positions) Action("Paper sell all ${query.asset.ticker}", Pink) {
                    pending = buy.copy(dollars = null)
                }
            } else Action("Refresh paper prices", onClick = refresh)
        }
        message?.let { Text(it, fontWeight = FontWeight.Bold) }
        if (current.fills.isNotEmpty()) {
            Title("Performance history", 20)
            Text("Portfolio value after each trade and return since start. A missing price leaves a gap.", fontSize = 14.sp)
            current.fills.indices.reversed().take(if (showAll) current.fills.size else 5).forEach { index ->
                val fill = current.fills[index]
                val equity = current.equity[index]
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Title("${fill.label} @ ${fill.price.price}", 16)
                    Text(if (equity == null) "Value unavailable" else "${labMoney(equity)} / ${labChange(equity, PaperBook.start)}",
                        fontFamily = FontFamily.Monospace, fontSize = 15.sp)
                    Text("${labDate.format(fill.price.time)} ${labTime.format(fill.price.time)}", color = Muted, fontSize = 13.sp)
                }
            }
            if (current.fills.size > 5) TextButton(onClick = { showAll = !showAll }) {
                Text(if (showAll) "Show recent" else "Show all trades")
            }
        }
    }
    Text("Starts with $10,000 virtual cash. Trades use sampled Coinbase USD prices and a $0.50 fee per trade, without slippage. Saved only on this device.",
        color = Muted, fontSize = 14.sp)
    if (current?.fills?.isEmpty() != true) TextButton(onClick = { reset = true }) { Text("Reset paper portfolio") }
    pending?.let { fill ->
        AlertDialog(onDismissRequest = { pending = null }, title = { Title("Confirm paper trade", 22) },
            text = { Text("${fill.label} at ${fill.price.price} per coin. Includes a $0.50 fee. Virtual funds only.") },
            confirmButton = {
                TextButton(onClick = {
                    val updated = current?.trade(fill, Instant.now(), prices)
                    if (updated == null) message = "Not recorded. Refresh the price and check your virtual funds."
                    else if (prefs.all[PaperBook.KEY] != stored) message = "The saved portfolio changed. Reopen Paper trade before recording a trade."
                    else {
                        val encoded = updated.encode()
                        prefs.edit { putString(PaperBook.KEY, encoded) }
                        stored = encoded
                        message = "Paper trade recorded. No real funds moved."
                    }
                    pending = null
                }) { Text("Record paper trade") }
            }, dismissButton = { TextButton(onClick = { pending = null }) { Text("Cancel") } })
    }
    if (reset) AlertDialog(onDismissRequest = { reset = false }, title = { Title("Reset virtual funds?", 22) },
        text = { Text("Erase all simulated trades and restart with $10,000?") },
        confirmButton = {
            TextButton(onClick = {
                prefs.edit { remove(PaperBook.KEY) }
                stored = null
                message = null
                reset = false
            }) { Text("Reset virtual funds") }
        }, dismissButton = { TextButton(onClick = { reset = false }) { Text("Cancel") } })
}
