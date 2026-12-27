package com.swapper.android

import android.content.SharedPreferences
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val radarStamp = DateTimeFormatter.ofPattern("MMM d, yyyy HH:mm:ss").withZone(ZoneId.systemDefault())
private val radarTime = DateTimeFormatter.ofPattern("HH:mm:ss").withZone(ZoneId.systemDefault())

@Composable
private fun Note(text: String, color: Color = Muted) {
    Text(text, color = color, fontSize = 14.sp, lineHeight = 19.sp)
}

@Composable
private fun direction(move: BigDecimal?) = when (move?.signum()) {
    -1 -> Red
    1 -> SwapperPalette.positive
    else -> Ink
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MemeRadarSheet(
    close: () -> Unit,
    client: RadarClient = RadarClient.shared,
    online: Boolean = marketOnline(),
    storage: SharedPreferences = LocalContext.current.getSharedPreferences(Radar.KEY, 0),
    trackingPaused: Boolean = false
) {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val active = online && lifecycle == Lifecycle.State.RESUMED
    val focus = LocalFocusManager.current
    fun restore() = runCatching { Radar.saved(storage.getString(Radar.KEY, null)) }.getOrNull()
    var pins by remember(storage) { mutableStateOf(restore()) }
    val paper = remember(storage) { RadarPaperBook(storage) }
    var storageError by remember { mutableStateOf("") }
    var reset by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf<RadarToken?>(null) }
    var tab by remember { mutableStateOf<RadarFeed>(RadarFeed.Recent) }
    var pump by remember { mutableStateOf(false) }
    var term by remember { mutableStateOf("") }
    var invalid by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    val ids = pins.orEmpty()
    val feed = if (tab is RadarFeed.Saved) RadarFeed.Saved(ids) else tab
    var limit by remember(feed, pump) { mutableIntStateOf(15) }
    val empty = feed.path == null
    val scroll = rememberScrollState()
    var result by remember(active, feed, attempt) { mutableStateOf<Result<List<RadarToken>>?>(null) }
    val loading = active && !empty && result == null
    val searching = loading && feed is RadarFeed.Search && feed.query == Radar.query(term)
    val detail = selection

    fun save(next: List<String>) {
        if (!Radar.valid(next) || restore() != pins) {
            storageError = "Saved mints changed. Reopen Radar to try again."
            return
        }
        storage.edit { putString(Radar.KEY, JsonArray(next.map { JsonPrimitive(it) }).toString()) }
        pins = restore()
        storageError = if (pins == next) "" else "Could not save. Check device storage."
    }

    fun choose(next: RadarFeed) {
        focus.clearFocus()
        invalid = false
        if (!next.discovery) pump = false
        if (next !is RadarFeed.Search) term = ""
        tab = next
    }

    fun search() {
        if (!active || searching) return
        val query = Radar.query(term)
        invalid = query == null
        if (query != null) {
            choose(RadarFeed.Search(query))
            attempt++
        }
    }

    LaunchedEffect(active, client, feed, attempt) {
        if (!active || empty) return@LaunchedEffect
        val next = runCatching { client.load(feed) }
        ensureActive()
        result = next
    }
    ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        BackHandler(enabled = detail != null) { selection = null }
        Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (detail == null) {
                IconButton(onClick = close) { Icon(Icons.Default.Close, "Close Radar") }
            } else {
                IconButton(onClick = { selection = null }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back to results") }
            }
            Title(if (detail == null) "Meme Radar" else "Token details", 23, Modifier.weight(1f).semantics { heading() })
        }
        if (detail != null) {
            RadarDetail(detail, client, active, pins, storageError, ::save, paper)
            return@ModalBottomSheet
        }
        Column(Modifier.fillMaxWidth().imePadding().verticalScroll(scroll).padding(horizontal = 19.dp)
            .padding(top = 10.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            RadarIntro()
            if (trackingPaused) Note("Order checks are paused. Return to Swap to resume tracking.")
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                CoachChoices(listOf("New pools", "Graduated", "30d+ pools"), feed.tab, goldSelection = true) {
                    choose(listOf(RadarFeed.Recent, RadarFeed.Graduated, RadarFeed.Older)[it])
                }
                CoachChoices(listOf("Trending", "Saved (${ids.size})", "Paper (${paper.entries.orEmpty().size})"),
                    feed.tab - 3, goldSelection = true) {
                    choose(listOf(RadarFeed.Trending, RadarFeed.Saved(emptyList()), RadarFeed.Paper)[it])
                }
            }
            if (feed == RadarFeed.Paper) {
                RadarPaperList(paper, client, active)
                return@Column
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(term, { term = it.take(90); invalid = false }, Modifier.weight(1f),
                    singleLine = true, label = { Text("Ticker or full mint") }, isError = invalid,
                    shape = RoundedCornerShape(13.dp),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false, imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { search() }))
                CoachButton("Search", CardFill, Modifier.widthIn(min = 82.dp),
                    enabled = active && !searching && term.isNotBlank(), onClick = ::search)
            }
            if (invalid) Note("Enter one ticker, a full mint or name: followed by a short name.", Red)
            Note("Use name: for an exact name. Jupiter receives searches and your mint IDs when you open Saved.")
            if (pins == null) {
                Note("Could not read your saved mints.", Red)
                TextButton(onClick = { reset = true }) { Title("Reset saved mints", 16) }
            }
            if (storageError.isNotEmpty()) Note(storageError, Red)
            val problem = result?.exceptionOrNull()
            val all = result?.getOrNull().orEmpty()
            val rows = if (pump) all.filter { it.launchpad == "pump.fun" } else all
            Row(verticalAlignment = Alignment.CenterVertically) {
                Title(feed.title, 21, Modifier.weight(1f).semantics { heading() })
                if (!empty) TextButton(onClick = { attempt++ }, enabled = active && !loading) {
                    Text(if (problem == null) "Refresh" else "Retry", fontWeight = FontWeight.Bold)
                }
            }
            if (feed.discovery) {
                Row(Modifier.fillMaxWidth().toggleable(pump, role = Role.Switch) { pump = it }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Title("Pump.fun only", 15, Modifier.weight(1f))
                    Switch(checked = pump, onCheckedChange = null)
                }
                if (feed == RadarFeed.Graduated || feed == RadarFeed.Older) {
                    Note("Among Jupiter's top 100 traded over 24h. Pool age and graduation are reported by Jupiter.")
                }
            }
            when {
                empty -> Text("Open a token and choose Save mint to follow it here.")
                !active -> Text("Offline. Saved mints are still available. Reconnect for prices.")
                loading -> Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Note("Checking Jupiter...")
                    repeat(3) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            for (width in listOf(1.5f, 1f, 1f)) {
                                Spacer(Modifier.weight(width).height(36.dp).background(SwapperPalette.well, RoundedCornerShape(8.dp)))
                            }
                        }
                    }
                }
                problem != null -> Note(problem.radarMessage(), Red)
                rows.isNotEmpty() -> {
                    RadarRows(rows, limit) { focus.clearFocus(); selection = it }
                    if (rows.size > limit) CoachButton("Show more tokens", CardFill, Modifier.fillMaxWidth()) { limit += 15 }
                }
                pump -> Text("No Pump.fun matches. Turn off the filter or try another feed.")
                feed !is RadarFeed.Saved -> Text("No matches. Try another feed or a full mint.")
            }
            if (feed is RadarFeed.Saved && !loading) {
                for (id in ids.filter { id -> rows.none { it.id == id } }) {
                    OrderField("No current data", id)
                    TextButton(onClick = { save(ids - id) }, modifier = Modifier.semantics {
                        contentDescription = "Remove ${id.take(5)}...${id.takeLast(5)}"
                    }) { Title("Remove", 16) }
                }
            }
            Note("Pool age starts at the first reported pool, not token creation. A listing is not a safety check.")
        }
    }
    if (reset) AlertDialog(onDismissRequest = { reset = false },
        title = { Title("Reset saved mints?", 20) }, text = { Text("This only removes this device's Radar list.") },
        confirmButton = { TextButton(onClick = { save(emptyList()); reset = false }) { Text("Reset") } },
        dismissButton = { TextButton(onClick = { reset = false }) { Text("Cancel") } })
}

