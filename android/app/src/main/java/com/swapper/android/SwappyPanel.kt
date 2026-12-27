package com.swapper.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

private sealed interface Reply {
    data object Memory : Reply
    data object Brief : Reply
    data object Launch : Reply
    data object Radar : Reply
    data object Tools : Reply
    data object Limits : Reply
    data object About : Reply
    data object Voice : Reply
    data class Insight(val question: SwappyQuestion) : Reply
    data class Help(val message: String) : Reply
    data class Ready(val draft: SwapDraft, val engine: String) : Reply
    data class Pulse(val query: PulseQuery, val engine: String) : Reply
    data class Practice(val lesson: TradeLesson, val engine: String, val trade: PracticeTrade = PracticeTrade()) : Reply
    data class Lab(val query: LabQuery) : Reply
    data class Research(val query: ResearchQuery) : Reply
    data class Boards(val board: MarketBoard?, val engine: String) : Reply
    data class Price(val preview: CoachAction.Price) : Reply
    data class Gas(val preview: CoachAction.Gas) : Reply
}

private val examples = listOf(
    "Swap 0.1 ETH on Ethereum to USDC on Base",
    "Swap 1 SOL on Solana to BTC on Bitcoin",
    "Swap 0.002 BTC on Bitcoin to ETH on Arbitrum",
    "Swap 25 USDC on Base to ETH on Ethereum",
    "Swap 0.5 SOL on Solana to USDC on Arbitrum",
    "Swap 0.01 ETH on Base to BTC on Bitcoin"
)

private val questions = listOf(
    "Compare BTC and SOL this week",
    "Alert me when ETH falls below $2,000",
    "Base gas below 1 gwei"
)

