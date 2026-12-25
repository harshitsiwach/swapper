package com.swapper.android

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.core.content.edit
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.solana.mobilewalletadapter.clientlib.ActivityResultSender
import kotlinx.coroutines.delay
import java.time.Instant
import java.util.Locale

internal val Ink = Color(0xff19191c)
internal val Paper = Color(0xfffff7e1)
internal val Gold = Color(0xffffd22f)
internal val Pink = Color(0xffff69aa)
internal val Mint = Color(0xffccf8eb)
internal val Aqua = Color(0xff63e8d1)
internal val Lime = Color(0xffbaf25a)
internal val Muted = Color(0xff5c5548)
internal val Red = Color(0xffa32432)
@OptIn(ExperimentalTextApi::class)
internal val Display = FontFamily(Font(R.font.fredoka, weight = FontWeight.Bold,
    variationSettings = FontVariation.Settings(FontVariation.weight(670))))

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
        enableEdgeToEdge(SystemBarStyle.light(0, 0), SystemBarStyle.light(0, 0))
        val sender = ActivityResultSender(this)
        welcome = firstVisit()
        setContent {
            if (!welcome && model.viewingOrders) DisposableEffect(window) {
                val secure = WindowManager.LayoutParams.FLAG_SECURE
                val alreadySecure = window.attributes.flags and secure != 0
                window.addFlags(secure)
                onDispose { if (!alreadySecure) window.clearFlags(secure) }
            }
            MaterialTheme(colorScheme = lightColorScheme(primary = Ink, surface = Paper, onSurface = Ink)) {
                if (welcome) SwapGuide(replay = false) {
                    guide.edit { putBoolean("seen.v1", true) }
                    welcome = false
                } else Swapper(model, sender)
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

internal fun Modifier.sticker(color: Color, radius: Int = 18, shadow: Int = 3): Modifier {
    val shape = RoundedCornerShape(radius.dp)
    return drawBehind {
        val shift = shadow.dp.toPx()
        drawRoundRect(Ink, Offset(shift, shift), size, CornerRadius(radius.dp.toPx()))
    }.clip(shape).background(color).border(2.dp, Ink, shape)
}

@Composable
internal fun PaperBackground() {
    Canvas(Modifier.fillMaxSize().background(Paper)) {
        val sun = Path().apply {
            lineTo(size.width, 0f)
            lineTo(size.width, 288.dp.toPx())
            lineTo(0f, 352.dp.toPx())
            close()
        }
        drawPath(sun, Brush.verticalGradient(listOf(Gold, Color(0xffffe375)), endY = 340.dp.toPx()))
        drawPath(sun, Ink, style = Stroke(2.dp.toPx()))
        val gap = 12.dp.toPx()
        for (i in 0..(size.width / gap).toInt()) for (j in 0..(size.height / gap).toInt()) {
            drawCircle(Ink.copy(alpha = 0.12f), 0.9.dp.toPx(), Offset((i + (j % 2) * 0.5f) * gap, j * gap))
        }
    }
}

@Composable
internal fun Title(text: String, size: Int, modifier: Modifier = Modifier) {
    Text(text, modifier, color = Ink, fontSize = size.sp, fontWeight = FontWeight.Bold,
        fontFamily = Display, lineHeight = (size + 4).sp)
}

@Composable
internal fun Action(text: String, color: Color = Gold, enabled: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().sticker(if (enabled) color else Color(0xffe5dfce))
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .heightIn(min = 56.dp).padding(10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        Title(text, 20, Modifier.weight(1f, fill = false))
        if (enabled) Icon(Icons.AutoMirrored.Filled.ArrowForward, null)
    }
}

private enum class Sheet { Send, Receive, Saved, Wallet, Gas }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Swapper(model: SwapModel, sender: ActivityResultSender) {
    val focus = LocalFocusManager.current
    var modal by rememberSaveable { mutableStateOf<Sheet?>(null) }
    var desk by remember { mutableStateOf(false) }
    val scroll = rememberScrollState()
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
            .verticalScroll(scroll).padding(start = 18.dp, end = 21.dp, top = 14.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(15.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Swapper", Modifier.weight(1f).rotate(-3f), style = TextStyle(color = Ink,
                    fontFamily = Display, fontWeight = FontWeight.Bold, fontSize = 34.sp,
                    shadow = Shadow(Pink, Offset(0f, 6f), 0f)))
                Row(Modifier.sticker(Color.White, 32).clickable(role = Role.Button) { open(Sheet.Wallet) }
                    .heightIn(min = 48.dp).padding(horizontal = 16.dp),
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
                    }, 17)
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Title("Swap tokens", 29)
                    Text("Compare routes across chains", fontSize = 14.sp, fontWeight = FontWeight.Medium)
                }
                Row(Modifier.sticker(Mint, 20).clickable(role = Role.Button) {
                    focus.clearFocus()
                    model.openSwappy()
                }
                    .padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Image(painterResource(R.drawable.swappyhello), null, Modifier.size(39.dp))
                    Title("Ask Swappy", 15)
                }
            }
            Box(Modifier.fillMaxWidth().sticker(Color.White, 25, 5)) {
                Column {
                    Column(Modifier.padding(start = 18.dp, end = 18.dp, top = 16.dp, bottom = 16.dp)) {
                        Title("You send", 17)
                        AmountLine(model.input, pair.from, onPick = { open(Sheet.Send) },
                            edit = { model.edit(it) })
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            pair.from.presets.forEach { preset ->
                                Box(Modifier.clickable(role = Role.Button) {
                                    focus.clearFocus()
                                    model.edit(preset, typing = false)
                                }.heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
                                    Text(preset, Modifier.sticker(if (model.amount == preset) Gold else Paper, 20, 1)
                                        .padding(horizontal = 14.dp, vertical = 6.dp),
                                        fontWeight = FontWeight.Bold, fontSize = 14.sp)
                                }
                            }
                        }
                    }
                    Box(Modifier.height(2.dp).fillMaxWidth().background(Ink))
                    Column(Modifier.fillMaxWidth().background(Mint)
                        .padding(start = 18.dp, end = 18.dp, top = 22.dp, bottom = 18.dp)) {
                        Title("You receive", 17)
                        AmountLine(model.quote?.output.orEmpty(), pair.to, onPick = { open(Sheet.Receive) })
                        Text("Estimated after route costs", fontSize = 13.sp, color = Muted)
                    }
                }
                Box(Modifier.align(Alignment.CenterEnd).offset(x = (-28).dp, y = 10.dp)
                    .size(50.dp).sticker(Pink, 25, 2).clickable(role = Role.Button, onClickLabel = "Reverse pair") {
                        focus.clearFocus()
                        model.choose(SwapPair(pair.to, pair.from))
                    }, contentAlignment = Alignment.Center) {
                    Row(Modifier.semantics { contentDescription = "Reverse pair" },
                        horizontalArrangement = Arrangement.spacedBy((-5).dp)) {
                        Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.rotate(-90f).size(21.dp))
                        Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.rotate(90f).size(21.dp))
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = model::bookmark, modifier = Modifier.size(48.dp)
                    .sticker(if (saved) Gold else Color.White, 24, 2)) {
                    Icon(Icons.Default.Star, if (saved) "Unsave pair" else "Save pair", tint = if (saved) Ink else Muted)
                }
                TextButton(onClick = { open(Sheet.Saved) }) { Title("Saved pairs (${model.saved.size})", 16) }
                Spacer(Modifier.weight(1f))
                TextButton(onClick = { open(Sheet.Gas) }) { Title("Gas", 16) }
                IconButton(onClick = { model.fetch() }, enabled = !model.loading && model.amount != null) {
                    Icon(Icons.Default.Refresh, "Refresh quote")
                }
            }
            val quote = model.quote
            when {
                model.loading -> Busy("Finding a route...")
                model.error != null -> {
                    Text(model.error.orEmpty(), color = Red)
                    Action("Retry quote") { model.fetch() }
                }
                quote == null -> Text(if (model.input.isEmpty()) "Enter an amount to see a quote."
                    else "Enter a positive amount with up to ${pair.from.decimals} decimal places.",
                    color = if (model.input.isEmpty()) Muted else Red)
                else -> {
                    Route(quote)
                    Action("Review best route", Aqua) { focus.clearFocus(); model.fetch(optimal = true) }
                }
            }
            CoachButton("Perps  /  Swappy Autopilot", Mint, Modifier.fillMaxWidth()) {
                focus.clearFocus()
                model.openSwappy()
                desk = model.showingSwappy
            }
            OrdersShortcut(model) {
                focus.clearFocus()
                model.openOrders()
            }
            Text("Rift estimates can change. Review an order before depositing.",
                fontSize = 13.sp, lineHeight = 18.sp, color = Muted)
            TextButton(onClick = { focus.clearFocus(); model.showingIntro = true },
                enabled = !evm.pending && !evm.restoring && !model.connecting && model.privy?.progress == null) {
                Icon(Icons.Default.Refresh, null)
                Text("Replay intro", Modifier.padding(start = 8.dp), fontWeight = FontWeight.Bold)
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
                                else Color.White, 16).clickable(role = Role.Button) {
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
                            Row(Modifier.fillMaxWidth().sticker(Color.White).clickable(role = Role.Button) {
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
    Row(Modifier.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val style = TextStyle(fontSize = when {
            display.length > 9 -> 21.sp
            display.length > 6 -> 26.sp
            else -> 36.sp
        }, fontWeight = FontWeight.Black, color = Ink)
        if (edit != null) {
            BasicTextField(value, onValueChange = edit, modifier = Modifier.weight(1f)
                .semantics { contentDescription = "Send amount in ${asset.ticker}" }, textStyle = style,
                singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                decorationBox = { field ->
                    Box(Modifier.heightIn(min = 52.dp), contentAlignment = Alignment.CenterStart) {
                        if (value.isEmpty()) Text("0.00", style = style, color = Muted)
                        field()
                    }
                })
        } else Text(display.ifEmpty { "--" }, Modifier.weight(1f).horizontalScroll(rememberScrollState())
            .semantics { contentDescription = value.ifEmpty { "No quote" } }, style = style, maxLines = 1)
        Row(Modifier.sticker(Color.White, 18, 2).clickable(role = Role.Button, onClick = onPick)
            .heightIn(min = 58.dp).padding(horizontal = 9.dp, vertical = 7.dp),
            horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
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
private fun Route(quote: Quote, reviewing: Boolean = false) {
    var expanded by remember(quote) { mutableStateOf(reviewing) }
    Column(Modifier.fillMaxWidth().sticker(Color.White, 17).padding(horizontal = 13.dp, vertical = 5.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 51.dp).clickable(role = Role.Button) { expanded = !expanded },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                quote.hops.take(3).forEach { VenueIcon(it.venue) }
            }
            Title(if (expanded) "Hide route" else "Route details", 16, Modifier.weight(1f))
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
