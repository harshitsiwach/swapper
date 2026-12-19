package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.math.BigDecimal

@Composable
internal fun TradePracticePanel(start: TradeLesson, engine: String, initial: PracticeTrade,
                               learned: (TradeLesson) -> Unit, close: () -> Unit) {
    var trade by remember(initial) { mutableStateOf(initial) }
    val lessons = remember(start) { listOf(start) + TradeLesson.entries.filterNot { it == start } }
    var step by remember { mutableIntStateOf(0) }
    var chosen by remember { mutableStateOf<Int?>(null) }
    val lesson = lessons[step]
    val avatar = when (chosen) { null -> R.drawable.swappyhello; lesson.correct -> R.drawable.swappyready; else -> R.drawable.swappythink }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Image(painterResource(avatar), null, Modifier.width(84.dp).aspectRatio(1.2f))
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text("PRACTICE ONLY", Modifier.sticker(Pink, 16, 2).padding(horizontal = 12.dp, vertical = 4.dp),
                fontSize = 12.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold)
            Title("Try a price move", 22)
            Text("Offline · No wallet or real funds", color = Muted, fontSize = 13.sp)
        }
    }
    Column(Modifier.fillMaxWidth().sticker(Color.White, 22, 4).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Title("USDC on Base", 17)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PracticeTrade.sizes.forEach { amount ->
                CoachButton("$amount", if (trade.size == amount) Gold else Paper, Modifier.weight(1f).semantics { selected = trade.size == amount }) {
                    trade = trade.copy(size = amount)
                }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Image(painterResource(Asset.Sol.icon), null, Modifier.size(31.dp))
            Title("${trade.received} SOL on Solana", 20)
        }
        Text("Example: 1 USDC = $1, 1 SOL = $50. A $1 route cost is included. Gas costs another $0.50 in ETH.",
            color = Muted, fontSize = 14.sp, lineHeight = 19.sp)
        HorizontalDivider()
        Title("If SOL moves by...", 17)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PracticeTrade.moves.forEach { amount ->
                val label = if (amount > 0) "+$amount%" else "$amount%"
                CoachButton(label, if (trade.move == amount) Gold else Paper, Modifier.weight(1f).semantics { selected = trade.move == amount }) {
                    trade = trade.copy(move = amount)
                }
            }
        }
        val net = BigDecimal.valueOf(trade.netCents.toLong(), 2)
        Row(Modifier.fillMaxWidth().sticker(if (net.signum() < 0) Pink else Mint, 15, 2).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Title("After costs", 17, Modifier.weight(1f))
            Text((if (net.signum() < 0) "-$" else "+$") + net.abs().toPlainString(),
                fontSize = 21.sp, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
        }
        Text("Break-even: about +${trade.breakEven} before exit costs.", color = Muted, fontSize = 13.sp, lineHeight = 17.sp)
    }
    Column(Modifier.fillMaxWidth().sticker(Mint, 21, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("CHECK ${step + 1}/3 · $engine", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        Title(lesson.question, 19)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            lesson.options.forEachIndexed { index, name ->
                val fill = if (chosen != index) Color.White else if (index == lesson.correct) Lime else Pink
                CoachButton(name, fill, Modifier.weight(1f).semantics { selected = chosen == index }) {
                    chosen = index
                    if (index == lesson.correct) learned(lesson)
                }
            }
        }
        if (chosen != null) {
            val feedback = remember { BringIntoViewRequester() }
            Column(Modifier.bringIntoViewRequester(feedback).padding(bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text((if (chosen == lesson.correct) "Correct! " else "Not quite. ") + lesson.reason,
                    Modifier.semantics { liveRegion = LiveRegionMode.Polite }, fontSize = 15.sp)
                if (chosen == lesson.correct) Action(if (step == lessons.lastIndex) "Finish practice" else "Next check") {
                    if (step == lessons.lastIndex) close() else { step++; chosen = null }
                }
            }
            LaunchedEffect(chosen) {
                withFrameNanos { }
                feedback.bringIntoView()
            }
        }
    }
}
