package com.swapper.android

import android.animation.ValueAnimator
import androidx.compose.animation.core.*
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

@Composable
internal fun SwappyLanding(replay: Boolean, start: () -> Unit, finish: () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize().windowInsetsPadding(
        WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))) {
        val height = maxHeight
        val wide = maxWidth > 560.dp && height < 500.dp && LocalDensity.current.fontScale < 1.4f
        val small = height < 720.dp || LocalDensity.current.fontScale > 1.1f
        val scroll = rememberScrollState()
        if (wide) {
            Row(Modifier.verticalScroll(scroll)) {
                Sky(Modifier.weight(1f).height(height), replay, finish, wide = true)
                WelcomeCopy(Modifier.weight(1f).heightIn(min = height), small, start)
            }
        } else {
            val hero = (height * (if (small) 0.45f else 0.52f)).coerceIn(230.dp, 640.dp)
            Column(Modifier.fillMaxWidth().verticalScroll(scroll), horizontalAlignment = Alignment.CenterHorizontally) {
                Sky(Modifier.fillMaxWidth().height(hero), replay, finish, wide = false)
                WelcomeCopy(Modifier.widthIn(max = 480.dp).fillMaxWidth().heightIn(min = height - hero), small, start)
            }
        }
    }
}

@Composable
private fun WelcomeCopy(modifier: Modifier, small: Boolean, start: () -> Unit) {
    Column(modifier.padding(horizontal = if (small) 20.dp else 24.dp, vertical = if (small) 12.dp else 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (small) 10.dp else 20.dp, Alignment.CenterVertically)) {
        val density = LocalDensity.current
        BoxWithConstraints(Modifier.clearAndSetSemantics { heading(); contentDescription = "Hi, I'm Swappy!" }) {
            val size = with(density) { minOf(maxWidth * 0.21f, if (small) 55.dp else 72.dp).toSp() }
            val title = TextStyle(fontFamily = Display, fontWeight = FontWeight.Bold, fontSize = size,
                letterSpacing = size * -0.035f, lineHeight = size)
            val shadow = with(density) { 3.dp.toPx() }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text("HI, I'M", style = title.copy(color = Ink, fontSize = size * 0.68f, lineHeight = size * 0.68f,
                    shadow = Shadow(Aqua, Offset(shadow / 2, shadow / 2), 0f)))
                Box(Modifier.rotate(-3f)) {
                    Text("SWAPPY!", style = title.copy(color = Ink, drawStyle = Stroke(shadow, join = StrokeJoin.Round),
                        shadow = Shadow(Ink, Offset(shadow, shadow), 0f)))
                    Text("SWAPPY!", style = title.copy(color = Pink))
                }
            }
        }
        Text("I'll show you how to swap tokens across networks in three quick steps.",
            fontSize = if (small) 16.sp else 18.sp, lineHeight = if (small) 21.sp else 24.sp,
            fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Action("Try a practice swap", onClick = start)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Lock, null, Modifier.size(16.dp), tint = Ink)
            Text("No wallet or real money needed.", fontSize = 14.sp, color = Muted,
                fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun Sky(modifier: Modifier, replay: Boolean, finish: () -> Unit, wide: Boolean) {
    var take by remember { mutableIntStateOf(0) }
    val motion = ValueAnimator.areAnimatorsEnabled()
    val pose = remember(take, motion) { LandingPose(motion) }
    if (motion) LaunchedEffect(pose) { pose.play() }
    val edge = remember(wide) {
        GenericShape { size, _ ->
            lineTo(if (wide) size.width * 0.94f else size.width, 0f)
            lineTo(size.width, if (wide) size.height else size.height * 0.94f)
            lineTo(0f, size.height)
            close()
        }
    }
    BoxWithConstraints(modifier) {
        Box(Modifier.matchParentSize().offset(if (wide) 3.dp else 0.dp, if (wide) 0.dp else 3.dp)
            .clip(edge).background(Ink))
        Image(painterResource(R.drawable.landingsky), null, Modifier.matchParentSize().clip(edge),
            contentScale = ContentScale.FillBounds)
        val top = WindowInsets.safeDrawing.asPaddingValues().calculateTopPadding() + 10.dp
        val cap = top + 52.dp
        val width = minOf(maxWidth * 0.96f, (maxHeight - cap - 18.dp) * 1.2f)
        Stage(width, pose, Modifier.align(Alignment.Center).offset(y = (cap - 18.dp) / 2))
        val brandSize = with(LocalDensity.current) { (if (maxWidth < 350.dp) 17.dp else 20.dp).toSp() }
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = if (wide) 36.dp else 20.dp, top = top),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Text("SWAPPER", Modifier.rotate(-3f).drawBehind {
                val corner = CornerRadius(12.dp.toPx())
                val shift = 3.dp.toPx()
                drawRoundRect(Aqua, Offset(2 * shift, 2 * shift), size, corner)
                drawRoundRect(Pink, Offset(shift, shift), size, corner)
                drawRoundRect(Ink, cornerRadius = corner)
            }.padding(horizontal = 12.dp, vertical = 7.dp), fontSize = brandSize, lineHeight = brandSize * 1.2f,
                fontFamily = Display, color = Gold, fontWeight = FontWeight.Bold)
            GuideExit(if (replay) "Close" else "Skip intro", finish)
        }
        if (motion) {
            IconButton({ take++ }, Modifier.align(Alignment.BottomEnd)
                .padding(end = 20.dp, bottom = if (wide) 12.dp else 38.dp).sticker(Color.White, 24)) {
                Icon(Icons.Default.Refresh, "Replay landing animation")
            }
        }
    }
}

