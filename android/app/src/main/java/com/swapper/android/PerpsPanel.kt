package com.swapper.android

import android.app.Activity
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val observedAt = DateTimeFormatter.ofPattern("HH:mm:ss").withZone(ZoneId.systemDefault())
internal fun perpStamp(time: Long) = observedAt.format(Instant.ofEpochMilli(time))

@Composable
internal fun PerpCard(color: Color = CardFill, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().sticker(color, 22, 4).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}

@Composable
internal fun PerpFact(label: String, value: String, warning: Boolean = false) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, Modifier.weight(1f), color = Muted, fontSize = 14.sp)
        Text(value, Modifier.weight(1.15f), textAlign = TextAlign.End, fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Bold, color = if (warning) Red else Ink, fontSize = 14.sp)
    }
}

@Composable
internal fun PerpModal(title: String, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Dialog(onDismissRequest = close, properties = DialogProperties(securePolicy = SecureFlagPolicy.SecureOn,
        usePlatformDefaultWidth = false)) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth().safeDrawingPadding().padding(20.dp)
            .sticker(Paper, 24, 5).verticalScroll(rememberScrollState()).padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Title(title, 24, Modifier.weight(1f))
                IconButton(onClick = close) { Icon(Icons.Default.Close, "Cancel review") }
            }
            content()
            CoachButton("Go back", CardFill, Modifier.fillMaxWidth(), onClick = close)
        }
    }
}