@Composable
private fun RadarIntro() {
    Row(Modifier.fillMaxWidth().background(SwapperPalette.receive, RoundedCornerShape(16.dp)).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Canvas(Modifier.size(46.dp).background(BrandGold, CircleShape)) {
            val stroke = 2.dp.toPx()
            drawCircle(BrandInk, radius = size.width * 0.32f, style = Stroke(stroke))
            drawCircle(BrandInk, radius = size.width * 0.09f)
            drawLine(BrandInk, center, Offset(size.width * 0.83f, size.height * 0.17f), stroke)
            drawCircle(BrandInk, radius = size.width * 0.065f, center = Offset(size.width * 0.81f, size.height * 0.19f))
        }
        Column(Modifier.weight(1f)) {
            Text("SOLANA MAINNET / READ ONLY", fontFamily = FontFamily.Monospace, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            Text("High risk. Check the mint, not just the ticker. No live trading.", fontSize = 15.sp, lineHeight = 20.sp)
        }
    }
}

@Composable
private fun RadarRows(rows: List<RadarToken>, limit: Int, inspect: (RadarToken) -> Unit) {
    val now by produceState(Instant.now()) { while (true) { delay(10_000); value = Instant.now() } }
    Column {
        Note("Checked ${radarTime.format(rows.first().checked)} / ${rows.size} ${if (rows.size == 1) "result" else "results"}")
        Row(Modifier.padding(vertical = 10.dp)) {
            Text("Token / Pool age", Modifier.weight(1f), color = Muted, fontSize = 13.sp)
            Text("Liquidity", Modifier.width(89.dp), color = Muted, fontSize = 13.sp, textAlign = TextAlign.End)
            Text("1h move", Modifier.width(81.dp), color = Muted, fontSize = 13.sp, textAlign = TextAlign.End)
        }
        for (source in rows.take(limit)) {
            val token = source.current(now)
            HorizontalDivider()
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Inspect ${token.symbol}") { inspect(source) }
                .heightIn(min = 66.dp).padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Title(token.symbol, 17)
                    Text("${token.id.take(5)}...${token.id.takeLast(5)} / ${token.age(now)}", color = Muted,
                        fontSize = 12.sp, lineHeight = 16.sp, fontFamily = FontFamily.Monospace)
                    token.launchpad?.let { Note(it) }
                    token.graduated?.let { Note("Graduated ${token.age(now, it)} ago") }
                    if (token.stale(now)) Note("Stale", SwapperPalette.warning)
                    if (token.flagged) Note("Flagged", Red)
                }
                Text(token.liquidity?.let(IntelFigures::dollars) ?: "Unknown", Modifier.width(89.dp),
                    fontWeight = FontWeight.Bold, fontSize = 14.sp, textAlign = TextAlign.End)
                Text(Radar.percent(token.move), Modifier.width(81.dp), color = direction(token.move),
                    fontWeight = FontWeight.Bold, fontSize = 14.sp, textAlign = TextAlign.End)
            }
        }
    }
}

