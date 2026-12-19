package com.swapper.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import java.time.ZoneId
import java.time.format.DateTimeFormatter

internal val boardClock: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault())

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SwappyBoardSheet(initial: MarketBoard?, engine: String, close: () -> Unit, followUp: (PulseQuery) -> Unit) {
    val context = LocalContext.current
    val prefs = remember(context) { context.getSharedPreferences(BoardLibrary.KEY, 0) }
    fun restore() = BoardLibrary.restore(prefs.getString(BoardLibrary.KEY, null))
    var library by remember { mutableStateOf(restore()) }
    var saved by remember { mutableStateOf(if (initial == null) library?.entries?.firstOrNull() else null) }
    val personal = remember { MarketBoard(SwappyMemory.read(context)?.favorites ?: MarketBoard().assets) }
    var board by remember { mutableStateOf(initial ?: saved?.board ?: personal) }
    var engineName by remember { mutableStateOf(engine) }
    var editing by remember { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var reset by remember { mutableStateOf(false) }
    var lab by remember { mutableStateOf<Asset?>(null) }
    var research by remember { mutableStateOf<Asset?>(null) }
    var attempt by remember { mutableIntStateOf(0) }

    fun show(entry: SavedBoard?, intelFirst: Boolean = false) {
        saved = entry
        board = entry?.board ?: personal.copy(intelFirst = intelFirst)
        engineName = "Local commands"
        menu = false
    }

    ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = close) { Icon(Icons.Default.Close, "Close boards") }
            Title("Swappy Boards", 23, Modifier.weight(1f).semantics { heading() })
            IconButton(onClick = { attempt++ }) { Icon(Icons.Default.Refresh, "Refresh board") }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.weight(1f)) {
                    Row(Modifier.clickable(role = Role.Button, onClickLabel = "Choose board") { menu = true }
                        .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                        Title(saved?.name ?: board.title, 19, Modifier.weight(1f, fill = false))
                        Icon(Icons.Default.ArrowDropDown, null)
                    }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        DropdownMenuItem(text = { Title("New board", 17) }, enabled = library != null,
                            leadingIcon = { Icon(Icons.Default.Add, null) }, onClick = {
                                menu = false
                                creating = true
                                editing = true
                            })
                        DropdownMenuItem(text = { Title("Market mix", 17) }, onClick = { show(null) })
                        DropdownMenuItem(text = { Title("Market intel", 17) }, onClick = { show(null, intelFirst = true) })
                        if (!library?.entries.isNullOrEmpty()) {
                            HorizontalDivider()
                            Text("Saved on this device", Modifier.padding(14.dp), color = Muted, fontSize = 13.sp)
                            library?.entries?.forEach { entry ->
                                DropdownMenuItem(text = { Title(entry.name, 17) }, onClick = { show(entry) })
                            }
                        }
                    }
                }
                val label = when {
                    saved == null -> "Edit & save"
                    saved?.board == board -> "Edit"
                    else -> "Save changes"
                }
                Row(Modifier.widthIn(max = 155.dp).sticker(Aqua, 15, 2).clickable(enabled = library != null, role = Role.Button) {
                    creating = false
                    editing = true
                }.heightIn(min = 48.dp).padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Icon(Icons.Default.Edit, null, Modifier.size(17.dp))
                    Title(label, 15)
                }
            }
            if (library == null) {
                Text("Couldn't read your saved boards. This preview won't replace them.", color = Red)
                TextButton(onClick = { reset = true }) { Title("Reset saved boards", 16) }
            }
            if (board.intelFirst) BoardIntel(board, attempt)
            BoardPrices(board, attempt, engineName, change = { board = it }, followUp = followUp,
                backtest = { lab = it }, research = { research = it })
            if (!board.intelFirst) BoardIntel(board, attempt)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Lock, null, Modifier.size(16.dp), tint = Muted)
                Text("Only the layout and board name are saved here. Prices are references, not quotes. Intel is cached for up to 5 minutes.",
                    color = Muted, fontSize = 13.sp, lineHeight = 18.sp)
            }
        }
    }
    val current = library
    if (editing && current != null) {
        ModalBottomSheet(onDismissRequest = { editing = false }, containerColor = Paper,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            BoardEditor(current, if (creating) null else saved, if (creating) personal else board, cancel = { editing = false }) { entry, updated ->
                if (restore() != current) false else {
                    prefs.edit { putString(BoardLibrary.KEY, updated.encode()) }
                    library = updated
                    show(entry ?: updated.entries.firstOrNull())
                    editing = false
                    true
                }
            }
        }
    }
    research?.let { asset -> ResearchSheet(ResearchQuery(asset, board.period), close = { research = null }) }
    lab?.let { asset ->
        ModalBottomSheet(onDismissRequest = { lab = null }, containerColor = Paper,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 22.dp)
                .padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                StrategyLabPanel(LabQuery(asset = asset, period = PulsePeriod.Week)) { lab = null }
            }
        }
    }
    if (reset) AlertDialog(onDismissRequest = { reset = false }, title = { Title("Reset saved boards?", 20) },
        text = { Text("Only saved board layouts will be removed.") },
        confirmButton = {
            TextButton(onClick = {
                prefs.edit { remove(BoardLibrary.KEY) }
                library = BoardLibrary()
                reset = false
            }) { Text("Remove all boards", color = Red) }
        }, dismissButton = { TextButton(onClick = { reset = false }) { Text("Cancel") } })
}

