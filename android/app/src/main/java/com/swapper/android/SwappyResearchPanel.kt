package com.swapper.android

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private val dateTime = DateTimeFormatter.ofPattern("MMM d, yyyy HH:mm").withZone(ZoneId.systemDefault())

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ResearchSheet(
    initial: ResearchQuery, close: () -> Unit, rememberQuery: (ResearchQuery) -> Unit = {},
    load: suspend (ResearchQuery) -> ResearchReport = { it.load() }
) {
    var query by remember(initial) { mutableStateOf(initial) }
    var attempt by remember { mutableIntStateOf(0) }
    var report by remember(query, attempt) { mutableStateOf<ResearchReport?>(null) }
    LaunchedEffect(query, attempt) {
        val selection = query
        rememberQuery(selection)
        val result = load(selection)
        ensureActive()
        if (result.query == query) report = result
    }
    ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = close) { Icon(Icons.Default.Close, "Close research") }
            Title("Deep research", 23, Modifier.weight(1f).semantics { heading() })
            IconButton(onClick = { attempt++ }, enabled = report != null) { Icon(Icons.Default.Refresh, "Refresh report") }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)
            .padding(top = 8.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)) {
                CoachMarketPicker(query.asset) {
                    if (it != query.asset) query = ResearchQuery(it, query.period)
                }
                Text("vs", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
                CoachMarketPicker(query.benchmark, excluding = query.asset) { query = query.copy(benchmark = it) }
            }
            CoachChoices(PulsePeriod.entries.map { it.label }, query.period.ordinal) {
                query = query.copy(period = PulsePeriod.entries[it])
            }
            val result = report
            if (result == null) Busy("Checking public sources...") else {
                Coverage(result) { attempt++ }
                result.facts.forEachIndexed { index, fact ->
                    Evidence(fact, index, result.market.takeIf { index == 0 })
                }
            }
        }
    }
}

@Composable
private fun Coverage(report: ResearchReport, retry: () -> Unit) {
    Column(Modifier.fillMaxWidth().sticker(Mint, 20, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(R.drawable.swappyready), null, Modifier.width(60.dp).aspectRatio(1.2f))
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("READ ONLY", Modifier.sticker(Gold, 12, 1).padding(horizontal = 10.dp, vertical = 3.dp),
                    fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                Title(if (report.providers == 1) "1 provider cited" else "${report.providers} providers cited", 20)
                Text("Snapshot / ${dateTime.format(report.checked)}", fontSize = 13.sp, fontWeight = FontWeight.Bold)
            }
        }
        if (report.missing.isNotEmpty()) Text("Unavailable: ${report.missing.joinToString()}", fontWeight = FontWeight.Bold)
        report.note?.let { Text(it, fontSize = 14.sp) }
        Text(ResearchReport.limits, fontSize = 14.sp, lineHeight = 19.sp)
        if (report.canExport) SaveReport(report)
        else {
            Text("No recent ${report.query.asset.ticker} price, volume or matching headline. Retry or choose another market.")
            Action("Retry sources") { retry() }
        }
    }
}

@Composable
private fun SaveReport(report: ResearchReport) {
    val resolver = LocalContext.current.contentResolver
    val scope = rememberCoroutineScope()
    var saving by remember(report) { mutableStateOf(false) }
    var message by remember(report) { mutableStateOf<String?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri == null) saving = false
        else scope.launch {
            val saved = available {
                withContext(Dispatchers.IO) {
                    requireNotNull(resolver.openOutputStream(uri)).bufferedWriter(Charsets.UTF_8).use { it.write(report.text) }
                }
            }
            message = if (saved != null) "Report saved." else "Couldn't save this report. Check storage and try again."
            saving = false
        }
    }
    Action("Save report (.txt)", enabled = !saving) {
        message = null
        saving = true
        try {
            picker.launch("Swappy-${report.query.asset.ticker}-${report.query.period.label}.txt")
        } catch (_: android.content.ActivityNotFoundException) {
            message = "No document picker available on this device."
            saving = false
        }
    }
    message?.let { Text(it, fontSize = 14.sp) }
}

@Composable
private fun Evidence(fact: ResearchReport.Fact, index: Int, market: PulseReading?) {
    Column(Modifier.fillMaxWidth().sticker(Color.White, 20, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("${index + 1}", Modifier.sticker(Aqua, 12, 1).padding(horizontal = 9.dp, vertical = 3.dp),
                fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
            Title(fact.title, 19, Modifier.semantics { heading() })
        }
        Text(fact.body, fontWeight = FontWeight.Medium, lineHeight = 21.sp)
        if (market != null) PulseChart(market, Modifier.fillMaxWidth().height(145.dp), detailed = true)
        HorizontalDivider()
        Row(verticalAlignment = Alignment.CenterVertically) {
            BrowserLink(fact.url, Modifier.weight(1f)) {
                val source = if (fact.source == "CoinGecko") "Data powered by CoinGecko" else fact.source
                Text("[${index + 1}] $source", fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)
            }
            if (market != null) BrowserLink(MarketRates.endpoint, Modifier) {
                Text("USD rates", fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)
            }
        }
        fact.published?.let { Text("Published ${dateTime.format(it)}", fontSize = 13.sp, fontWeight = FontWeight.Bold) }
        Text("Checked ${dateTime.format(fact.checked)}", fontSize = 13.sp, color = Muted)
        if (market != null) Text("USD rates checked ${dateTime.format(market.last.time)}", fontSize = 13.sp, color = Muted)
    }
}
