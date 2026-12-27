package com.swapper.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun LaunchReplayPanel(rows: List<LaunchReading>, next: () -> Unit, close: () -> Unit) {
    var index by remember { mutableIntStateOf(0) }
    var guess by remember(index) { mutableStateOf<Boolean?>(null) }
    var method by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Title("Launch replay", 24, Modifier.weight(1f).semantics { heading() })
        TextButton(onClick = close) { Title("Close replay", 14) }
    }
    val row = rows.getOrNull(index)
    if (row == null) {
        Text("The historical sample is unavailable. Close this screen and try Practice instead.")
        return
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("SWAPPY INTELLIGENCE", Modifier.sticker(Gold, 12, 2).padding(7.dp), fontWeight = FontWeight.Bold, fontSize = 12.sp)
        Spacer(Modifier.weight(1f))
        Text("Case ${index + 1} / ${rows.size}", fontWeight = FontWeight.Bold, fontSize = 13.sp)
    }
    Text("Pump.fun / ${row.timestamp} / Historical", color = Muted, fontSize = 13.sp)
    Column(Modifier.fillMaxWidth().background(SwapperPalette.well, RoundedCornerShape(16.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Title("First minute", 19)
        Text("Buys: ${row.buys} / Sells: ${row.sells}", fontWeight = FontWeight.Bold)
        ReserveBar("Peak reserve", row.peak, row.peak, Ink)
        ReserveBar("At 60 seconds", row.reserve, row.peak, SwapperPalette.favorite)
        ReserveBar("Next 15 min low", row.low.takeIf { guess != null }, row.peak, Red)
        Text("The largest buy made up ${(row.largest + 50) / 100}% of buy volume. Last trade: ${row.idle}s before the cutoff.",
            fontSize = 14.sp, color = Muted)
    }
    Title("Did SOL reserves fall by half in the next 15 minutes?", 19, Modifier.semantics { heading() })
    if (guess == null) {
        Text("Start from the amount at 60 seconds, not the peak. Make your call to reveal the low and Swappy's estimate.")
        CoachButton("Yes, by 50% or more", CardFill, Modifier.fillMaxWidth()) { guess = true }
        CoachButton("No, stayed above half", CardFill, Modifier.fillMaxWidth()) { guess = false }
    } else {
        Column(Modifier.fillMaxWidth().background(Mint, RoundedCornerShape(16.dp)).padding(16.dp)
            .semantics { liveRegion = LiveRegionMode.Polite }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Title(if (guess == row.halved) "You called it." else "Not this time.", 21)
            Text(if (row.halved) "Reserves reached half or less." else "No recorded trade reached half.")
            Text("The low was ${LaunchReading.amount(row.low)}.")
            HorizontalDivider(color = Muted)
            Title("${row.estimate}%", 32)
            Text("Swappy's estimated chance of a drop of at least 50%.")
        }
        Action(if (index == rows.lastIndex) "Start over" else "Next launch") {
            index = (index + 1) % rows.size
            next()
        }
    }
    Text("Historical exercise only. Reserves are not a sell quote, a price forecast or a safety check.", fontSize = 14.sp, color = Muted)
    TextButton(onClick = { method = !method }) {
        Title(if (method) "Hide scoring details" else "How Swappy scored this", 16)
    }
    if (method) {
        Text("Reserves are the SOL held by the token's bonding curve. Swappy uses the first minute: reserves, drop from peak, buy and sell counts, the largest buy's share and time since the last trade.")
        Text("About 80% of 10,687 training cases reached half or less. Swappy estimated at least a 50% chance for all 7,264 later test cases, including 1,606 where the drop never appeared.")
        Text("These ten later launches exclude known feed gaps and cases with no later trade. Quiet launches can be risky too.")
        var notices by remember { mutableStateOf(false) }
        TextButton(onClick = { notices = !notices }) { Title(if (notices) "Hide licenses" else "Data and model licenses", 16) }
        if (notices) {
            val resources = LocalContext.current.resources
            val text = remember(resources) {
                resources.openRawResource(R.raw.swappy_notices).bufferedReader().use { it.readText() }
            }
            SelectionContainer { Text(text, fontSize = 13.sp) }
        }
    }
}

@Composable
private fun ReserveBar(label: String, units: Long?, peak: Long, color: Color) {
    val shape = RoundedCornerShape(4.dp)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(label, Modifier.weight(1f), fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Text(units?.let(LaunchReading::amount) ?: "Hidden", fontWeight = FontWeight.Bold, fontSize = 14.sp)
        }
        Box(Modifier.fillMaxWidth().height(13.dp).clip(shape).background(CardFill).border(1.dp, SwapperPalette.edge, shape)) {
            if (units != null) {
                val ratio = (units.coerceAtMost(peak) * 10000 / peak) / 10000f
                Box(Modifier.widthIn(min = 1.dp).fillMaxWidth(ratio).fillMaxHeight().background(color))
            }
        }
    }
}
