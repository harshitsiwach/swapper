package com.swapper.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.*
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.roundToInt

private val clock = DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault())
private val stamp = DateTimeFormatter.ofPattern("MMM d, HH:mm").withZone(ZoneId.systemDefault())

@Composable
internal fun CoachChoices(labels: List<String>, selected: Int, choose: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth().sticker(Color.White, 25, 2).padding(3.dp)) {
        labels.forEachIndexed { index, label ->
            Box(Modifier.weight(1f).background(if (selected == index) Ink else Color.Transparent, CircleShape)
                .selectable(selected == index, role = Role.RadioButton) { choose(index) }
                .heightIn(min = 46.dp).padding(horizontal = 4.dp), contentAlignment = Alignment.Center) {
                Text(label, fontFamily = Display, fontWeight = FontWeight.Bold, fontSize = 15.sp,
                    color = if (selected == index) Gold else Ink)
            }
        }
    }
}

private suspend fun <T> available(block: suspend () -> T): T? = try {
    block()
} catch (_: Exception) {
    currentCoroutineContext().ensureActive()
    null
}

private data class PulseSnapshot(val rows: List<PulseReading>, val checked: Instant?)

private suspend fun loadPulse(assets: List<Asset>, period: PulsePeriod): PulseSnapshot = coroutineScope {
    val reference = async { available { MarketRates.fetch() } }
    val series = assets.map { asset -> async { asset to available { PriceHistory.series(asset, period) } } }.awaitAll()
    val rates = reference.await()
    val now = Instant.now()
    val rows = series.mapNotNull { (asset, points) ->
        val current = rates?.point(asset, now) ?: return@mapNotNull null
        PulseReading.create(asset, points.orEmpty(), current, period, now)
    }
    PulseSnapshot(rows, rates?.checked)
}

@Composable
internal fun MarketPulsePanel(initial: PulseQuery, engine: String, rememberQuery: (PulseQuery) -> Unit,
                              alert: (Asset) -> Unit, followUp: (String) -> Unit, close: () -> Unit) {
    var query by remember { mutableStateOf(initial) }
    var retry by remember { mutableIntStateOf(0) }
    var data by remember(query.assets, query.period, retry) { mutableStateOf<PulseSnapshot?>(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val overview = query.assets.size > 2
    LaunchedEffect(query) { rememberQuery(query) }
    LaunchedEffect(query.assets, query.period, retry, lifecycle) {
        val request = query
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            data = null
            while (true) {
                val result = loadPulse(request.assets, request.period)
                ensureActive()
                data = result
                delay(60_000)
            }
        }
    }

    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = close) { Icon(Icons.Default.Close, "Close market pulse") }
        Title(query.title, 23, Modifier.weight(1f))
        IconButton(onClick = { retry++ }, enabled = data != null) { Icon(Icons.Default.Refresh, "Refresh prices") }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (overview) {
            TextButton(onClick = { alert(Asset.Bitcoin) }) {
                Icon(Icons.Default.Notifications, null, Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Title("Price alerts", 16)
            }
        } else TextButton(onClick = { query = PulseQuery(period = query.period) }) { Title("All markets", 16) }
        Spacer(Modifier.weight(1f))
        Box(Modifier.width(124.dp)) {
            val intervals = listOf(PulsePeriod.Day, PulsePeriod.Week)
            CoachChoices(intervals.map { it.label }, intervals.indexOf(query.period)) {
                query = query.copy(period = intervals[it])
            }
        }
    }
    val result = data
    if (result == null) {
        Busy("Checking Coinbase prices...")
        query.assets.forEach { asset ->
            Row(Modifier.fillMaxWidth().sticker(Color.White, 16, 2).padding(15.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Image(painterResource(asset.icon), null, Modifier.size(32.dp))
                Title(asset.ticker, 17, Modifier.weight(1f))
                Box(Modifier.size(84.dp, 16.dp).background(Muted.copy(alpha = 0.2f), CircleShape))
            }
        }
    } else {
        val readings = result.rows
        Row(Modifier.fillMaxWidth().sticker(Mint, 21, 4).padding(13.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(if (readings.isEmpty()) R.drawable.swappyhelp else R.drawable.swappyhello),
                null, Modifier.width(70.dp).aspectRatio(1.2f))
            Column(Modifier.weight(1f)) {
                Text(engine, color = Muted, fontSize = 13.sp)
                Text(PulseReading.summary(query, readings), fontWeight = FontWeight.Bold, fontSize = 16.sp, lineHeight = 21.sp)
            }
        }
        if (overview) {
            Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4)) {
                query.assets.forEachIndexed { index, asset ->
                    if (index > 0) HorizontalDivider(Modifier.padding(horizontal = 14.dp))
                    Box(Modifier.fillMaxWidth().clickable(role = Role.Button) { query = query.copy(assets = listOf(asset)) }
                        .padding(horizontal = 14.dp, vertical = 9.dp)) {
                        PulseRow(asset, readings.firstOrNull { it.asset == asset }, query)
                    }
                }
            }
        } else {
            CoachChoices(PulseLens.entries.map { it.label }, query.lens.ordinal) { query = query.copy(lens = PulseLens.entries[it]) }
            query.assets.forEach { asset ->
                val row = readings.firstOrNull { it.asset == asset }
                Column(Modifier.fillMaxWidth().sticker(Color.White, 20, 3).padding(15.dp),
                    verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    PulseRow(asset, row, query)
                    if (row != null) {
                        if (query.single != null) PulseChart(row, Modifier.fillMaxWidth().height(110.dp), detailed = true)
                        Row(horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                            Text("Low ${row.low.price}", fontSize = 13.sp, color = Muted)
                            Text("High ${row.high.price}", fontSize = 13.sp, color = Muted)
                        }
                    }
                }
            }
            Text(query.lens.explanation, fontSize = 15.sp, lineHeight = 20.sp)
        }
        if (readings.size != query.assets.size) Action("Retry missing prices", Pink) { retry++ }
        result.checked?.let { Text("Coinbase · ${clock.format(it)} · Sampled USD prices, not a swap quote.",
            color = Muted, fontSize = 14.sp, lineHeight = 18.sp) }
    }
    query.single?.let { asset ->
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CoachButton("Price alert", Pink, Modifier.weight(1f)) { alert(asset) }
            CoachButton("Swap example", Color.White, Modifier.weight(1f)) { followUp(query.example.orEmpty()) }
        }
    }
    if (!overview) Action("Ask a follow-up") { followUp("") }
}

