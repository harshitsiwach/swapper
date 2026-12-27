package com.swapper.android

import android.content.Context
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit

internal enum class Appearance {
    System, Light, Dark;

    fun dark(systemDark: Boolean) = this == Dark || (this == System && systemDark)

    fun save(context: Context) {
        preferences(context).edit { putString("mode", name) }
    }

    companion object {
        private fun preferences(context: Context) =
            context.getSharedPreferences("swapper.appearance", Context.MODE_PRIVATE)

        fun read(context: Context): Appearance {
            val name = preferences(context).getString("mode", null)
            return entries.firstOrNull { it.name == name } ?: System
        }
    }
}

internal val BrandInk = Color(0xff191c1d)
internal val BrandGold = Color(0xffffd22f)
internal val BrandPink = Color(0xffff69aa)

@Immutable
internal class SwapperColors(dark: Boolean) {
    val ink = if (dark) Color(0xfff6f5ee) else BrandInk
    val muted = if (dark) Color(0xffbbc5c9) else Color(0xff555d60)
    val paper = if (dark) Color(0xff121517) else Color(0xfff8f6ef)
    val card = if (dark) Color(0xff1d2124) else Color(0xfffffefa)
    val well = if (dark) Color(0xff30363a) else Color(0xfff1f1eb)
    val receive = if (dark) Color(0xff1e3532) else Color(0xffe8f6ef)
    val line = if (dark) Color(0xff444f54) else Color(0xffd7dad4)
    val edge = if (dark) Color(0xff526066) else Color(0xff292d2e)
    val shadow = if (dark) Color(0xff090b0d) else BrandInk
    val gold = if (dark) Color(0xff5a4515) else Color(0xffffe584)
    val favorite = if (dark) BrandGold else Color(0xff996600)
    val pink = if (dark) Color(0xff643047) else Color(0xffff8cbb)
    val mint = if (dark) Color(0xff1e403a) else Color(0xffccf8eb)
    val aqua = if (dark) Color(0xff174e5c) else Color(0xff78e3f4)
    val lime = if (dark) Color(0xff34532c) else Color(0xffbaf25a)
    val red = if (dark) Color(0xffff99a5) else Color(0xffa32432)
    val positive = if (dark) Color(0xff79edbe) else Color(0xff006143)
    val warning = if (dark) Color(0xffffcb82) else Color(0xff8f4700)
}

private val day = SwapperColors(false)
private val night = SwapperColors(true)
private val LocalColors = staticCompositionLocalOf { day }
internal val SwapperPalette: SwapperColors @Composable get() = LocalColors.current
internal val Ink: Color @Composable get() = SwapperPalette.ink
internal val Muted: Color @Composable get() = SwapperPalette.muted
internal val Paper: Color @Composable get() = SwapperPalette.paper
internal val CardFill: Color @Composable get() = SwapperPalette.card
internal val Gold: Color @Composable get() = SwapperPalette.gold
internal val Pink: Color @Composable get() = SwapperPalette.pink
internal val Aqua: Color @Composable get() = SwapperPalette.aqua
internal val Mint: Color @Composable get() = SwapperPalette.mint
internal val Lime: Color @Composable get() = SwapperPalette.lime
internal val Red: Color @Composable get() = SwapperPalette.red

@OptIn(ExperimentalTextApi::class)
internal val Display = FontFamily((400..800 step 100).map { weight ->
    Font(R.font.manrope, weight = FontWeight(weight),
        variationSettings = FontVariation.Settings(FontVariation.weight(weight)))
})

private val type = Typography().run {
    copy(
        displayLarge = displayLarge.copy(fontFamily = Display),
        displayMedium = displayMedium.copy(fontFamily = Display),
        displaySmall = displaySmall.copy(fontFamily = Display),
        headlineLarge = headlineLarge.copy(fontFamily = Display),
        headlineMedium = headlineMedium.copy(fontFamily = Display),
        headlineSmall = headlineSmall.copy(fontFamily = Display),
        titleLarge = titleLarge.copy(fontFamily = Display),
        titleMedium = titleMedium.copy(fontFamily = Display),
        titleSmall = titleSmall.copy(fontFamily = Display),
        bodyLarge = bodyLarge.copy(fontFamily = Display, fontWeight = FontWeight.Medium, letterSpacing = 0.sp),
        bodyMedium = bodyMedium.copy(fontFamily = Display, letterSpacing = 0.sp),
        bodySmall = bodySmall.copy(fontFamily = Display),
        labelLarge = labelLarge.copy(fontFamily = Display),
        labelMedium = labelMedium.copy(fontFamily = Display),
        labelSmall = labelSmall.copy(fontFamily = Display)
    )
}

@Composable
internal fun SwapperTheme(dark: Boolean, content: @Composable () -> Unit) {
    val colors = if (dark) night else day
    val scheme = remember(dark) {
        val base = if (dark) darkColorScheme() else lightColorScheme()
        base.copy(
            primary = colors.ink, onPrimary = colors.paper, primaryContainer = colors.gold,
            onPrimaryContainer = colors.ink, secondary = colors.ink, onSecondary = colors.card,
            secondaryContainer = colors.mint, onSecondaryContainer = colors.ink,
            surface = colors.card, onSurface = colors.ink, surfaceVariant = colors.well,
            onSurfaceVariant = colors.muted, surfaceContainer = colors.card, surfaceContainerHigh = colors.card,
            surfaceContainerHighest = colors.well, surfaceTint = colors.card, background = colors.paper,
            onBackground = colors.ink, outline = colors.edge, outlineVariant = colors.line, error = colors.red
        )
    }
    CompositionLocalProvider(LocalColors provides colors, LocalContentColor provides colors.ink) {
        MaterialTheme(colorScheme = scheme, typography = type, content = content)
    }
}

@Composable
internal fun AppearanceMenu(current: Appearance, select: (Appearance) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Default.Settings, "Appearance", tint = Ink) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = CardFill) {
            Appearance.entries.forEach { option ->
                DropdownMenuItem(
                    text = { Text(option.name, fontWeight = FontWeight.Bold) },
                    modifier = Modifier.semantics { selected = current == option },
                    trailingIcon = { if (current == option) Icon(Icons.Default.Check, null) },
                    onClick = { open = false; select(option) }
                )
            }
        }
    }
}

@Composable
internal fun Wordmark(modifier: Modifier = Modifier, color: Color = Ink) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val shape = RoundedCornerShape(9.dp)
        Canvas(Modifier.size(29.dp).rotate(-6f).background(BrandGold, shape).border(2.dp, BrandInk, shape)) {
            val u = size.width / 36
            fun line(ax: Int, ay: Int, bx: Int, by: Int) {
                drawLine(BrandInk, Offset(ax * u, ay * u), Offset(bx * u, by * u), 3.5f * u, StrokeCap.Round)
            }
            line(8, 13, 28, 13)
            line(28, 13, 23, 8)
            line(28, 23, 8, 23)
            line(8, 23, 13, 28)
        }
        Text("Swapper", color = color, fontFamily = Display, fontWeight = FontWeight.ExtraBold,
            maxLines = 1, fontSize = 24.sp, lineHeight = 31.sp, letterSpacing = (-1.1).sp)
    }
}