@Composable
internal fun PerpsPanel(
    initial: PerpMode, wallet: PrivyWallet?, external: Boolean, feed: PerpFeed = Hyperliquid,
    storage: DeskStorage? = null, online: Boolean = marketOnline(), close: () -> Unit
) = PerpIconProvider {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val files = remember(storage) { storage ?: DeskFiles(context.noBackupFilesDir) }
    val focus = LocalFocusManager.current
    var mode by remember { mutableStateOf(initial) }
    var selected by remember { mutableStateOf("BTC") }
    var visit by remember { mutableIntStateOf(0) }
    var visible by remember { mutableStateOf(lifecycle.currentState == Lifecycle.State.RESUMED) }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) { visible = false; visit++ }
            if (event == Lifecycle.Event.ON_RESUME) visible = true
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); visible = false }
    }
    if (mode.wallet) DisposableEffect(context) {
        val window = (context as? Activity)?.window
        val flag = WindowManager.LayoutParams.FLAG_SECURE
        val secure = (window?.attributes?.flags ?: 0) and flag != 0
        window?.addFlags(flag)
        onDispose { if (!secure) window?.clearFlags(flag) }
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        PaperBackground()
        if (!visible) return@Box
        val session = visit
        val screen = mode
        // Losing connectivity ends the paper session, including its unfilled signals and reviews.
        // Wallet submissions instead retain their original reconciliation state.
        key(screen, session, !screen.wallet && !online) {
            val active = remember { { visible && visit == session && mode == screen && lifecycle.currentState == Lifecycle.State.RESUMED } }
            val desk = remember { if (screen.wallet) null else PaperDesk(screen, files, feed, active) }
            var retry by remember { mutableIntStateOf(0) }
            var locked by remember { mutableStateOf(false) }
            val coin = desk?.pilot?.plan?.coin ?: selected
            var snapshot by remember(coin) { mutableStateOf<PerpSnapshot?>(null) }
            var error by remember(coin) { mutableStateOf<String?>(null) }
            var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
            val ready = desk == null || desk.ready
            val blocked = locked || desk?.filling == true || (screen.wallet && wallet?.progress != null)
            fun choose(value: String) {
                if (blocked || desk?.pilot != null) return
                focus.clearFocus()
                selected = value
            }
            fun switch(next: PerpMode) {
                if (blocked) return
                focus.clearFocus()
                if (next.wallet && selected !in walletPerps) selected = "BTC"
                mode = next
            }
            BackHandler { if (!blocked) close() }
            LaunchedEffect(Unit) { desk?.restore() }
            LaunchedEffect(Unit) {
                while (true) {
                    now = System.currentTimeMillis()
                    delay(1000)
                }
            }
            LaunchedEffect(coin, retry, ready, online) {
                if (!online) { snapshot = null; return@LaunchedEffect }
                if (!ready || (screen == PerpMode.Live && BuildConfig.PERPS_LIVE_HOST.isBlank())) return@LaunchedEffect
                while (active()) {
                    val start = System.currentTimeMillis()
                    try {
                        val fresh = feed.snapshot(screen.net, coin)
                        ensureActive()
                        if (!active()) break
                        now = System.currentTimeMillis()
                        snapshot = fresh
                        error = null
                        desk?.observe(fresh)
                    } catch (e: Exception) {
                        ensureActive()
                        snapshot = null
                        error = e.perpMessage()
                        if (active() && desk?.ready == true) runCatching { desk.observe(null) }
                    }
                    delay((10_000 - (System.currentTimeMillis() - start)).coerceIn(1000, 10_000))
                }
            }
            val fresh = snapshot?.takeIf { online && it.fresh(now) }
            LaunchedEffect(fresh == null, desk?.pilot?.status) {
                if (fresh == null && desk?.pilot?.status == PilotStatus.Watching) runCatching { desk.observe(null) }
            }
            Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().safeDrawingPadding().imePadding()
                .verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 20.dp, bottom = 30.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(enabled = !blocked, onClick = close) { Icon(Icons.Default.Close, "Close Perps") }
                    Column(Modifier.weight(1f)) {
                        Text("HYPERLIQUID", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                        Title(if (screen == PerpMode.Autopilot) "Swappy Autopilot" else "Perps", 26)
                    }
                    Image(painterResource(R.drawable.swappyready), null, Modifier.width(58.dp).height(50.dp))
                    IconButton(enabled = online && !blocked, onClick = { retry++ }) { Icon(Icons.Default.Refresh, "Refresh Perps") }
                }
                CoachChoices(PerpMode.entries.map { it.name }, screen.ordinal) { switch(PerpMode.entries[it]) }
                if (screen == PerpMode.Live && BuildConfig.PERPS_LIVE_HOST.isBlank()) {
                    LiveLocked { switch(PerpMode.Testnet) }
                    return@Column
                }
                if (!online) PerpCard { Text("Offline. Price checks are paused. Reconnect to review a fresh price.") }
                else PerpMarketCard(screen, coin, fresh, error, feed, retry, !blocked && desk?.pilot == null, ::choose) { retry++ }
                when {
                    desk?.error != null -> PerpCard { Text(desk.error.orEmpty(), color = Red) }
                    !ready -> Busy("Opening local paper history...")
                    screen == PerpMode.Paper -> PaperPanel(requireNotNull(desk), fresh, coin, now, ::choose)
                    screen == PerpMode.Autopilot -> PilotPanel(requireNotNull(desk), fresh, coin, now, feed, ::choose)
                    else -> key(coin, wallet?.accounts) {
                        WalletPerps(screen, wallet, external, files, coin, fresh, now, active, { locked = it }) {
                            switch(PerpMode.Testnet)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PerpMarketCard(
    mode: PerpMode, coin: String, prices: PerpSnapshot?, error: String?, feed: PerpFeed, retry: Int,
    selectable: Boolean, choose: (String) -> Unit, refresh: () -> Unit
) {
    var picker by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    val row = prices?.row
    PerpCard {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.weight(1f).sticker(if (selectable) Mint else Paper, 14, 2)
                .clickable(enabled = selectable, role = Role.Button) { picker = true }.heightIn(min = 48.dp)
                .padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                PerpCoin(coin)
                Title("$coin-PERP", if (coin.length > 5) 17 else 20, Modifier.weight(1f).padding(start = 7.dp))
                if (selectable) Icon(Icons.Default.ArrowDropDown, "Select contract")
            }
            Text(when (mode) {
                PerpMode.Testnet -> "TEST FUNDS"
                PerpMode.Live -> "REAL FUNDS"
                else -> "PAPER ONLY"
            }, Modifier.sticker(if (mode == PerpMode.Live) Pink else Lime, 12, 1).padding(8.dp),
                fontFamily = FontFamily.Monospace, fontSize = 12.sp, fontWeight = FontWeight.Bold)
        }
        if (row == null) {
            if (error != null) Text(error, color = Red)
            else Busy("Checking market and depth...")
            CoachButton("Refresh prices", Gold, Modifier.fillMaxWidth(), onClick = refresh)
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Title(row.mark.price(), 28, Modifier.weight(1f))
                Text("${row.change} / 24h", fontWeight = FontWeight.Bold, color = if (row.mark < row.previous) Red else Ink)
            }
            Text("Mark at ${perpStamp(row.checked)}   /   Funding ${row.fundingLabel} per hour", fontSize = 13.sp, color = Muted)
            PerpChart(feed, mode.net, coin, retry)
            Row(Modifier.fillMaxWidth().sticker(Paper, 14, 2).clickable(role = Role.Button) { expanded = !expanded }
                .heightIn(min = 48.dp).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("Bid ${prices.depth.bid.price()}", fontWeight = FontWeight.Bold)
                    Text("Ask ${prices.depth.ask.price()}", fontWeight = FontWeight.Bold)
                }
                Title(if (expanded) "Hide book" else "Order book", 16)
                Icon(Icons.Default.ArrowDropDown, null)
            }
            if (expanded) {
                val depth = prices.depth
                PerpFact("Bid price", "Size / $coin")
                for (level in depth.bids.take(5)) PerpFact(level.price.price(), level.size.wire())
                HorizontalDivider()
                PerpFact("Ask price", "Size / $coin")
                for (level in depth.asks.take(5)) PerpFact(level.price.price(), level.size.wire())
                PerpFact("Oracle", row.oracle.price())
                PerpFact("24h volume", row.volume.usd())
                PerpFact("Open interest", (row.interest * row.mark).usd())
            }
        }
    }
    if (picker) {
        var query by remember { mutableStateOf("") }
        val choices = if (mode.wallet) walletPerps else prices?.markets?.values?.sortedByDescending { it.volume }?.map { it.coin } ?: featuredPerps
        Dialog(onDismissRequest = { picker = false }) {
            PerpCard {
                Title("Choose a contract", 22)
                OutlinedTextField(query, { query = it.take(16) }, Modifier.fillMaxWidth(), label = { Text("Search markets") }, singleLine = true)
                val matches = choices.filter { it.contains(query.trim(), ignoreCase = true) }
                if (matches.isEmpty()) Text("No match. Try BTC or SOL.")
                LazyColumn(Modifier.heightIn(max = 360.dp)) {
                    items(matches, key = { it }) { name ->
                        Row(Modifier.fillMaxWidth().background(if (name == coin) Mint else Color.Transparent, RoundedCornerShape(12.dp))
                            .clickable(role = Role.Button) { picker = false; choose(name) }.semantics { selected = name == coin }
                            .heightIn(min = 52.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            PerpCoin(name, 32.dp)
                            Title(name, 17, Modifier.weight(1f))
                            if (name == coin) Icon(Icons.Default.Check, null, Modifier.size(18.dp))
                            prices?.markets?.get(name)?.let { Text(it.mark.price(), fontFamily = FontFamily.Monospace) }
                        }
                    }
                }
                CoachButton("Cancel", Paper, Modifier.fillMaxWidth()) { picker = false }
            }
        }
    }
}

@Composable
private fun PerpChart(feed: PerpFeed, net: PerpNet, coin: String, retry: Int) {
    var interval by remember { mutableStateOf(PerpInterval.Quarter) }
    var bars by remember(coin, interval, retry) { mutableStateOf<List<PerpCandle>?>(null) }
    LaunchedEffect(coin, interval, retry) {
        while (true) {
            try {
                bars = feed.candles(net, coin, interval, 52, System.currentTimeMillis())
            } catch (e: Exception) {
                ensureActive()
                bars = emptyList()
            }
            delay(60_000)
        }
    }
    val rows = bars
    val chart = Modifier.fillMaxWidth().height(126.dp).background(Paper)
    if (rows.isNullOrEmpty()) {
        Box(chart, contentAlignment = Alignment.Center) {
            Text(if (rows == null) "Reading candles..." else "Chart unavailable. Refresh or change interval.")
        }
    } else {
        val high = rows.maxOf { it.high }
        val low = rows.minOf { it.low }
        val span = (high - low).takeIf { it.signum() > 0 } ?: BigDecimal.ONE
        val summary = "${rows.size} ${interval.label} candles. High ${high.price()}, low ${low.price()}, last ${rows.last().close.price()}."
        val palette = SwapperPalette
        Canvas(chart.semantics { contentDescription = summary }.padding(6.dp)) {
            val step = size.width / rows.size
            fun y(price: BigDecimal) = size.height * (high - price).divide(span, 8, RoundingMode.HALF_UP).toFloat()
            for (i in 1..3) {
                val y = size.height * i / 4
                drawLine(palette.muted.copy(alpha = .24f), Offset(0f, y), Offset(size.width, y))
            }
            rows.forEachIndexed { i, bar ->
                val x = step * (i + .5f)
                val top = y(maxOf(bar.open, bar.close))
                val bottom = y(minOf(bar.open, bar.close))
                drawLine(palette.ink, Offset(x, y(bar.high)), Offset(x, y(bar.low)), 1.dp.toPx())
                drawRect(if (bar.close >= bar.open) palette.ink else palette.red, Offset(x - step * .34f, top),
                    Size(step * .68f, maxOf(bottom - top, 1.5.dp.toPx())))
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("Low ${low.price()}", fontSize = 12.sp)
            Text("High ${high.price()}", fontSize = 12.sp)
        }
    }
    CoachChoices(PerpInterval.entries.map { it.label }, interval.ordinal) { interval = PerpInterval.entries[it] }
}