@Composable
internal fun CoachButton(text: String, color: Color, modifier: Modifier, icon: ImageVector? = null,
                         enabled: Boolean = true, onClick: () -> Unit) {
    Row(modifier.sticker(color, 16).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .heightIn(min = 48.dp).padding(5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.size(20.dp))
        Title(text, 16)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SwappyPanel(model: SwapModel, close: () -> Unit, apply: (SwapDraft) -> Unit) {
    val context = LocalContext.current
    val orders by model.book.orders.collectAsState()
    var memory by remember(context) { mutableStateOf(SwappyMemory.read(context)) }
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val scroll = rememberScrollState()
    var input by remember { mutableStateOf("") }
    var editing by remember { mutableStateOf(false) }
    var working by remember { mutableStateOf(false) }
    var reply by remember { mutableStateOf<Reply?>(null) }
    var topic by remember { mutableStateOf<SwappyTopic?>(null) }
    var state by remember { mutableStateOf(NanoState.Checking) }
    var first by remember { mutableIntStateOf(0) }
    var desk by remember { mutableStateOf<PerpMode?>(null) }
    var strategies by remember { mutableStateOf<CoachAction.Strategies?>(null) }
    desk?.let {
        PerpsPanel(it, model.privy, model.externalWallet) { desk = null }
        return
    }
    strategies?.let {
        StrategyPanel(it, openPilot = {
            strategies = CoachAction.Strategies(StrategyPage.Agents)
            desk = PerpMode.Autopilot
        }, close = { strategies = null })
        return
    }
    fun openStrategies(request: CoachAction.Strategies) {
        focus.clearFocus()
        reply = null
        strategies = request
    }
    val intelligence by produceState<Result<SwappyIntelligence>?>(null, context) {
        value = withContext(Dispatchers.IO) {
            runCatching {
                val text = context.resources.openRawResource(R.raw.swappy_model).bufferedReader().use { it.readText() }
                requireNotNull(SwappyIntelligence.decode(text))
            }
        }
    }
    val destination = swappyDesk(input)
    val question = remember(input) { SwappyQuestion.parse(input) }
    val coach = remember(input, topic) { CoachRequest.parse(input, topic) }
    val exampleText = topic?.example ?: SwappyRequest.example
    BackHandler(enabled = reply == null, onBack = close)

    fun fill(text: String) {
        focus.clearFocus()
        reply = null
        input = text
        scope.launch { scroll.animateScrollTo(0) }
    }

    fun ready(draft: SwapDraft, engine: String) {
        topic = SwappyTopic.Draft(draft)
        reply = Reply.Ready(draft, engine)
    }

    fun submit() {
        focus.clearFocus()
        working = true
        scope.launch {
            try {
                if (coach != null) {
                    val (action, engine) = Swappy.coach(coach, state)
                    when (action) {
                        CoachAction.Memory -> reply = Reply.Memory
                        CoachAction.Brief -> reply = Reply.Brief
                        CoachAction.Launch -> reply = Reply.Launch
                        CoachAction.Radar -> reply = Reply.Radar
                        CoachAction.Tools -> reply = Reply.Tools
                        CoachAction.Limits -> reply = Reply.Limits
                        is CoachAction.Pulse -> reply = Reply.Pulse(action.query, engine)
                        is CoachAction.Boards -> reply = Reply.Boards(action.board, engine)
                        is CoachAction.Practice -> reply = Reply.Practice(action.lesson, engine, action.trade)
                        is CoachAction.Lab -> reply = Reply.Lab(action.query)
                        is CoachAction.Strategies -> openStrategies(action)
                        is CoachAction.Research -> reply = Reply.Research(action.query)
                        is CoachAction.Price -> reply = Reply.Price(action)
                        is CoachAction.Gas -> reply = Reply.Gas(action)
                        is CoachAction.Resize -> ready(action.draft, engine)
                        is CoachAction.Help -> reply = Reply.Help(action.message)
                    }
                } else {
                    topic = null
                    val (draft, engine) = Swappy.prepare(input, state)
                    ready(draft, engine)
                }
            } catch (error: DraftError) {
                reply = Reply.Help(error.message ?: "Check the amount, tokens and networks.")
            } finally { working = false }
        }
    }

    LaunchedEffect(Unit) {
        do {
            state = withTimeoutOrNull(5_000) { Swappy.status() } ?: NanoState.Local
            if (state == NanoState.Downloading) delay(10_000)
        } while (state == NanoState.Downloading)
    }
    Box(Modifier.fillMaxSize().semantics { paneTitle = "Ask Swappy" }, contentAlignment = Alignment.TopCenter) {
        PaperBackground()
        Column(Modifier.widthIn(max = 540.dp).fillMaxWidth().safeDrawingPadding().imePadding()
            .verticalScroll(scroll).padding(start = 19.dp, end = 22.dp, top = 12.dp, bottom = 26.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = close, modifier = Modifier.size(46.dp).sticker(Paper, 24)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back to swap")
                }
                Text("Swappy", Modifier.weight(1f).padding(start = 12.dp).rotate(-3f),
                    style = TextStyle(fontFamily = Display, fontSize = 29.sp, fontWeight = FontWeight.Bold,
                        color = Ink, shadow = Shadow(Pink, Offset(0f, 5f), 0f)))
                IconButton(onClick = { focus.clearFocus(); reply = Reply.Price(CoachAction.Price(Asset.Bitcoin)) },
                    enabled = !working, modifier = Modifier.size(44.dp).sticker(Paper, 22, 2)) {
                    Icon(Icons.Default.Notifications, "Price alerts")
                }
                Spacer(Modifier.width(10.dp))
                Row(Modifier.heightIn(min = 48.dp).clickable(enabled = !working, role = Role.Button,
                    onClickLabel = "How Swappy works") { focus.clearFocus(); reply = Reply.About },
                    verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.sticker(Mint, 22, 2).padding(horizontal = 11.dp, vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Lock, null, Modifier.size(15.dp))
                        Title("On device", 14)
                    }
                }
            }
            if (orders.any { !it.order.status.terminal }) {
                Text("Order checks are paused. Return to Swap to resume tracking.",
                    Modifier.padding(top = 12.dp), color = Ink, fontSize = 14.sp)
            }
            Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1.25f)) {
                    Title("What can I", 31)
                    Box {
                        Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(0.89f).height(12.dp).rotate(-3f).background(Pink))
                        Title("help with?", 34)
                    }
                }
                val attentive = editing || working
                val tilt by animateFloatAsState(if (attentive) -6f else 0f, label = "Swappy listens")
                Image(painterResource(if (attentive) R.drawable.swappythink else R.drawable.swappyhello),
                    null, Modifier.weight(1f).heightIn(max = 112.dp).aspectRatio(1.2f).rotate(tilt))
            }
            Column(Modifier.fillMaxWidth().sticker(CardFill, 24, 5).padding(horizontal = 17.dp)
                .padding(top = 8.dp, bottom = 18.dp)) {
                Row(Modifier.heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                    val context = topic
                    if (context != null) {
                        Row(Modifier.weight(1f).heightIn(min = 46.dp).clickable(enabled = !working, role = Role.Button,
                            onClickLabel = "Forget topic") { topic = null }, verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Close, "Forget topic", Modifier.size(18.dp))
                            Text(context.label, Modifier.padding(start = 6.dp), fontFamily = FontFamily.Monospace,
                                fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        }
                    } else {
                        Icon(Icons.Default.Edit, null, Modifier.size(16.dp))
                        Text("YOUR REQUEST", Modifier.weight(1f).padding(start = 8.dp), fontFamily = FontFamily.Monospace,
                            fontWeight = FontWeight.Bold, fontSize = 13.sp, letterSpacing = 1.sp)
                    }
                    if (input.isNotEmpty()) IconButton(onClick = { input = "" }, enabled = !working, modifier = Modifier.size(44.dp)) {
                        Icon(Icons.Default.Close, "Clear request", Modifier.size(20.dp))
                    }
                    VoiceButton(enabled = !working) { focus.clearFocus(); reply = Reply.Voice }
                }
                val style = TextStyle(color = Ink, fontFamily = Display, fontSize = 19.sp, lineHeight = 25.sp, fontWeight = FontWeight.Medium)
                BasicTextField(input, { input = it }, enabled = !working, textStyle = style, cursorBrush = SolidColor(Ink),
                    modifier = Modifier.fillMaxWidth().heightIn(min = 66.dp).onFocusChanged { editing = it.isFocused }
                        .semantics { contentDescription = "Swap or question" },
                    minLines = 2, maxLines = 5, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                    decorationBox = { field ->
                        Box {
                            if (input.isEmpty()) Text(exampleText, style = style.copy(color = Muted))
                            field()
                        }
                    })
                Spacer(Modifier.height(10.dp))
                when {
                    working -> Busy("Reading your request...")
                    input.isBlank() -> Action("Use this example", Aqua) { fill(exampleText) }
                    destination != null -> Action(if (destination == PerpMode.Paper) "Open paper perps" else "Open Autopilot", Aqua) {
                        focus.clearFocus()
                        desk = destination
                    }
                    question != null -> Action("Ask Swappy", Aqua) {
                        focus.clearFocus()
                        reply = Reply.Insight(question)
                    }
                    else -> Action(if (coach == null && input.any(Char::isDigit)) "Prepare draft" else "Ask Swappy", Aqua, onClick = ::submit)
                }
            }
            Spacer(Modifier.height(17.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoachButton("Strategy Market", Gold, Modifier.weight(1f), enabled = !working) {
                    openStrategies(CoachAction.Strategies())
                }
                CoachButton("Agent dashboard", Mint, Modifier.weight(1f), enabled = !working) {
                    openStrategies(CoachAction.Strategies(StrategyPage.Agents))
                }
            }
            Spacer(Modifier.height(13.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoachButton("Paper perps", Lime, Modifier.weight(1f), enabled = !working) {
                    focus.clearFocus()
                    desk = PerpMode.Paper
                }
                CoachButton("Autopilot", Aqua, Modifier.weight(1f), enabled = !working) {
                    focus.clearFocus()
                    desk = PerpMode.Autopilot
                }
            }
            Spacer(Modifier.height(13.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoachButton("Daily brief", Gold, Modifier.weight(1f), Icons.Default.DateRange, !working) {
                    focus.clearFocus()
                    reply = Reply.Brief
                }
                CoachButton("Launch replay", Mint, Modifier.weight(1f), enabled = !working) {
                    focus.clearFocus()
                    reply = Reply.Launch
                }
            }
            Spacer(Modifier.height(13.dp))
            Row(Modifier.fillMaxWidth().sticker(Ink).clickable(enabled = !working, role = Role.Button) {
                focus.clearFocus()
                reply = Reply.Boards(null, "Local commands")
            }.padding(horizontal = 14.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Row(horizontalArrangement = Arrangement.spacedBy((-9).dp)) {
                    for (asset in PulseQuery.supported.take(3)) {
                        Image(painterResource(asset.icon), null, Modifier.size(28.dp)
                            .background(Color.White, CircleShape).border(1.5.dp, Ink, CircleShape))
                    }
                }
                Column(Modifier.weight(1f)) {
                    Text("Swappy Boards", fontFamily = Display, fontWeight = FontWeight.Bold, fontSize = 18.sp, color = Paper)
                    Text("Prices, trends & news", fontSize = 13.sp, lineHeight = 17.sp, color = Paper)
                }
                Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(32.dp).background(Gold, CircleShape)
                    .padding(5.dp).rotate(-45f), tint = Ink)
            }
            Row(Modifier.fillMaxWidth().padding(top = 13.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoachButton("Market pulse", Lime, Modifier.weight(1f), Icons.AutoMirrored.Filled.List, !working) {
                    focus.clearFocus()
                    reply = Reply.Pulse(PulseQuery(), "Market overview")
                }
                CoachButton("Meme Radar", Aqua, Modifier.weight(1f), enabled = !working) {
                    focus.clearFocus()
                    reply = Reply.Radar
                }
            }
            Row(Modifier.fillMaxWidth().padding(top = 13.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CoachButton("Practice", Pink, Modifier.weight(1f), Icons.Default.PlayArrow, !working) {
                    focus.clearFocus()
                    reply = Reply.Practice(memory?.next ?: TradeLesson.Costs, "Trade lab")
                }
                CoachButton("Deep research", Aqua, Modifier.weight(1f), enabled = !working) {
                    focus.clearFocus()
                    reply = Reply.Research(ResearchQuery(memory?.favorites?.firstOrNull() ?: Asset.Bitcoin))
                }
            }
            Row(Modifier.fillMaxWidth().padding(top = 13.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                listOf("My portfolio" to SwappyQuestion.Portfolio, "Explain quote" to SwappyQuestion.Explain)
                    .forEach { (title, action) ->
                        CoachButton(title, if (action == SwappyQuestion.Portfolio) Gold else Mint, Modifier.weight(1f), enabled = !working) {
                            focus.clearFocus()
                            reply = Reply.Insight(action)
                        }
                    }
            }
            Spacer(Modifier.height(13.dp))
            Row(Modifier.fillMaxWidth().sticker(CardFill, 16).clickable(enabled = !working, role = Role.Button) {
                focus.clearFocus()
                reply = Reply.Lab(LabQuery())
            }.heightIn(min = 54.dp).padding(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(9.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.Build, null, Modifier.size(19.dp))
                Title("Strategy Lab", 18, Modifier.weight(1f))
                Text("SIM ONLY", Modifier.sticker(Lime, 9, 1).padding(6.dp), fontFamily = FontFamily.Monospace,
                    fontSize = 11.sp, fontWeight = FontWeight.Bold)
                Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(20.dp).rotate(-45f))
            }
            Row(Modifier.fillMaxWidth().padding(top = 13.dp).sticker(Mint, 16, 2)
                .clickable(enabled = !working, role = Role.Button) { focus.clearFocus(); reply = Reply.Memory }
                .heightIn(min = 50.dp).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Lock, null, Modifier.size(18.dp))
                Title("Swappy Memory", 16, Modifier.weight(1f))
                Text(memory?.let { "${it.learned.size}/3 checks" } ?: "Off", fontSize = 13.sp)
                Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(17.dp))
            }
            Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Title("Quick picks", 22, Modifier.weight(1f))
                TextButton(enabled = !working, onClick = { first = (first + 3) % (examples.size + questions.size) }) {
                    Icon(Icons.Default.Refresh, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(5.dp))
                    Title("More", 15)
                }
            }
            Column(Modifier.fillMaxWidth().sticker(CardFill, 21, 4)) {
                repeat(3) { index ->
                    val example = if (first == 0) questions[index] else examples[(first + index) % examples.size]
                    if (index > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = Ink.copy(alpha = 0.18f))
                    val icon = if (first == 0) listOf(Icons.AutoMirrored.Filled.List, Icons.Default.Notifications, Icons.Default.Star)[index] else null
                    QuickPick(example, icon, listOf(Gold, Pink, Aqua)[index], !working) { fill(example) }
                }
            }
            Row(Modifier.padding(top = 20.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Default.Lock, null, Modifier.size(16.dp), tint = Muted)
                Text("Requests stay on device. Charts use Coinbase. Meme Radar uses Jupiter and can check a mint on Solana. Swap quotes send the pair and amount to Rift.",
                    color = Muted, fontSize = 13.sp, lineHeight = 18.sp)
            }
            if (state == NanoState.Downloadable) {
                TextButton(onClick = { reply = Reply.About }, enabled = !working) { Text("Set up Gemini Nano") }
            }
        }
    }
    val response = reply ?: return
    if (response == Reply.Radar) {
        MemeRadarSheet(close = { reply = null }, trackingPaused = orders.any { !it.order.status.terminal })
        return
    }
    if (response == Reply.Brief) {
        BriefSheet(memory ?: SwappyMemory(), state, model, close = { reply = null }) {
            reply = Reply.Boards(it, "Daily brief")
        }
        return
    }
    if (response is Reply.Boards) {
        SwappyBoardSheet(response.board, response.engine, close = { reply = null }) { query ->
            topic = SwappyTopic.Market(query)
            fill(if (query.lens == PulseLens.Dip) "What was its range?" else "What was its biggest dip?")
        }
        return
    }
    if (response is Reply.Research) {
        ResearchSheet(response.query, close = { reply = null }, rememberQuery = {
            topic = if (it.period == PulsePeriod.Day || it.period == PulsePeriod.Week)
                SwappyTopic.Market(PulseQuery(listOf(it.asset), it.period)) else null
        })
        return
    }
    if (response is Reply.Insight) {
        InsightSheet(response.question, model) { reply = null }
        return
    }
    key(response) {
        val sheetScroll = rememberScrollState()
        ModalBottomSheet(onDismissRequest = { reply = null }, containerColor = Paper,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().imePadding().verticalScroll(sheetScroll).padding(horizontal = 22.dp)
                .padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                when (response) {
                    Reply.Limits -> {
                        ReplyHeading("Swappy's limits", "On device. Nothing has run.", R.drawable.swappyhelp)
                        Text("I can't predict prices, promise profits, pick trades or trade for you.",
                            Modifier.fillMaxWidth().sticker(Mint).padding(16.dp))
                        Text("You can lose money trading. Keep money for rent and bills out of trades.")
                        Text("Practice uses virtual funds. Its results don't predict future returns.")
                        Action("Edit request", Aqua) { reply = null }
                    }
                    Reply.Tools -> {
                        ReplyHeading("Swappy tools", "On device. Nothing has run.", R.drawable.swappyhello)
                        if (intelligence == null) Busy("Reading the tool list...")
                        else ToolDirectory(intelligence?.getOrNull()?.tools.orEmpty(), ::fill)
                        Action("Done") { reply = null }
                    }
                    Reply.Launch -> if (intelligence == null) Busy("Reading historical cases...") else
                        LaunchReplayPanel(intelligence?.getOrNull()?.launches.orEmpty(),
                            next = { scope.launch { sheetScroll.scrollTo(0) } }, close = { reply = null })
                    Reply.Memory -> MemoryPanel(memory, { reply = null }) {
                        SwappyMemory.save(context, it)
                        memory = it
                        reply = null
                    }
                    Reply.Voice -> VoicePanel(replacing = input.isNotBlank(), use = ::fill) { reply = null }
                    is Reply.Insight, is Reply.Boards, is Reply.Research, Reply.Brief, Reply.Radar -> Unit
                    is Reply.Pulse -> MarketPulsePanel(response.query, response.engine,
                        rememberQuery = { topic = if (it.assets.size <= 2) SwappyTopic.Market(it) else null },
                        alert = { reply = Reply.Price(CoachAction.Price(it)) }, followUp = ::fill, close = { reply = null })
                    is Reply.Practice -> TradePracticePanel(response.lesson, response.engine, response.trade, learned = { lesson ->
                        SwappyMemory.read(context)?.completed(lesson)?.let {
                            SwappyMemory.save(context, it)
                            memory = it
                        }
                    }) { reply = null }
                    is Reply.Lab -> StrategyLabPanel(response.query, preview = {
                        openStrategies(CoachAction.Strategies(preview = it))
                    }) { reply = null }
                    is Reply.Price -> PricePanel(response.preview)
                    is Reply.Gas -> GasPanel(response.preview)
                    is Reply.Ready -> {
                        ReplyHeading("Draft ready!", "${response.engine} · On device", R.drawable.swappyready)
                        DraftTicket(response.draft)
                        Text("Check both networks and the amount. A quote won't create an order or move funds.", color = Muted)
                        Action("Get live quote") { apply(response.draft) }
                        Row {
                            TextButton(onClick = { reply = null }, modifier = Modifier.weight(1f)) { Title("Edit request", 16) }
                            TextButton(onClick = { fill("") }, modifier = Modifier.weight(1f)) { Title("Change amount", 16) }
                        }
                    }
                    is Reply.Help -> {
                        val hint = remember(input, intelligence) { intelligence?.getOrNull()?.suggest(input) }
                        if (hint == null) {
                            ReplyHeading("One more detail", "No quote requested", R.drawable.swappyhelp)
                            Text(response.message, Modifier.fillMaxWidth().sticker(CardFill).padding(16.dp), fontSize = 17.sp)
                            Action("Edit request", Aqua) { reply = null }
                            if (coach == null && input.any(Char::isDigit)) TextButton(onClick = { fill(SwappyRequest.example) }, modifier = Modifier.fillMaxWidth()) {
                                Title("Use a swap example", 17)
                            } else TextButton(onClick = { reply = Reply.Tools }, modifier = Modifier.fillMaxWidth()) {
                                Title("Browse Swappy tools", 17)
                            }
                        } else {
                            ReplyHeading("Tool suggestion", "On device. Nothing has run.", R.drawable.swappyhello)
                            Title(hint.title, 22)
                            Text(hint.detail)
                            if (hint.command.isNotEmpty()) Action("Use \"${hint.command}\"") { fill(hint.command) }
                            TextButton(onClick = { reply = null }, modifier = Modifier.fillMaxWidth()) { Title("Edit request", 17) }
                        }
                    }
                    Reply.About -> {
                        ReplyHeading("How I work", state.label, R.drawable.swappyhello)
                        TextButton(onClick = { reply = Reply.Tools }, modifier = Modifier.fillMaxWidth()) {
                            Title("Browse Swappy tools", 17)
                        }
                        Text("Try \"Build a weekly board for BTC and SOL with sentiment and news\" or \"What's trending?\". Edit and save a board to keep its layout on this device.")
                        Text("Try “How much SOL do I own?”, “Show my stablecoins”, “Largest network” or “Explain fees”. Answers use app data, not model guesses.")
                        Text("Ask about a market, then “Compare it with BTC” or “Alert me below $50”. Tap the topic to forget it. Closing Swappy clears context.")
                        Text("Try “What if SOL drops 10%?” in Practice. It uses sample prices. On supported devices, AI helps select chart metrics and lessons. Swapper calculates every figure.")
                        Text("Try \"Research SOL this month\" for a report with sources. \"Backtest SMA on BTC\" opens Strategy Lab. Ask \"Where is my swap?\" for your last saved order status.")
                        Text("Copy a rule in Strategy Market, then ask for \"Agent dashboard\" to see paper results since saving. A SWAPPY1 code only previews rules.")
                        Text("For a swap, include an amount, token symbols and their networks. Voice input is optional and stays on device.")
                        Text("Tap “Get live quote” to send only the pair and amount to Rift. I can't access keys, sign or send payments.",
                            Modifier.fillMaxWidth().sticker(Mint).padding(16.dp))
                        if (state == NanoState.Downloadable) TextButton(onClick = {
                            state = NanoState.Downloading
                            scope.launch { state = Swappy.status(download = true) }
                        }) { Text("Download Gemini Nano (uses data and storage)") }
                        Action("Got it") { reply = null }
                    }
                }
                if (response is Reply.Gas || response is Reply.Price || response is Reply.Practice) {
                    TextButton(onClick = { reply = null }, modifier = Modifier.fillMaxWidth()) { Title("Done", 17) }
                }
            }
        }
    }
}