@Composable
private fun RadarDetail(original: RadarToken, client: RadarClient, active: Boolean, pins: List<String>?,
                        storageError: String, save: (List<String>) -> Unit, paper: RadarPaperBook) {
    var token by remember(original) { mutableStateOf(original) }
    var refreshing by remember(active) { mutableStateOf(false) }
    var problem by remember { mutableStateOf("") }
    val now by produceState(Instant.now(), active) {
        while (active) { value = Instant.now(); delay(1000) }
    }
    val ids = pins.orEmpty()
    val saved = token.id in ids
    val full = !saved && ids.size == Radar.LIMIT
    val shown = token.current(now)
    LaunchedEffect(refreshing, active) {
        if (!refreshing || !active) return@LaunchedEffect
        val next = runCatching {
            val fresh = client.load(RadarFeed.Search(token.id)).single()
            require(fresh.program == token.program && fresh.decimals == token.decimals &&
                (fresh.updated ?: Instant.MIN) >= (token.updated ?: Instant.MIN))
            fresh
        }
        ensureActive()
        next.onSuccess { token = it }.onFailure { problem = it.radarMessage() + " Showing the previous check." }
        refreshing = false
    }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 19.dp)
        .padding(top = 10.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(Modifier.fillMaxWidth().background(SwapperPalette.receive, RoundedCornerShape(16.dp)).padding(15.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val verification = when (shown.verified) {
                true -> "Jupiter verified"
                false -> "Unverified"
                null -> "Verification unknown"
            }
            Note("Solana / ${token.launchpad ?: "Token"} / $verification")
            Title(token.symbol, 27, Modifier.semantics { heading() })
            token.name?.takeIf { it != token.symbol }?.let { Text(it) }
            Note("Mint, not a wallet. Tickers can repeat.")
            OrderField("Mint", token.id, copy = true)
            BrowserLink("https://explorer.solana.com/address/${token.id}", Modifier.widthIn(min = 88.dp)) {
                Text("Explorer", textDecoration = TextDecoration.Underline, fontWeight = FontWeight.Bold)
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            CoachButton(if (saved) "Unsave mint" else "Save mint", if (saved) Gold else CardFill,
                Modifier.weight(1f), enabled = pins != null && !full) {
                save(if (saved) ids - token.id else listOf(token.id) + ids)
            }
            Spacer(Modifier.width(12.dp))
            TextButton(onClick = { problem = ""; refreshing = true }, enabled = active && !refreshing) {
                Text(if (refreshing) "Checking..." else "Refresh token", fontWeight = FontWeight.Bold)
            }
        }
        if (full) Note("Saved list full. Remove a mint to add another.")
        if (storageError.isNotEmpty()) Note(storageError, Red)
        if (token.flagged) Title("Jupiter flagged this mint as suspicious.", 16, color = Red)
        Note("Jupiter Tokens V2 / Checked ${radarTime.format(token.checked)}\nUpdated ${token.updated?.let(radarStamp::format) ?: "time unknown"}")
        if (problem.isNotEmpty()) Note(problem, Red)
        if (token.stale(now)) Note("Stale or undated data. Refresh the token for Shield and Exit Preview.", SwapperPalette.warning)
        RadarEvidence(shown)
        RadarChecks(shown, now, client, active && !refreshing && problem.isEmpty() && !token.stale(now), paper)
        when {
            !active -> Note("Offline. Reconnect to check prices.", SwapperPalette.warning)
            refreshing -> Busy("Checking token...")
        }
    }
}

@Composable
private fun RadarFact(label: String, value: String?, color: Color = Ink) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, Modifier.weight(1f), color = Muted)
        Text(value ?: "Unknown", Modifier.weight(1.1f), textAlign = TextAlign.End, fontWeight = FontWeight.ExtraBold, color = color)
    }
}

