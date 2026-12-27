package com.swapper.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val published = DateTimeFormatter.ofPattern("MMM d, HH:mm").withZone(ZoneId.systemDefault())

@Composable
internal fun MarketIntelCard(section: BoardSection, assets: List<Asset>, attempt: Int, client: IntelClient = IntelClient.shared) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var retry by remember { mutableIntStateOf(0) }
    var loading by remember(section, attempt, retry) { mutableStateOf(true) }
    var sample by remember(section) { mutableStateOf<IntelSample?>(null) }
    var boardNews by remember(assets) { mutableStateOf(assets.size < 3) }
    LaunchedEffect(section, attempt, retry, lifecycle, client) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            loading = true
            while (true) {
                val value = client.load(section)
                ensureActive()
                sample = value
                loading = false
                delay(value?.millisToRefresh(Instant.now()) ?: IntelSample.lifetime.toMillis())
            }
        }
    }
    val data = sample
    val (accent, icon) = when (section) {
        BoardSection.Sentiment -> Gold to Icons.Default.Face
        BoardSection.Trending -> Pink to Icons.Default.Search
        BoardSection.Volume -> Aqua to Icons.AutoMirrored.Filled.List
        BoardSection.News -> Lime to Icons.Default.DateRange
        BoardSection.Ecosystem -> Mint to Icons.Default.Lock
    }
    Column(Modifier.fillMaxWidth().sticker(if (section == BoardSection.Sentiment) Gold else CardFill, 22, 4)
        .padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(34.dp).sticker(accent, 11, 2).padding(6.dp))
            Title(section.title, 20, Modifier.semantics { heading() })
        }
        if (loading) {
            Column(Modifier.heightIn(min = 80.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Checking ${section.source}...", fontSize = 14.sp)
                for (fraction in listOf(1f, 0.72f)) {
                    Box(Modifier.fillMaxWidth(fraction).height(12.dp).background(Ink.copy(alpha = 0.1f), CircleShape))
                }
            }
        } else if (data != null) {
            when (val content = data.content) {
                is IntelContent.Mood -> Sentiment(content.value)
                is IntelContent.Trends -> SearchTrends(content.items)
                is IntelContent.Amounts -> Figures(content.values, assets, section == BoardSection.Volume)
                is IntelContent.News -> {
                    Headlines(content.items, assets, boardNews) { boardNews = it }
                    content.missing.firstOrNull()?.let {
                        Text("${it.label} is unavailable. Showing the other feed.", fontSize = 14.sp, color = Muted)
                    }
                }
            }
            Credit(section, data.checked)
            if (!data.isComplete(section, assets)) {
                CoachButton("Retry missing data", Paper, Modifier.fillMaxWidth()) { retry++ }
            }
        } else {
            Text("Couldn't get recent data from ${section.source}.", fontSize = 15.sp)
            CoachButton("Retry ${section.title.lowercase()}", accent, Modifier.fillMaxWidth()) { retry++ }
        }
    }
}

@Composable
private fun Sentiment(value: BitcoinMood) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Title(value.score.toString(), 42)
        Text("/100", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 16.sp)
        Spacer(Modifier.weight(1f))
        Title(value.label, 19)
    }
    val ink = Ink
    Canvas(Modifier.fillMaxWidth().height(20.dp)) {
        val radius = size.height / 2
        val start = center.copy(x = radius)
        val end = center.copy(x = size.width - radius)
        drawLine(ink, start, end, 16.dp.toPx(), cap = StrokeCap.Round)
        drawLine(Brush.horizontalGradient(listOf(BrandPink, Color.White, Color(0xffbaf25a))), start, end, 12.dp.toPx(),
            cap = StrokeCap.Round)
        val mark = start.copy(x = start.x + (end.x - start.x) * value.score / 100f)
        drawCircle(ink, radius, mark)
        drawCircle(Color.White, radius - 3.dp.toPx(), mark)
    }
    value.previous?.let { Text("Previous day: $it/100", fontSize = 15.sp, fontWeight = FontWeight.Bold) }
    Text("Daily Fear & Greed Index for Bitcoin, not a signal to trade.", fontSize = 14.sp, lineHeight = 18.sp)
    Text("Published ${published.format(value.date)}", fontSize = 13.sp)
}