@Composable
private fun ToolDirectory(items: List<SwappyIntelligence.Hint>, fill: (String) -> Unit) {
    if (items.isEmpty()) {
        Text("The tool list is unavailable. Try an example in Ask Swappy.")
        return
    }
    var expanded by remember { mutableStateOf<String?>(null) }
    Text("I can help you research, practice and prepare swaps. I can't place orders, sign or move funds.",
        Modifier.fillMaxWidth().sticker(Mint).padding(16.dp))
    Text("Agents only simulate trades. I can't predict prices or guarantee profits. Never enter a private key or recovery phrase.")
    Text("Using an example only fills the editor. Review it before asking.")
    for (editable in listOf(true, false)) {
        val group = items.filter { it.command.isNotEmpty() == editable }
        val label = if (editable) "Editable commands" else "Guides only"
        Title("$label (${group.size})", 20, Modifier.semantics { heading() })
        Column {
            for (hint in group) {
                val open = expanded == hint.id
                HorizontalDivider()
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .semantics { stateDescription = if (open) "Expanded" else "Collapsed" }
                    .clickable(role = Role.Button) { expanded = if (open) null else hint.id },
                    verticalAlignment = Alignment.CenterVertically) {
                    Title(hint.title, 17, Modifier.weight(1f))
                    Icon(if (open) Icons.Default.KeyboardArrowUp else Icons.Default.KeyboardArrowDown, null)
                }
                if (open) {
                    Text(hint.detail, Modifier.padding(bottom = 12.dp))
                    if (editable) Action("Use \"${hint.command}\"") { fill(hint.command) }
                    Spacer(Modifier.height(16.dp))
                }
            }
        }
    }
}

