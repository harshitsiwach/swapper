package com.swapper.android

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.compose.ui.zIndex
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import kotlinx.coroutines.delay
import java.time.Instant
import java.util.Locale

class MainActivity : ComponentActivity() {
    private val model by viewModels<SwapModel>()
    private val guide by lazy { getSharedPreferences("swapper.guide", MODE_PRIVATE) }
    private var welcome by mutableStateOf(false)

    // Check local state before creating the model, which starts a live quote.
    private fun firstVisit(): Boolean {
        if (intent.data != null || intent.action == Intent.ACTION_VIEW || guide.contains("seen.v1")) return false
        val app = application as SwapperApplication
        if (!app.orders.readable || app.orders.orders.value.isNotEmpty() || app.evm.hasSavedConnection) return false
        if (getSharedPreferences("pairs", MODE_PRIVATE).all.isNotEmpty() ||
            getSharedPreferences(PaperBook.KEY, MODE_PRIVATE).contains(PaperBook.KEY) ||
            noBackupFilesDir.list()?.none { it == strategyFile || it.startsWith("perps-") } != true) return false
        GasTracker.restore(this)
        PriceTracker.restore(this)
        return GasTracker.watches.value.isEmpty() && PriceTracker.watches.value.isEmpty() && !BriefReminder.enabled(this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val sender = ActivityResultSender(this)
        welcome = firstVisit()
        setContent {
            var appearance by remember { mutableStateOf(Appearance.read(this)) }
            val dark = appearance.dark(isSystemInDarkTheme())
            LaunchedEffect(dark) {
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = !dark
                    isAppearanceLightNavigationBars = !dark
                }
            }
            if (!welcome && model.viewingOrders) DisposableEffect(window) {
                val secure = WindowManager.LayoutParams.FLAG_SECURE
                val alreadySecure = window.attributes.flags and secure != 0
                window.addFlags(secure)
                onDispose { if (!alreadySecure) window.clearFlags(secure) }
            }
            if (!welcome) LaunchedEffect(model.book) {
                model.book.orders.collect { OrderWidget.update(this@MainActivity, model.book) }
            }
            SwapperTheme(dark) {
                if (welcome) SwapGuide(replay = false) {
                    guide.edit { putBoolean("seen.v1", true) }
                    welcome = false
                } else Swapper(model, sender, appearance) {
                    it.save(this)
                    appearance = it
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_VIEW) {
            setIntent(intent)
            if (!welcome) model.showingIntro = false
            welcome = false
        }
    }

    override fun onResume() {
        super.onResume()
        if (welcome) return
        model.expire()
        if (!model.showingIntro && !model.showingSwappy && model.privy?.accounts == null) model.evm.refresh()
    }

    override fun onPause() {
        if (!welcome) model.pausePrivyReview()
        super.onPause()
    }
}

@Composable
internal fun Modifier.sticker(color: Color, radius: Int = 18, shadow: Int = 3): Modifier {
    val palette = SwapperPalette
    val shape = RoundedCornerShape(radius.dp)
    return drawBehind {
        val shift = shadow.dp.toPx()
        drawRoundRect(palette.shadow, Offset(shift, shift), size, CornerRadius(radius.dp.toPx()))
    }.clip(shape).background(color).border(1.75.dp, palette.edge, shape)
}

@Composable
internal fun PaperBackground() {
    val palette = SwapperPalette
    Canvas(Modifier.fillMaxSize().background(Paper)) {
        drawRect(Brush.linearGradient(listOf(palette.gold.copy(alpha = 0.23f), Color.Transparent,
            palette.mint.copy(alpha = 0.25f))))
        val gap = 24.dp.toPx()
        for (i in 0..(size.width / gap).toInt()) for (j in 0..(size.height / gap).toInt()) {
            drawCircle(palette.ink.copy(alpha = 0.07f), 1.dp.toPx(), Offset(i * gap, j * gap))
        }
    }
}

@Composable
internal fun Title(text: String, size: Int, modifier: Modifier = Modifier, color: Color = Ink) {
    Text(text, modifier, color = color, fontSize = size.sp, fontWeight = FontWeight.ExtraBold,
        fontFamily = Display, lineHeight = (size + 5).sp, letterSpacing = (-size * 0.025f).sp)
}

@Composable
internal fun Action(text: String, color: Color = BrandGold, enabled: Boolean = true, onClick: () -> Unit) {
    val foreground = if (!enabled) Muted else if (color == BrandGold) BrandInk else Ink
    Row(Modifier.fillMaxWidth().sticker(if (enabled) color else SwapperPalette.well, 15, 2)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .heightIn(min = 56.dp).padding(10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        Title(text, 18, Modifier.weight(1f, fill = false), foreground)
        if (enabled) Icon(Icons.AutoMirrored.Filled.ArrowForward, null, tint = foreground)
    }
}

private enum class Sheet { Send, Receive, Saved, Wallet, Gas }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Swapper(model: SwapModel, sender: ActivityResultSender, appearance: Appearance, select: (Appearance) -> Unit) {
    val focus = LocalFocusManager.current
    var modal by rememberSaveable { mutableStateOf<Sheet?>(null) }
    var desk by remember { mutableStateOf(false) }
    var radar by rememberSaveable { mutableStateOf(false) }
    val scroll = rememberScrollState()
    if (model.showingSwappy && radar) {
        val orders by model.book.orders.collectAsState()
        PaperBackground()
        MemeRadarSheet(close = {
            radar = false
            model.closeSwappy()
        }, trackingPaused = orders.any { !it.order.status.terminal })
        return
    }
    if (model.showingSwappy && desk) {
        PerpsPanel(PerpMode.Paper, model.privy, model.externalWallet) {
            desk = false
            model.closeSwappy()
        }
        return
    }
    val pair = model.pair
    val evm = model.evm
    val active = evm.session?.selected
    val embedded = model.privy?.accounts
    val saved = pair in model.saved
    WatchGas(modal == Sheet.Gas)
    WatchPrices()
    WatchOrders(model)
    if (model.showingIntro) {
        SwapGuide(replay = true) { model.showingIntro = false }
        return
    }
    fun open(sheet: Sheet) {
        focus.clearFocus()
        modal = sheet
    }
    if (model.viewingOrders) {
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        OrderPanel(model, model.deposits, openWallet = { open(Sheet.Wallet) }) { review ->
            model.approveDeposit(review, sender, lifecycle)
        }
    } else if (model.showingSwappy) {
        SwappyPanel(model, close = { model.closeSwappy() }, apply = model::closeSwappy)
        return
    } else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        PaperBackground()
        Column(Modifier.widthIn(max = 540.dp).fillMaxWidth().safeDrawingPadding().imePadding()
            .verticalScroll(scroll).padding(start = 14.dp, end = 16.dp, top = 10.dp, bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Wordmark(Modifier.weight(1f))
                AppearanceMenu(appearance, select)
                Row(Modifier.clip(RoundedCornerShape(14.dp)).background(CardFill)
                    .border(1.dp, SwapperPalette.line, RoundedCornerShape(14.dp))
                    .clickable(role = Role.Button) { open(Sheet.Wallet) }
                    .heightIn(min = 48.dp).padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val both = active != null && model.address != null
                    val address = active?.address ?: model.address
                    val icon = active?.chain?.token?.badge ?: if (model.address != null) R.drawable.tokensol else null
                    if (icon != null && !both) Image(painterResource(icon), null, Modifier.size(20.dp))
                    else Box(Modifier.size(width = 32.dp, height = 20.dp)) {
                        Image(painterResource(R.drawable.networkethereum), null, Modifier.size(20.dp))
                        Image(painterResource(R.drawable.networksolana), null, Modifier.align(Alignment.CenterEnd).size(20.dp))
                    }
                    Title(when {
                        embedded != null -> "Privy"
                        both -> "2 wallets"
                        address != null -> address.take(4) + "..." + address.takeLast(4)
                        evm.pending || model.connecting || model.privy?.progress != null -> "Connecting"
                        else -> "Connect"
                    }, 15)
                }
            }
            Column(Modifier.fillMaxWidth().sticker(CardFill, 24, 3)
                .padding(start = 12.dp, end = 12.dp, top = 8.dp, bottom = 15.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Title("Swap", 28, Modifier.padding(start = 4.dp).weight(1f))
                    TextButton(modifier = Modifier.background(SwapperPalette.receive, RoundedCornerShape(12.dp)),
                        onClick = {
                            focus.clearFocus()
                            model.openSwappy()
                            radar = model.showingSwappy
                        }) { Title("Meme Radar", 14) }
                    TextButton(onClick = { open(Sheet.Saved) }) {
                        Title(if (model.saved.isEmpty()) "Pairs" else "Pairs (${model.saved.size})", 15)
                        Icon(Icons.Default.ArrowDropDown, null)
                    }
                    IconButton(onClick = model::bookmark) {
                        Icon(Icons.Default.Star, if (saved) "Unsave pair" else "Save pair",
                            tint = if (saved) SwapperPalette.favorite else Muted)
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy((-20).dp)) {
                    Column(Modifier.fillMaxWidth().background(SwapperPalette.well, RoundedCornerShape(18.dp))
                        .padding(start = 13.dp, end = 13.dp, top = 14.dp, bottom = 23.dp)) {
                        Title("You send", 15)
                        AmountLine(model.input, pair.from, onPick = { open(Sheet.Send) },
                            edit = { model.edit(it) })
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            pair.from.presets.forEach { preset ->
                                val selected = model.amount == preset
                                Box(Modifier.weight(1f).clickable(role = Role.Button) {
                                    focus.clearFocus()
                                    model.edit(preset, typing = false)
                                }.heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
                                    Text(preset, Modifier.fillMaxWidth()
                                        .background(if (selected) BrandGold else CardFill, RoundedCornerShape(10.dp))
                                        .padding(vertical = 6.dp), textAlign = TextAlign.Center,
                                        color = if (selected) BrandInk else Ink,
                                        fontWeight = FontWeight.Bold, fontSize = 14.sp)
                                }
                            }
                        }
                    }
                    Box(Modifier.align(Alignment.CenterHorizontally).zIndex(1f)
                        .size(48.dp).sticker(CardFill, 14, 1).clickable(role = Role.Button, onClickLabel = "Reverse pair") {
                            focus.clearFocus()
                            model.choose(SwapPair(pair.to, pair.from))
                        }, contentAlignment = Alignment.Center) {
                        Row(Modifier.semantics { contentDescription = "Reverse pair" },
                            horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.rotate(-90f).size(20.dp))
                            Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.rotate(90f).size(20.dp))
                        }
                    }
                    Column(Modifier.fillMaxWidth().background(SwapperPalette.receive, RoundedCornerShape(18.dp))
                        .padding(start = 13.dp, end = 13.dp, top = 24.dp, bottom = 14.dp)) {
                        Title("You receive", 15)
                        AmountLine(model.quote?.output.orEmpty(), pair.to, onPick = { open(Sheet.Receive) })
                        Text("Estimated after route costs", fontSize = 13.sp, color = Muted)
                    }
                }
                val quote = model.quote
                // Keep the shortcuts below the review action stationary as the quote loads.
                Column(Modifier.fillMaxWidth().heightIn(min = 115.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    when {
                        model.loading -> {
                            Spacer(Modifier.fillMaxWidth().height(51.dp).background(SwapperPalette.well, RoundedCornerShape(12.dp)))
                            Busy("Finding a route...")
                        }
                        model.error != null -> {
                            Text(model.error.orEmpty(), color = Red)
                            Action("Retry quote") { model.fetch() }
                        }
                        quote == null -> Text(if (model.input.isEmpty()) "Enter an amount to see a quote."
                            else "Enter a positive amount with up to ${pair.from.decimals} decimal places.",
                            color = if (model.input.isEmpty()) Muted else Red)
                        else -> {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Route(quote, modifier = Modifier.weight(1f))
                                IconButton(onClick = { model.fetch() }) { Icon(Icons.Default.Refresh, "Refresh quote") }
                            }
                            Action("Review best route") { focus.clearFocus(); model.fetch(optimal = true) }
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(Modifier.weight(1f).clip(RoundedCornerShape(14.dp)).background(Mint)
                    .clickable(role = Role.Button) { focus.clearFocus(); model.openSwappy() }
                    .heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
                    Image(painterResource(R.drawable.swappyhello), null, Modifier.size(34.dp))
                    Title("Ask Swappy", 15)
                }
                TextButton(modifier = Modifier.weight(1f).background(CardFill, RoundedCornerShape(14.dp))
                    .border(1.dp, SwapperPalette.line, RoundedCornerShape(14.dp)), onClick = {
                    focus.clearFocus()
                    model.openSwappy()
                    desk = model.showingSwappy
                }) { Title("Perps", 15) }
            }
            OrdersShortcut(model) {
                focus.clearFocus()
                model.openOrders()
            }
            Text("Rift estimates can change. Review an order before depositing.",
                fontSize = 13.sp, lineHeight = 18.sp, color = Muted)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = { open(Sheet.Gas) }) { Title("Gas tracker", 14) }
                TextButton(onClick = { focus.clearFocus(); model.showingIntro = true },
                    enabled = !evm.pending && !evm.restoring && !model.connecting && model.privy?.progress == null) {
                    Text("Replay intro", fontWeight = FontWeight.Bold)
                }
            }
        }
    }
    if (modal != null || model.reviewing) {
        val close = {
            if (modal == Sheet.Wallet) model.stopWalletRequest()
            if (model.reviewing) model.closeReview() else modal = null
        }
        ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
            properties = ModalBottomSheetProperties(securePolicy =
                if (model.reviewing || modal == Sheet.Wallet) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit),
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true,
                confirmValueChange = { !model.creating || it != SheetValue.Hidden })) {
            Column(Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState())
                .padding(start = 21.dp, end = 24.dp, bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Title(when (modal) {
                        Sheet.Send -> "Send token"
                        Sheet.Receive -> "Receive token"
                        Sheet.Wallet -> if (active == null && model.address == null && embedded == null) "Connect wallet" else "Your wallets"
                        Sheet.Gas -> "Gas tracker"
                        Sheet.Saved -> "Saved pairs"
                        null -> "Route review"
                    }, 26, Modifier.weight(1f))
                    IconButton(onClick = close, enabled = !model.creating) { Icon(Icons.Default.Close, "Close") }
                }
                when (modal) {
                    Sheet.Gas -> GasPanel()
                    Sheet.Send, Sheet.Receive -> {
                        val sending = modal == Sheet.Send
                        val other = if (sending) pair.to else pair.from
                        Asset.entries.filter { it != other }.forEach { asset ->
                            Row(Modifier.fillMaxWidth().sticker(if (asset == (if (sending) pair.from else pair.to)) Mint
                                else CardFill, 16).clickable(role = Role.Button) {
                                model.choose(if (sending) SwapPair(asset, other) else SwapPair(other, asset))
                                close()
                            }.padding(12.dp), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Token(asset)
                                Title(asset.ticker, 18)
                                Spacer(Modifier.weight(1f))
                                Text(asset.network)
                            }
                        }
                    }
                    Sheet.Saved -> {
                        if (model.recent.isNotEmpty()) {
                            Title("Repeat a quote", 20)
                            Text("Reviews from this session only. Tap for a fresh estimate.", color = Muted)
                            model.recent.forEach { draft ->
                                val (from, to) = draft.pair
                                Column(Modifier.fillMaxWidth().sticker(Mint).clickable(role = Role.Button) {
                                    model.applyDraft(draft)
                                    close()
                                }.padding(14.dp)) {
                                    Title("${draft.amount} ${from.ticker} to ${to.ticker}", 17)
                                    Text("${from.network} to ${to.network}", fontSize = 13.sp)
                                }
                            }
                            Title("Starred pairs", 20)
                        }
                        if (model.saved.isEmpty()) Text("Tap the star to save a pair. Amounts are never saved.")
                        model.saved.forEach { item ->
                            Row(Modifier.fillMaxWidth().sticker(CardFill).clickable(role = Role.Button) {
                                model.choose(item)
                                close()
                            }.padding(14.dp), verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                Token(item.from)
                                Column(Modifier.weight(1f)) {
                                    Title("${item.from.ticker} to ${item.to.ticker}", 18)
                                    Text("${item.from.network} to ${item.to.network}", fontSize = 13.sp)
                                }
                                Token(item.to)
                            }
                        }
                    }
                    Sheet.Wallet -> WalletPanel(model, sender)
                    null -> {
                        if (model.loading) Busy("Comparing all routes...")
                        model.error?.let {
                            Text(it, color = Red)
                            Action("Retry review", enabled = !model.creating) { model.fetch(optimal = true) }
                        }
                        model.quote?.takeIf { it.optimal }?.let { result ->
                            Title("${result.amount} ${pair.from.ticker} on ${pair.from.network}", 18)
                            Title("~${result.output} ${pair.to.ticker} on ${pair.to.network}", 22)
                            Route(result, reviewing = true)
                            RateComparison(result)
                            Text("Rift execution cost: ${result.cost} ${pair.to.ticker} (included). Wallet network fees are separate.")
                            ExplainQuoteButton(result)
                            OrderForm(result, model)
                            TextButton(onClick = close, enabled = !model.creating, modifier = Modifier.fillMaxWidth()) {
                                Title("Back to swap", 17)
                            }
                        }
                        model.creationProblem?.let { Text(it, color = Red) }
                    }
                }
            }
        }
    }
}