@Composable
private fun BoardIntel(board: MarketBoard, attempt: Int) {
    if (board.sections.isEmpty()) return
    Title("Market intel", 23, Modifier.semantics { heading() })
    board.sections.forEach { section ->
        key(section) { MarketIntelCard(section, board.assets, attempt) }
    }
}

@Composable
internal fun BoardPrices(
    board: MarketBoard, attempt: Int, engine: String, change: (MarketBoard) -> Unit,
    followUp: (PulseQuery) -> Unit, backtest: (Asset) -> Unit, research: (Asset) -> Unit,
    load: suspend (List<Asset>, PulsePeriod) -> PulseSnapshot = ::loadPulse
) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var retry by remember { mutableIntStateOf(0) }
    var expanded by remember(board.assets, board.period) { mutableStateOf<Asset?>(null) }
    var snapshot by remember(board.assets, board.period, attempt, retry) { mutableStateOf<PulseSnapshot?>(null) }
    LaunchedEffect(board.assets, board.period, lifecycle, attempt, retry) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            snapshot = null
            while (true) {
                val value = load(board.assets, board.period)
                ensureActive()
                snapshot = value
                delay(60_000)
            }
        }
    }
    val data = snapshot
    Row(Modifier.fillMaxWidth().sticker(Mint, 21, 4).padding(14.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(if (data == null) R.drawable.swappythink else R.drawable.swappyhello),
            null, Modifier.width(66.dp).aspectRatio(1.2f))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Text(if (engine == "Local commands") "SWAPPY'S READ" else engine.uppercase(),
                Modifier.sticker(Pink, 12, 1).padding(horizontal = 9.dp, vertical = 3.dp),
                fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 12.sp, lineHeight = 15.sp)
            Text(if (data == null) "Checking Coinbase prices..." else PulseReading.boardBrief(board, data.rows),
                fontWeight = FontWeight.Bold, fontSize = 16.sp, lineHeight = 21.sp)
        }
    }
    BoardLens(board, change)
    Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4)) {
        Row(Modifier.fillMaxWidth().background(Gold).padding(horizontal = 14.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Title("USD prices", 19, Modifier.weight(1f))
            BoardWindow(board, change)
        }
        board.assets.forEach { asset ->
            HorizontalDivider()
            val row = data?.rows?.firstOrNull { it.asset == asset }
            val open = expanded == asset
            if (data == null) {
                Row(Modifier.fillMaxWidth().heightIn(min = 66.dp).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                    Image(painterResource(asset.icon), null, Modifier.size(33.dp))
                    Title(asset.ticker, 18, Modifier.weight(1f))
                    Box(Modifier.size(84.dp, 16.dp).background(Muted.copy(alpha = 0.18f), CircleShape))
                }
            } else {
                Box(Modifier.fillMaxWidth().clickable(enabled = row != null, role = Role.Button,
                    onClickLabel = if (open) "Hide chart" else "Show chart and practice options") {
                    expanded = if (open) null else asset
                }.padding(horizontal = 14.dp, vertical = 10.dp)) {
                    PulseRow(asset, row, board.lens, sparkline = !open, arrow = when {
                        row == null -> null
                        open -> Icons.Default.KeyboardArrowUp
                        else -> Icons.Default.KeyboardArrowDown
                    })
                }
                if (open && row != null) {
                    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp).padding(bottom = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        PulseChart(row, Modifier.fillMaxWidth().height(125.dp), detailed = true)
                        Text("Low ${row.low.price}    High ${row.high.price}", fontWeight = FontWeight.Bold, fontSize = 14.sp)
                        Text(board.lens.explanation, fontSize = 14.sp, lineHeight = 19.sp, color = Muted)
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            CoachButton("Ask Swappy", Aqua, Modifier.weight(1f)) {
                                followUp(PulseQuery(listOf(asset), board.period, board.lens))
                            }
                            CoachButton("1W backtest", Pink, Modifier.weight(1f)) { backtest(asset) }
                        }
                        CoachButton("Research ${asset.ticker}", Mint, Modifier.fillMaxWidth(), Icons.Default.Search) { research(asset) }
                    }
                }
            }
        }
    }
    if (data != null) {
        if (data.rows.size < board.assets.size) Action("Retry missing prices", Pink) { retry++ }
        data.checked?.let {
            Text("Coinbase at ${boardClock.format(it)}. Tap a market to explore.", color = Muted, fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

@Composable
private fun BoardLens(board: MarketBoard, change: (MarketBoard) -> Unit) {
    CoachChoices(PulseLens.entries.map { it.label }, board.lens.ordinal) { change(board.copy(lens = PulseLens.entries[it])) }
}

@Composable
private fun BoardWindow(board: MarketBoard, change: (MarketBoard) -> Unit) {
    Box(Modifier.width(122.dp)) {
        CoachChoices(listOf("1D", "1W"), if (board.period == PulsePeriod.Day) 0 else 1) {
            change(board.copy(period = if (it == 0) PulsePeriod.Day else PulsePeriod.Week))
        }
    }
}

@Composable
internal fun BoardEditor(
    library: BoardLibrary, original: SavedBoard?, initial: MarketBoard,
    cancel: () -> Unit, commit: (SavedBoard?, BoardLibrary) -> Boolean
) {
    var draft by remember { mutableStateOf(initial) }
    var name by remember { mutableStateOf(original?.name ?: initial.title) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val issue = library.issue(name.trim(), original)
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = cancel) { Icon(Icons.Default.Close, "Cancel board changes") }
        Title(if (original == null) "New board" else "Edit board", 21, Modifier.weight(1f).semantics { heading() })
        TextButton(enabled = draft.valid && issue == null, onClick = {
            val entry = SavedBoard(name.trim(), draft)
            library.saving(entry, original)?.let { failed = !commit(entry, it) }
        }) { Text("Save", fontFamily = Display, fontWeight = FontWeight.Bold, fontSize = 18.sp) }
    }
    Column(Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)
        .padding(top = 6.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("Board name") },
            isError = issue != null, singleLine = true, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            modifier = Modifier.fillMaxWidth())
        if (issue != null) Text(issue, fontSize = 14.sp, color = Red)
        Title("Markets", 19)
        PulseQuery.supported.chunked(3).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                row.forEach { asset ->
                    val on = asset in draft.assets
                    Row(Modifier.weight(1f).sticker(if (on) Lime else Color.White, 14, 2)
                        .toggleable(on, role = Role.Checkbox) { select ->
                            val automatic = original == null && name == draft.title
                            draft = draft.copy(assets = if (select) draft.assets + asset else draft.assets - asset)
                            if (automatic) name = draft.title
                        }.heightIn(min = 48.dp).padding(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically) {
                        Image(painterResource(asset.icon), null, Modifier.size(21.dp))
                        Title(asset.ticker, 15)
                        if (on) Icon(Icons.Default.Check, null, Modifier.size(15.dp))
                    }
                }
            }
        }
        Text(if (draft.assets.isEmpty()) "Choose at least one market." else "Markets appear in the order you select them.",
            color = if (draft.assets.isEmpty()) Red else Muted, fontSize = 13.sp, lineHeight = 18.sp)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Title("Price window", 19, Modifier.weight(1f))
            BoardWindow(draft) { draft = it }
        }
        BoardLens(draft) { draft = it }
        Title("Market intel", 19)
        Column(Modifier.fillMaxWidth().sticker(Color.White, 18, 3).padding(horizontal = 14.dp, vertical = 5.dp)) {
            BoardSection.entries.forEach { section ->
                val on = section in draft.sections
                Row(Modifier.fillMaxWidth().toggleable(on, role = Role.Switch) { select ->
                    val sections = if (select) draft.sections + section else draft.sections - section
                    draft = draft.copy(sections = sections, intelFirst = sections.isNotEmpty() && draft.intelFirst)
                }.heightIn(min = 58.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(section.title, fontWeight = FontWeight.Bold)
                        Text(section.source, fontSize = 13.sp, lineHeight = 16.sp, color = Muted)
                    }
                    Switch(checked = on, onCheckedChange = null)
                }
                HorizontalDivider()
            }
            Row(Modifier.fillMaxWidth().toggleable(draft.intelFirst, enabled = draft.sections.isNotEmpty(), role = Role.Switch) {
                draft = draft.copy(intelFirst = it)
            }.heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Show intel first", Modifier.weight(1f))
                Switch(checked = draft.intelFirst, enabled = draft.sections.isNotEmpty(), onCheckedChange = null)
            }
        }
        Text("Saved on this device, without the request or market data.", fontSize = 13.sp, lineHeight = 18.sp, color = Muted)
        if (failed) Text("Boards changed. Close and reopen Swappy Boards to reload them.", color = Red)
        if (original != null) TextButton(onClick = { deleting = true }) { Text("Delete board", color = Red) }
    }
    if (deleting && original != null) AlertDialog(onDismissRequest = { deleting = false },
        title = { Title("Delete this board?", 20) }, text = { Text("This removes only the saved layout.") },
        confirmButton = {
            TextButton(onClick = {
                deleting = false
                failed = !commit(null, library.removing(original))
            }) { Text("Delete", color = Red) }
        }, dismissButton = { TextButton(onClick = { deleting = false }) { Text("Cancel") } })
}