@Composable
private fun RadarPoolLink(label: String, address: String) {
    BrowserLink("https://explorer.solana.com/address/$address", Modifier.fillMaxWidth().heightIn(min = 44.dp)) {
        Text("$label: ${address.take(5)}...${address.takeLast(5)}", textDecoration = TextDecoration.Underline,
            fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun RadarEvidence(token: RadarToken) {
    HorizontalDivider()
    RadarFact("Price", token.price?.let {
        val value = it.setScale(8, RoundingMode.HALF_UP)
        if (it.signum() > 0 && value.signum() == 0) "<$0.00000001" else "$${value.wire()}"
    })
    RadarFact("Market cap", token.cap?.let(IntelFigures::dollars))
    RadarFact("Liquidity", token.liquidity?.let(IntelFigures::dollars))
    RadarFact("1h change", Radar.percent(token.move), direction(token.move))
    RadarFact("1h volume", token.volume?.let(IntelFigures::dollars))
    RadarFact("1h buys / sells", "${token.buys ?: "Unknown"} / ${token.sells ?: "Unknown"}")
    RadarFact("Created", token.created?.let(radarStamp::format))
    RadarFact("First pool", token.pool?.let(radarStamp::format))
    RadarFact("Graduated", token.graduated?.let(radarStamp::format))
    token.firstPoolId?.let { RadarPoolLink("First pool on Explorer", it) }
    token.graduatedPoolId?.let { RadarPoolLink("Graduation pool on Explorer", it) }
    Note("Dates from Jupiter. Missing graduation data does not mean a token is still on a bonding curve.")
    RadarFact("Holders", token.holders?.let { "%,d".format(it) })
    RadarFact("Developer holdings", Radar.percent(token.creator, signed = false))
    RadarFact("Organic Score", token.score?.let { "${it.setScale(2, RoundingMode.HALF_UP).wire()} / 100" })
    Note("Jupiter scores trading activity, not token safety.")
}

@Composable
private fun AuthorityRow(label: String, jupiter: String, solana: String?) {
    val chain = solana ?: "Unknown"
    Row(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = "$label authority. Jupiter: $jupiter. Solana: $chain." },
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, Modifier.weight(1f))
        for (item in listOf(jupiter, chain)) {
            Text(item, Modifier.weight(1.15f), textAlign = TextAlign.End, fontWeight = FontWeight.Bold,
                color = if (item == "Active") Red else Ink)
        }
    }
}

@Composable
private fun RadarChecks(token: RadarToken, now: Instant, client: RadarClient, enabled: Boolean, paper: RadarPaperBook) {
    var checking by remember(token, enabled) { mutableStateOf(false) }
    var result by remember(token, enabled) { mutableStateOf<Result<RadarShield>?>(null) }
    LaunchedEffect(token, enabled, checking) {
        if (!enabled || !checking) return@LaunchedEffect
        val next = runCatching { client.shield(token) }
        ensureActive()
        result = next
        checking = false
    }
    val snapshot = result?.getOrNull()
    val reading = snapshot?.takeIf { it.matches && !it.stale(now) }
    val issue = result?.exceptionOrNull()
    HorizontalDivider()
    Title("Swappy Shield", 21, Modifier.semantics { heading() })
    RadarFact("Top holders (Jupiter)", Radar.percent(token.concentration, signed = false))
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("Authority", Modifier.weight(1f), color = Muted, fontSize = 14.sp)
            for (source in listOf("Jupiter", "Solana")) {
                Text(source, Modifier.weight(1.15f), textAlign = TextAlign.End, color = Muted, fontSize = 14.sp)
            }
        }
        HorizontalDivider()
        AuthorityRow("Mint", token.mintControl, reading?.mintControl)
        AuthorityRow("Freeze", token.freezeControl, reading?.freezeControl)
    }
    if (reading != null) {
        Column(Modifier.fillMaxWidth().background(SwapperPalette.well, RoundedCornerShape(10.dp)).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Note(listOfNotNull(reading.program, "${reading.decimals} decimals", reading.metadata).joinToString(" / "))
            Text("Mint supply: ${reading.supply} ${token.symbol}", fontWeight = FontWeight.Bold)
        }
    }
    Note("Minting can increase supply. Freezing can stop transfers. Neither verification nor disabled controls guarantee safety.")
    if (reading?.conflict(token) == true) Note("Sources disagree. The checks may have been taken at different times.", SwapperPalette.warning)
    reading?.extensions?.forEach { Note(RadarShield.notes.getValue(it), SwapperPalette.warning) }
    val status = when {
        !enabled -> "Reconnect and refresh the token to compare controls."
        checking -> "Reading the finalized mint..."
        issue is RadarError -> issue.radarMessage()
        issue != null -> "Solana controls unknown. Check your connection and try again."
        snapshot == null -> "Solana has not been checked."
        snapshot.stale(now) -> "Solana check expired. Refresh the token to check again."
        !snapshot.matches -> snapshot.blocked!!
        else -> "Solana mainnet / Finalized slot ${snapshot.slot} / ${radarTime.format(snapshot.at)}"
    }
    Text(status, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, fontSize = 14.sp,
        color = if (issue != null || snapshot?.matches == false) SwapperPalette.warning else Ink)
    CoachButton(if (checking) "Checking Solana..." else if (snapshot == null) "Check on Solana" else "Recheck on Solana",
        CardFill, Modifier.fillMaxWidth(), enabled = enabled && !checking && snapshot?.blocked == null) {
        result = null
        checking = true
    }
    Note("Swapper sends this mint and its slot number to Solana's public node. No wallet address is sent.")
    when {
        token.flagged -> Note("Exit Preview is unavailable for a flagged mint.", SwapperPalette.warning)
        snapshot?.blocked != null -> Note("Exit Preview is unavailable for this mint.", SwapperPalette.warning)
        snapshot?.conflict(token) == true -> Note("Refresh the token and recheck the controls before previewing an exit.", SwapperPalette.warning)
        enabled && !checking -> RadarPreview(token, now, client, paper)
    }
}