@Composable
private fun AmountLine(value: String, asset: Asset, onPick: () -> Unit, edit: ((String) -> Unit)? = null) {
    val focus = LocalFocusManager.current
    val display = if (edit == null) shortEstimate(value) else value
    Row(Modifier.padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val style = TextStyle(fontSize = when {
            display.length > 9 -> 21.sp
            display.length > 6 -> 26.sp
            else -> 36.sp
        }, fontFamily = Display, fontWeight = FontWeight.ExtraBold, letterSpacing = (-0.8).sp,
            fontFeatureSettings = "tnum", color = Ink)
        if (edit != null) {
            BasicTextField(value, onValueChange = edit, modifier = Modifier.weight(1f)
                .semantics { contentDescription = "Send amount in ${asset.ticker}" }, textStyle = style,
                singleLine = true, cursorBrush = SolidColor(Ink),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                decorationBox = { field ->
                    Box(Modifier.heightIn(min = 52.dp), contentAlignment = Alignment.CenterStart) {
                        if (value.isEmpty()) Text("0.00", style = style, color = Muted)
                        field()
                    }
                })
        } else Text(display.ifEmpty { "--" }, Modifier.weight(1f).horizontalScroll(rememberScrollState())
            .semantics { contentDescription = value.ifEmpty { "No quote" } }, style = style, maxLines = 1)
        Row(Modifier.clip(RoundedCornerShape(15.dp)).background(CardFill)
            .border(1.dp, SwapperPalette.line, RoundedCornerShape(15.dp)).clickable(role = Role.Button, onClick = onPick)
            .heightIn(min = 56.dp).padding(horizontal = 7.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Token(asset)
            Column {
                Title(asset.ticker, 18)
                Text(asset.network, fontSize = 12.sp, lineHeight = 15.sp, color = Muted)
            }
            Icon(Icons.Default.ArrowDropDown, if (edit == null) "Select receiving token" else "Select sending token",
                Modifier.size(18.dp))
        }
    }
}

@Composable
internal fun Token(asset: Asset) {
    Box(Modifier.size(36.dp)) {
        Image(painterResource(asset.icon), null, Modifier.size(33.dp))
        if (asset != Asset.Bitcoin && asset != Asset.Sol && asset != Asset.Bnb) {
            Image(painterResource(asset.badge), null, Modifier.align(Alignment.BottomEnd)
                .size(16.dp).clip(CircleShape).background(Color.White).border(1.dp, Ink, CircleShape).padding(2.dp))
        }
    }
}

@Composable
internal fun Busy(label: String) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)) {
        CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 3.dp)
        Title(label, 17)
    }
}

