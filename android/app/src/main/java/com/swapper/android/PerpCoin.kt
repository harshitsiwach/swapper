package com.swapper.android

import android.content.res.Resources
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private val LocalPerpIcons = compositionLocalOf<Map<String, BitmapPainter>> { emptyMap() }

// Every painter references one sheet. Its rows follow the text file, not the exchange's asset IDs.
internal fun perpIcons(resources: Resources): Map<String, BitmapPainter> {
    val rows = resources.openRawResource(R.raw.perp_symbols).bufferedReader().use { it.readLines() }
        .map { it.split(' ') }
    val columns = rows.firstOrNull()?.size ?: return emptyMap()
    val sheet = BitmapFactory.decodeResource(resources, R.drawable.perp_coins)?.asImageBitmap() ?: return emptyMap()
    val side = sheet.width / columns
    if (columns * side != sheet.width || rows.size * side != sheet.height) return emptyMap()
    val cell = IntSize(side, side)
    return buildMap {
        rows.forEachIndexed { y, row ->
            row.forEachIndexed { x, symbol ->
                put(symbol, BitmapPainter(sheet, IntOffset(x * side, y * side), cell))
            }
        }
    }
}

@Composable
internal fun PerpIconProvider(content: @Composable () -> Unit) {
    val resources = LocalContext.current.resources
    val icons by produceState(emptyMap<String, BitmapPainter>(), resources) {
        value = withContext(Dispatchers.IO) { perpIcons(resources) }
    }
    CompositionLocalProvider(LocalPerpIcons provides icons, content = content)
}

@Composable
internal fun PerpCoin(coin: String, size: Dp = 28.dp) {
    val mark = LocalPerpIcons.current[coin]
    val badge = Modifier.size(size).clip(CircleShape).border(1.5.dp, Ink, CircleShape)
    if (mark != null) Image(mark, null, badge)
    else Box(badge.background(Ink).clearAndSetSemantics { }, contentAlignment = Alignment.Center) {
        Text(coin.take(2), color = Paper, fontSize = (size.value * .38f).sp, maxLines = 1,
            fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
    }
}

@Composable
internal fun PerpCoinLine(coin: String, alignment: Alignment.Vertical = Alignment.CenterVertically,
                         content: @Composable () -> Unit) {
    Row(verticalAlignment = alignment, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        PerpCoin(coin)
        content()
    }
}