@Composable
private fun RadarPreview(token: RadarToken, now: Instant, client: RadarClient, paper: RadarPaperBook) {
    var index by remember { mutableIntStateOf(1) }
    var checking by remember(index) { mutableStateOf(false) }
    var result by remember(index) { mutableStateOf<Result<RadarExit>?>(null) }
    val size = Radar.sizes[index]
    LaunchedEffect(checking, size) {
        if (!checking) return@LaunchedEffect
        val next = runCatching { client.preview(token.id, size) }
        ensureActive()
        result = next
        checking = false
    }
    Column(Modifier.fillMaxWidth().background(SwapperPalette.receive, RoundedCornerShape(16.dp)).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(13.dp)) {
        Title("Exit Preview", 21, Modifier.semantics { heading() })
        Text("Jupiter receives the mint and amounts for two quotes. No wallet address is sent. Nothing is bought or sold.")
        CoachChoices(Radar.sizes.map { "$it USDC" }, index, goldSelection = true) { index = it }
        Action(if (checking) "Checking prices..." else "Check round trip", enabled = !checking) {
            result = null
            checking = true
        }
        result?.exceptionOrNull()?.let { Note(it.radarMessage(), Red) }
        result?.getOrNull()?.let {
            val tick = if (now < it.checked) Instant.now() else now
            if (tick >= it.expires || tick < it.checked) {
                Note("Preview expired. Check again for new prices.", SwapperPalette.warning)
            } else {
                Note("Estimated return on $size USDC")
                Title("${it.returned} USDC", 26, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                Title("Difference: ${it.difference} USDC (${it.change})", 16)
                Note("Return quote uses ${it.units.toBigDecimal().movePointLeft(token.decimals).wire()} ${token.symbol}.")
                Note("${it.routes} / Checked ${radarTime.format(it.checked)} / Expires ${radarTime.format(it.expires)}")
                TrackRadarEntry(paper, token, it)
            }
        }
        Note("Jupiter Swap V2 (Ultra). Separate quotes ignore your first trade's effect, slippage, network fees and rent. They do not prove you can sell.")
    }
}

@Composable
private fun TrackRadarEntry(book: RadarPaperBook, token: RadarToken, preview: RadarExit) {
    val entries = book.entries
    when {
        entries == null -> Note("Open Paper to check local storage.")
        entries.any { it.mint == token.id } -> Title("Tracked on paper. Open Paper to recheck this exit.", 15)
        entries.size >= Radar.LIMIT -> Note("Paper is full. Remove a position to add another.")
        else -> {
            Note("Save this quantity and virtual cost on this device. No purchase or wallet.")
            CoachButton("Track on paper", CardFill, Modifier.fillMaxWidth()) { book.track(token, preview) }
            if (book.error.isNotEmpty()) Note(book.error, Red)
        }
    }
}

@Composable
private fun RadarPaperList(book: RadarPaperBook, client: RadarClient, active: Boolean) {
    val entries = book.entries
    Title("Paper exit watch", 21, Modifier.semantics { heading() })
    Note("Virtual entries stay on this device. Each check sends the mint to Solana and the mint and original quantity to Jupiter. No wallet or trades.")
    if (book.error.isNotEmpty()) Note(book.error, Red)
    if (entries == null) {
        var reset by remember { mutableStateOf(false) }
        Note("Could not read your paper positions.", Red)
        TextButton(onClick = { reset = true }) { Title("Reset paper positions", 16) }
        if (reset) AlertDialog(onDismissRequest = { reset = false },
            title = { Title("Reset paper positions?", 20) }, text = { Text("Remove the unreadable entries on this device. Saved mints stay.") },
            confirmButton = { TextButton(onClick = { book.resetUnreadable(); reset = false }) { Text("Reset") } },
            dismissButton = { TextButton(onClick = { reset = false }) { Text("Cancel") } })
    } else {
        if (entries.isEmpty()) Text("Open a token, check its round trip, then choose Track on paper.")
        for (entry in entries) key(entry, active) {
            RadarPaperRow(entry, client, active) { book.remove(entry) }
        }
    }
    Note("Jupiter Swap V2 (Ultra). Estimates exclude slippage, network fees and rent. A quote does not guarantee a sale.")
}

@Composable
private fun RadarPaperRow(entry: RadarPosition, client: RadarClient, active: Boolean, remove: () -> Unit) {
    var confirming by remember { mutableStateOf(false) }
    var checking by remember { mutableStateOf(false) }
    var result by remember { mutableStateOf<Result<RadarExit>?>(null) }
    LaunchedEffect(checking) {
        if (!active || !checking) return@LaunchedEffect
        val next = runCatching { client.paperExit(entry) }
        ensureActive()
        result = next
        checking = false
    }
    Column(Modifier.fillMaxWidth().background(SwapperPalette.receive, RoundedCornerShape(16.dp)).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title(entry.symbol, 19, Modifier.weight(1f))
            Title("${entry.size} virtual USDC", 15)
        }
        Note("${entry.units.toBigDecimal().movePointLeft(entry.decimals).wire()} ${entry.symbol} at entry / ${radarStamp.format(entry.opened)}")
        OrderField("Mint", entry.mint, copy = true)
        if (!active) Note("Reconnect to check an exit.")
        result?.exceptionOrNull()?.let {
            Note(if (it is RadarError) it.radarMessage() else "Exit unknown, not zero. Check the mint in Radar and retry.", SwapperPalette.warning)
        }
        result?.getOrNull()?.let { exit ->
            val now by produceState(Instant.now(), exit) {
                while (value >= exit.checked && value < exit.expires) { delay(1000); value = Instant.now() }
            }
            if (now >= exit.expires || now < exit.checked) {
                Note("Estimate expired. Check again.", SwapperPalette.warning)
            } else {
                Note("Estimated exit")
                Title("${exit.returned} USDC", 26, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                Title("From entry: ${exit.difference} USDC (${exit.change})", 16)
                Note("${exit.routes} / Checked ${radarTime.format(exit.checked)} / Expires ${radarTime.format(exit.expires)}")
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            CoachButton(if (checking) "Checking exit..." else "Check paper exit", Gold, Modifier.weight(1f),
                enabled = active && !checking) { result = null; checking = true }
            TextButton(onClick = { confirming = true }) { Title("Remove", 15) }
        }
    }
    if (confirming) AlertDialog(onDismissRequest = { confirming = false },
        title = { Title("Remove paper position?", 20) }, text = { Text("Remove ${entry.symbol} from this device. This does not sell anything.") },
        confirmButton = { TextButton(onClick = { remove(); confirming = false }) { Text("Remove position") } },
        dismissButton = { TextButton(onClick = { confirming = false }) { Text("Cancel") } })
}