@Composable
private fun Route(quote: Quote, modifier: Modifier = Modifier, reviewing: Boolean = false) {
    var expanded by remember(quote) { mutableStateOf(reviewing) }
    Column(if (reviewing) modifier.fillMaxWidth().sticker(CardFill, 17).padding(horizontal = 13.dp, vertical = 5.dp)
        else modifier) {
        Row(Modifier.fillMaxWidth().heightIn(min = 51.dp).clickable(role = Role.Button) { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                quote.hops.take(3).forEach { VenueIcon(it.venue) }
            }
            Title(if (expanded) "Hide route" else "Route details", 14, Modifier.weight(1f))
            Countdown(quote.expires)
            Icon(Icons.Default.ArrowDropDown, null, Modifier.rotate(if (expanded) 180f else 0f))
        }
        if (expanded) {
            if (quote.hops.isEmpty()) Text("Direct delivery", Modifier.padding(bottom = 12.dp))
            quote.hops.forEach { hop ->
                Row(Modifier.fillMaxWidth().padding(vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    VenueIcon(hop.venue)
                    Column(Modifier.weight(1f)) {
                        Title(hop.venue.split('_').joinToString(" ") { it.replaceFirstChar(Char::uppercase) }, 16)
                        Text("${hop.from} to ${hop.to}", fontSize = 13.sp, color = Muted)
                        Text("Out: ${hop.output}", fontFamily = FontFamily.Monospace,
                            fontSize = 12.sp, overflow = TextOverflow.Visible)
                    }
                }
            }
        }
    }
}

@Composable
private fun Countdown(expiry: Instant) {
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(expiry) {
        while (now < expiry) { delay(1000); now = Instant.now() }
    }
    val left = (expiry.epochSecond - now.epochSecond).coerceAtLeast(0)
    Text(String.format(Locale.ROOT, "%d:%02d", left / 60, left % 60), color = Muted,
        fontSize = 14.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
}

@Composable
internal fun VenueIcon(venue: String) {
    val id = when (venue.substringBefore('_')) {
        "aave" -> R.drawable.venueaave
        "across" -> R.drawable.venueacross
        "cctp" -> R.drawable.venuecctp
        "chainflip" -> R.drawable.venuechainflip
        "cowswap" -> R.drawable.venuecowswap
        "dflow" -> R.drawable.venuedflow
        "euler" -> R.drawable.venueeuler
        "flytrade" -> R.drawable.venuefly
        "frax", "fraxswap" -> R.drawable.venuefrax
        "hyperliquid" -> R.drawable.networkhyperliquid
        "jupiter" -> R.drawable.venuejupiter
        "kamino" -> R.drawable.venuekamino
        "kyberswap" -> R.drawable.venuekyberswap
        "layerswap" -> R.drawable.venuelayerswap
        "layerzero" -> R.drawable.venuelayerzero
        "lifi" -> R.drawable.venuelifi
        "mayan" -> R.drawable.venuemayan
        "meteora" -> R.drawable.venuemeteora
        "metric" -> R.drawable.venuemetric
        "morpho" -> R.drawable.venuemorpho
        "near" -> R.drawable.venuenear
        "nordstern" -> R.drawable.venuenordstern
        "okx" -> R.drawable.venueokx
        "orca" -> R.drawable.venueorca
        "pump" -> R.drawable.venuepump
        "raydium" -> R.drawable.venueraydium
        "relay" -> R.drawable.venuerelay
        "rift" -> R.drawable.venuerift
        "titan" -> R.drawable.venuetitan
        "transit" -> R.drawable.venuetransit
        "tydro" -> R.drawable.venuetydro
        "ultrayield" -> R.drawable.venueultrayield
        "uniswap" -> R.drawable.venueuniswap
        "unit" -> R.drawable.venueunit
        "velora" -> R.drawable.venuevelora
        "xstocks" -> R.drawable.venuexstocks
        else -> null
    }
    Box(Modifier.size(30.dp).clip(CircleShape).background(Paper).border(1.dp, Ink, CircleShape),
        contentAlignment = Alignment.Center) {
        if (id != null) Image(painterResource(id), null, Modifier.fillMaxSize())
        else Title(venue.take(1).uppercase(), 15)
    }
}