@Composable
private fun PulseRow(asset: Asset, row: PulseReading?, query: PulseQuery) {
    val overview = query.assets.size > 2
    Row(Modifier.fillMaxWidth().heightIn(min = 46.dp), horizontalArrangement = Arrangement.spacedBy(9.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(asset.icon), null, Modifier.size(33.dp))
        Title(asset.ticker, 18)
        if (query.single == null && row != null) PulseChart(row, Modifier.weight(1f).height(35.dp))
        else Spacer(Modifier.weight(1f))
        if (row != null) {
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(row.last.price, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 14.sp)
                val label = row.value(if (overview) PulseLens.Move else query.lens)
                val color = when { label.startsWith('-') -> Pink; label.startsWith('+') -> Lime; else -> Paper }
                Text(label, Modifier.sticker(color, 16, 0).padding(horizontal = 9.dp, vertical = 3.dp),
                    fontFamily = FontFamily.Monospace, fontSize = 12.sp, lineHeight = 15.sp, fontWeight = FontWeight.Bold)
            }
        } else Text("Unavailable", color = Muted, fontSize = 14.sp)
        if (overview) Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp))
    }
}

@Composable
private fun PulseChart(row: PulseReading, modifier: Modifier, detailed: Boolean = false) {
    // Only plot coordinates are floats. Every value label is an actual sample.
    val positions = remember(row) {
        val span = row.last.time.epochSecond - row.first.time.epochSecond
        val height = row.high.value - row.low.value
        row.points.map { point ->
            val x = (point.time.epochSecond - row.first.time.epochSecond).toFloat() / span
            val y = if (height.signum() == 0) 0.5f else
                (row.high.value - point.value).divide(height, 7, RoundingMode.HALF_UP).toFloat()
            Offset(x, y)
        }
    }
    var selected by remember(row) { mutableStateOf<Int?>(null) }
    val marker = selected ?: positions.lastIndex
    val padding = if (detailed) 7.dp else 2.dp
    fun inspect(x: Float, width: Int, inset: Float) {
        // Use the plotted time axis, including its inset and any gaps between samples.
        val fraction = (x - inset) / (width - 2 * inset).coerceAtLeast(1f)
        selected = positions.indices.minBy { abs(positions[it].x - fraction) }
    }
    fun moveTo(index: Int): Boolean {
        if (index !in positions.indices || index == marker) return false
        selected = index
        return true
    }
    val touch = if (!detailed) Modifier else Modifier
        .semantics {
            val point = row.points[marker]
            contentDescription = "${row.asset.ticker} USD chart, ${row.first.price} to ${row.last.price}"
            stateDescription = "${stamp.format(point.time)}, ${point.price}"
            progressBarRangeInfo = ProgressBarRangeInfo(marker.toFloat(), 0f..positions.lastIndex.toFloat(), positions.size - 2)
            setProgress { it.isFinite() && moveTo(it.roundToInt()) }
        }
        .onKeyEvent {
            if (it.type != KeyEventType.KeyDown) return@onKeyEvent false
            when (it.key) {
                Key.DirectionLeft -> moveTo(marker - 1)
                Key.DirectionRight -> moveTo(marker + 1)
                else -> false
            }
        }
        .focusable()
        .pointerInput(row) {
            detectTapGestures { point -> inspect(point.x, size.width, padding.toPx()) }
        }.pointerInput(row) {
            detectHorizontalDragGestures { change, _ -> inspect(change.position.x, size.width, padding.toPx()) }
        }
    if (detailed) {
        Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            if (selected == null) Text("Drag to inspect  ·  Change ${row.value(PulseLens.Move)}", color = Muted, fontSize = 13.sp)
            else {
                val inspected = row.points[marker]
                Title(inspected.price, 16, Modifier.weight(1f))
                Text(stamp.format(inspected.time), fontSize = 13.sp)
                IconButton(onClick = { selected = null }) { Icon(Icons.Default.Close, "Clear selection") }
            }
        }
    }
    Canvas(modifier.then(touch)) {
        val inset = padding.toPx()
        val w = (size.width - 2 * inset).coerceAtLeast(0f)
        val h = size.height - 2 * inset
        val path = Path()
        positions.forEachIndexed { index, point ->
            val x = inset + point.x * w
            val y = inset + point.y * h
            if (index == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        val area = Path().apply {
            addPath(path)
            lineTo(inset + w, size.height)
            lineTo(inset, size.height)
            close()
        }
        val color = if (row.last.value < row.first.value) Pink else Aqua
        drawPath(area, Brush.verticalGradient(listOf(color, color.copy(alpha = 0.08f))))
        drawPath(path, Ink, style = Stroke(if (detailed) 2.5.dp.toPx() else 1.5.dp.toPx()))
        if (detailed) {
            val mark = positions[marker]
            val center = Offset(inset + mark.x * w, inset + mark.y * h)
            drawCircle(Ink, 6.dp.toPx(), center)
            drawCircle(Gold, 4.dp.toPx(), center)
        }
    }
}