@Composable
private fun Stage(width: Dp, pose: LandingPose, modifier: Modifier) {
    val height = width * 5 / 6
    Box(modifier.size(width, height), contentAlignment = Alignment.Center) {
        Image(painterResource(R.drawable.launchpad), null, Modifier.matchParentSize().graphicsLayer {
            transformOrigin = TransformOrigin(0.5f, 0.92f)
            scaleY = pose.pad.value
            scaleX = 1f + (1f - scaleY) / 2
        })
        Token(R.drawable.tokeneth, width * 0.16f, -16f, -width * 0.375f, -height * 0.314f, pose)
        Token(R.drawable.tokenbtc, width * 0.16f, 11f, width * 0.34f, -height * 0.344f, pose)
        Token(R.drawable.tokensol, width * 0.14f, -14f, -width * 0.385f, height * 0.174f, pose)
        Token(R.drawable.tokenusdc, width * 0.15f, 17f, width * 0.375f, height * 0.14f, pose)
        Box(Modifier.size(width * 0.6f, height * 0.6f).graphicsLayer {
            transformOrigin = TransformOrigin(0.5f, 0.9f)
            scaleX = pose.scale.value.x
            scaleY = pose.scale.value.y
            rotationZ = pose.turn.value
            translationY = height.toPx() * (pose.lift.value - 0.105f)
        }) {
            Image(painterResource(R.drawable.swappythink), null, Modifier.matchParentSize().graphicsLayer {
                alpha = if (pose.burst.value == 0f) 1f else 0f
            })
            Image(painterResource(R.drawable.swappyready), null, Modifier.matchParentSize().graphicsLayer {
                alpha = if (pose.burst.value == 0f) 0f else 1f
            })
        }
    }
}

@Composable
private fun Token(icon: Int, diameter: Dp, tilt: Float, x: Dp, y: Dp, pose: LandingPose) {
    val fill = when (icon) {
        R.drawable.tokenbtc -> Color(0xfff7931a)
        R.drawable.tokensol -> Ink
        else -> Color.White
    }
    Image(painterResource(icon), null, Modifier.size(diameter).graphicsLayer {
        val spread = pose.burst.value
        translationX = x.toPx() * spread
        translationY = y.toPx() * spread
        scaleX = spread
        scaleY = spread
        rotationZ = tilt - 65f * (1 - spread)
        alpha = (spread * 2).coerceIn(0f, 1f)
    }.drawBehind {
        drawCircle(Ink, center = center + Offset(1.dp.toPx(), 3.dp.toPx()))
        drawCircle(Ink)
        drawCircle(Color.White, radius = size.width * 0.45f)
        drawCircle(fill, radius = size.width * 0.41f)
    }.padding(if (icon == R.drawable.tokenusdc) 0.dp else diameter * 0.12f),
        colorFilter = if (icon == R.drawable.tokenbtc) ColorFilter.tint(Color.White) else null)
}

// The pad compresses on contact at 400 ms. Only the graphics layers change each frame.
private class LandingPose(motion: Boolean) {
    val lift = Animatable(if (motion) -0.39f else 0f)
    val turn = Animatable(if (motion) -22f else 0f)
    val scale = Animatable(if (motion) Offset(0.6f, 0.6f) else Offset(1f, 1f), Offset.VectorConverter)
    val pad = Animatable(1f)
    val burst = Animatable(if (motion) 0f else 1f)

    suspend fun play() = coroutineScope {
        launch {
            lift.animateTo(0f, keyframes {
                durationMillis = 1160
                -0.39f at 0 using FastOutLinearInEasing
                0.08f at 340
                0.14f at 400 using LinearOutSlowInEasing
                -0.06f at 670 using FastOutSlowInEasing
                0.02f at 920 using LinearOutSlowInEasing
            })
        }
        launch {
            turn.animateTo(0f, keyframes {
                durationMillis = 1160
                7f at 340 using FastOutSlowInEasing
                -7f at 670 using FastOutSlowInEasing
                3f at 920 using LinearOutSlowInEasing
            })
        }
        launch {
            scale.animateTo(Offset(1f, 1f), keyframes {
                durationMillis = 920
                Offset(0.95f, 1.06f) at 340
                Offset(1.1f, 0.82f) at 400 using LinearOutSlowInEasing
                Offset(0.97f, 1.04f) at 670 using FastOutSlowInEasing
            })
        }
        launch {
            pad.animateTo(1f, keyframes {
                durationMillis = 810
                1f at 360
                0.93f at 430 using LinearOutSlowInEasing
                1.025f at 590 using FastOutSlowInEasing
            })
        }
        burst.animateTo(1f, keyframes {
            durationMillis = 900
            0f at 400 using LinearOutSlowInEasing
            1.06f at 720 using FastOutSlowInEasing
        })
    }
}