@Composable
private fun SearchTrends(items: List<SearchTrend>) {
    Text("Search interest over 24 hours, not price gains or swap availability.", fontSize = 14.sp, lineHeight = 18.sp, color = Muted)
    items.forEach { coin ->
        Row(Modifier.semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(34.dp, 28.dp).sticker(if (coin.rank == 1) Pink else Paper, 10, 1), contentAlignment = Alignment.Center) {
                Text("#${coin.rank}", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 13.sp)
            }
            Text(coin.name, Modifier.weight(1f), fontWeight = FontWeight.Bold)
            Text(coin.symbol, Modifier.widthIn(max = 120.dp), fontFamily = FontFamily.Monospace, color = Muted, fontSize = 14.sp)
        }
    }
}

@Composable
private fun Figures(values: Map<String, BigDecimal>, assets: List<Asset>, volume: Boolean) {
    val keys = if (volume) assets.map { it.ticker } else IntelFigures.networks
    val complete = keys.all { it in values }
    val maximum = keys.mapNotNull { values[it] }.maxOrNull()
    Text(if (volume) "24-hour trading volume in USD, regardless of the price window."
        else "Total value locked in DeFi on six networks. TVL can change with asset prices.",
        fontSize = 14.sp, lineHeight = 18.sp, color = Muted)
    keys.forEach { key ->
        val value = values[key]
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.SpaceBetween) {
                Title(if (key == "BSC") "BNB Chain" else key, 16)
                Text(value?.let(IntelFigures::dollars) ?: "Unavailable",
                    fontFamily = FontFamily.Monospace, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            }
            if (complete && maximum != null && value != null) {
                val ratio = value.divide(maximum, 7, RoundingMode.HALF_UP).toFloat()
                Box(Modifier.fillMaxWidth().height(10.dp).background(Paper, CircleShape).border(1.5.dp, Ink, CircleShape)) {
                    Box(Modifier.fillMaxWidth(ratio).fillMaxHeight().background(if (volume) Aqua else Lime, CircleShape))
                }
            }
        }
    }
    if (!complete) Text("Missing values. Comparison hidden.", fontSize = 14.sp, color = Muted)
}

@Composable
private fun Headlines(items: List<MarketHeadline>, assets: List<Asset>, onBoard: Boolean, filter: (Boolean) -> Unit) {
    val stories = remember(items, assets, onBoard) { if (onBoard) items.filter { it.mentions(assets) } else items }
    CoachChoices(listOf("All news", "On this board"), if (onBoard) 1 else 0) { filter(it == 1) }
    if (stories.isEmpty()) {
        Text(if (onBoard) "No recent titles mention these markets. Try All news." else "No recent headlines in the last 72 hours.",
            fontSize = 14.sp, lineHeight = 19.sp, color = Muted)
    }
    stories.take(5).forEach { story ->
        HorizontalDivider()
        BrowserLink(story.url, Modifier.fillMaxWidth()) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(story.title, fontWeight = FontWeight.Bold, lineHeight = 21.sp)
                    Text(listOfNotNull(story.source.label, story.author, published.format(story.published)).joinToString(" / "),
                        fontSize = 13.sp, lineHeight = 17.sp, color = Muted)
                }
                Icon(Icons.AutoMirrored.Filled.ArrowForward, null, Modifier.size(17.dp).rotate(-45f))
            }
        }
    }
}

@Composable
private fun Credit(section: BoardSection, checked: Instant) {
    val destination = when (section) {
        BoardSection.Sentiment -> "https://alternative.me/crypto/fear-and-greed-index/"
        BoardSection.Trending, BoardSection.Volume -> "https://www.coingecko.com/en/api"
        BoardSection.Ecosystem -> "https://defillama.com/chains"
        BoardSection.News -> null
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (destination != null) {
            BrowserLink(destination, Modifier.weight(1f)) {
                Text(if (section.source == "CoinGecko") "Data powered by CoinGecko" else section.source,
                    fontSize = 13.sp, lineHeight = 17.sp, fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)
            }
        } else Spacer(Modifier.weight(1f))
        Text("Checked ${boardClock.format(checked)}", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = Muted)
    }
}

@Composable
internal fun BrowserLink(url: String, modifier: Modifier, content: @Composable () -> Unit) {
    val browser = LocalUriHandler.current
    var failed by remember(url) { mutableStateOf(false) }
    Column(modifier.clickable(role = Role.Button, onClickLabel = "Open in browser") {
        failed = runCatching { browser.openUri(url) }.isFailure
    }.heightIn(min = 48.dp), verticalArrangement = Arrangement.Center) {
        content()
        if (failed) Text("Couldn't open the browser.", color = Red, fontSize = 14.sp)
    }
}