@Composable
private fun QuickPick(example: String, icon: ImageVector?, accent: Color, enabled: Boolean, choose: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(enabled = enabled, role = Role.Button, onClick = choose)
        .padding(horizontal = 15.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(13.dp)) {
        if (icon != null) {
            Icon(icon, null, Modifier.size(24.dp))
            Title(example, 16, Modifier.weight(1f))
        } else {
            val draft = remember(example) { SwappyRequest(example).fallback() }
            val (from, to) = draft.pair
            Row(horizontalArrangement = Arrangement.spacedBy((-8).dp)) {
                for (asset in listOf(from, to)) Image(painterResource(asset.icon), null, Modifier.size(31.dp)
                    .background(Color.White, CircleShape).border(1.5.dp, Ink, CircleShape))
            }
            Column(Modifier.weight(1f)) {
                Title("${draft.amount} ${from.ticker} → ${to.ticker}", 17)
                Text("${from.network} to ${to.network}", color = Muted, fontSize = 13.sp, lineHeight = 17.sp)
            }
        }
        Box(Modifier.size(30.dp).sticker(accent, 16, 2), contentAlignment = Alignment.Center) {
            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(18.dp).rotate(-45f))
        }
    }
}

@Composable
internal fun ReplyHeading(heading: String, subtitle: String, avatar: Int) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Image(painterResource(avatar), null, Modifier.width(94.dp).aspectRatio(1.2f))
        Column(Modifier.weight(1f)) {
            Title(heading, 26, Modifier.semantics { heading() })
            Text(subtitle, fontSize = 14.sp, color = Muted)
        }
    }
}

@Composable
private fun DraftTicket(draft: SwapDraft) {
    val (from, to) = draft.pair
    Column(Modifier.fillMaxWidth().sticker(CardFill, 22, 4)) {
        for (sending in listOf(true, false)) {
            val asset = if (sending) from else to
            Row(Modifier.fillMaxWidth().background(if (sending) CardFill else Mint).padding(18.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Token(asset)
                Column(Modifier.weight(1f)) {
                    Text("${if (sending) "You send" else "You receive"} · ${asset.network}", fontSize = 14.sp, color = Muted)
                    Title(if (sending) "${draft.amount} ${asset.ticker}" else asset.ticker, 22)
                }
                if (sending) Icon(Icons.AutoMirrored.Filled.ArrowForward, "To",
                    Modifier.size(35.dp).sticker(Pink, 18, 2).padding(6.dp).rotate(90f))
            }
            if (sending) HorizontalDivider(color = Ink, thickness = 1.5.dp)
        }
    }
}
