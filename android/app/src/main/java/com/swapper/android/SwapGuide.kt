package com.swapper.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Fixed examples only. No live model, provider or order is available to the guide.
private val examples = listOf("0.01" to "15", "0.05" to "75", "0.1" to "150")
private val titles = listOf("Welcome to Swapper", "Try a quote", "Check the network", "Send only once")

@Composable
internal fun SwapGuide(replay: Boolean, finish: () -> Unit) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    var sample by rememberSaveable { mutableIntStateOf(1) }
    var network by rememberSaveable { mutableStateOf("") }
    val back = { if (step == 0) finish() else step -= 1 }
    BackHandler(onBack = back)

    BoxWithConstraints(Modifier.fillMaxSize().semantics { paneTitle = titles[step] }, contentAlignment = Alignment.TopCenter) {
        Canvas(Modifier.fillMaxSize()) {
            val colors = if (step == 0) listOf(Color(0xfffffdf4), Paper) else listOf(Gold, Paper, Mint)
            drawRect(Brush.linearGradient(colors))
            val gap = 16.dp.toPx()
            for (i in 0..(size.width / gap).toInt()) for (j in 0..(size.height / gap).toInt()) {
                drawCircle(Ink.copy(alpha = 0.1f), 1.dp.toPx(), Offset((i + 0.5f) * gap, (j + 0.5f) * gap))
            }
        }
        if (step == 0) {
            SwappyLanding(replay, start = { step = 1 }, finish)
            return@BoxWithConstraints
        }
        val scrollAction = maxHeight < 640.dp || LocalDensity.current.fontScale > 1.35f
        val next = when (step) {
            1 -> "Check the network"
            2 -> "Continue"
            else -> if (replay) "Done" else "Explore live quotes"
        }
        val advance: @Composable () -> Unit = {
            Action(next, enabled = step != 2 || network == "Base") {
                if (step == 3) finish() else step++
            }
        }
        // After rotation the three-button taskbar can capture taps a row above its visible edge.
        val bottomGap = WindowInsets.tappableElement.asPaddingValues().calculateBottomPadding().coerceAtLeast(14.dp)
        Column(Modifier.safeDrawingPadding().widthIn(max = 540.dp).fillMaxSize()
            .padding(start = 22.dp, top = 14.dp, end = 22.dp, bottom = bottomGap)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween) {
                IconButton(back, Modifier.sticker(Color.White, 24)) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back")
                }
                Column(Modifier.weight(1f).padding(horizontal = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("PRACTICE $step/3", fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold,
                        fontSize = 13.sp, textAlign = TextAlign.Center)
                    Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        repeat(3) { i ->
                            Box(Modifier.size(34.dp, 10.dp).background(if (i < step) Pink else Color.White, CircleShape)
                                .border(2.dp, Ink, CircleShape))
                        }
                    }
                }
                GuideExit(if (replay) "Close" else "Skip", finish)
            }
            key(step) {
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 22.dp),
                    verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Title(titles[step], 30, Modifier.weight(1f).padding(end = 8.dp).semantics { heading() })
                        val avatar = when {
                            step == 1 -> R.drawable.swappyhello
                            step == 2 && network != "Base" -> R.drawable.swappythink
                            else -> R.drawable.swappyready
                        }
                        Image(painterResource(avatar), null, Modifier.width(68.dp))
                    }
                    when (step) {
                        1 -> SampleQuote(sample) { sample = it }
                        2 -> NetworkCheck(examples[sample].second, network) { network = it }
                        3 -> PaymentTips()
                    }
                    if (scrollAction) advance()
                }
            }
            if (!scrollAction) advance()
        }
    }
}

@Composable
internal fun GuideExit(text: String, finish: () -> Unit) {
    Box(Modifier.sticker(Color.White, 26).clickable(role = Role.Button, onClick = finish)
        .heightIn(min = 48.dp).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
        Title(text, 16)
    }
}

@Composable
private fun SampleQuote(index: Int, choose: (Int) -> Unit) {
    val (eth, usdc) = examples[index]
    Text("Choose an amount of ETH. See how much USDC you would receive on Base.",
        fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.Medium)
    Column(Modifier.fillMaxWidth().sticker(Color.White, 24, 5)) {
        SampleAmount(Asset.Ether, "You send on Ethereum", eth)
        BoxWithConstraints(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, bottom = 12.dp)) {
            // Stack rather than wrapping digits onto different lines at large text sizes.
            val buttonWidth = with(LocalDensity.current) { 15.sp.toDp() * 2.5f + 24.dp }
            if (maxWidth < buttonWidth * examples.size + 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    examples.indices.forEach { AmountChoice(it, index, Modifier.fillMaxWidth(), choose) }
                }
            } else Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                examples.indices.forEach { AmountChoice(it, index, Modifier.weight(1f), choose) }
            }
        }
        Box(Modifier.fillMaxWidth().padding(top = 20.dp)) {
            Column(Modifier.fillMaxWidth().background(Mint).semantics { liveRegion = LiveRegionMode.Polite }) {
                Spacer(Modifier.fillMaxWidth().height(2.dp).background(Ink))
                SampleAmount(Asset.BaseUSD, "Estimated on Base", usdc)
            }
            Icon(Icons.Default.KeyboardArrowDown, null, Modifier.align(Alignment.TopCenter)
                .offset(y = (-18).dp).size(36.dp).sticker(Pink, 12, 2).padding(4.dp))
        }
    }
    Text("Sample prices only. Live quotes expire and the final amount can change.", color = Muted)
}

@Composable
private fun AmountChoice(index: Int, current: Int, modifier: Modifier, choose: (Int) -> Unit) {
    val amount = examples[index].first
    Row(modifier.sticker(if (current == index) Gold else Paper, 24, 0)
        .semantics { selected = index == current; contentDescription = "$amount ETH" }
        .clickable(role = Role.Button) { choose(index) }.heightIn(min = 48.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically) {
        if (current == index) Icon(Icons.Default.Check, null, Modifier.size(16.dp))
        Text(amount, fontSize = 15.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
    }
}

@Composable
private fun SampleAmount(asset: Asset, label: String, amount: String) {
    Row(Modifier.semantics(mergeDescendants = true) {}.padding(20.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Image(painterResource(asset.icon), null, Modifier.size(46.dp).background(Color.White, CircleShape)
            .border(2.dp, Ink, CircleShape))
        Column {
            Text(label, fontWeight = FontWeight.Bold, color = Muted)
            Title("$amount ${asset.ticker}", 26)
        }
    }
}

@Composable
private fun NetworkCheck(amount: String, network: String, choose: (String) -> Unit) {
    Text("You want $amount USDC on Base. Which network should your receiving wallet support?",
        fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.Medium)
    listOf(Asset.Ether, Asset.BaseUSD).forEach { asset ->
        val picked = network == asset.network
        val correct = asset == Asset.BaseUSD
        val color = if (!picked) Color.White else if (correct) Mint else Gold
        Row(Modifier.fillMaxWidth().sticker(color, 18, 4).semantics { selected = picked }
            .clickable(role = Role.Button) { choose(asset.network) }.padding(16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Image(painterResource(asset.badge), null, Modifier.size(40.dp).background(Color.White, CircleShape)
                .border(2.dp, Ink, CircleShape))
            Title(asset.network, 21, Modifier.weight(1f))
            if (picked) Icon(if (correct) Icons.Default.Check else Icons.Default.Close, null)
            else Box(Modifier.size(22.dp).border(2.dp, Ink, CircleShape))
        }
    }
    Text(when (network) {
        "Base" -> "Correct! Receive USDC on Base. An optional refund goes back to the sending network, Ethereum."
        "Ethereum" -> "Ethereum is where the ETH starts. Try the network where the USDC should arrive."
        else -> "A token can exist on more than one network. Check both network names."
    }, Modifier.heightIn(min = 84.dp).semantics { liveRegion = LiveRegionMode.Polite })
}

@Composable
private fun PaymentTips() {
    Text("No money moved. For a real swap, remember these three checks.",
        fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.Medium)
    Column(Modifier.sticker(Color.White, 24, 5).padding(18.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Tip("1", Aqua, "Review the order",
            "Check the route, fees and recipient. Creating an order gives you a deposit address. It does not move funds.")
        Tip("2", Pink, "Approve in your wallet",
            "Check the token, network, amount and deposit address before you send. Deposits are irreversible.")
        Tip("3", Lime, "Track it in Orders",
            "If a transfer is pending, check your wallet and order status. Never pay twice.")
    }
}

@Composable
private fun Tip(number: String, color: Color, title: String, text: String) {
    Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.sizeIn(minWidth = 36.dp, minHeight = 36.dp).sticker(color, 12),
            contentAlignment = Alignment.Center) { Title(number, 18) }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Title(title, 19)
            Text(text, fontSize = 15.sp, lineHeight = 21.sp)
        }
    }
}
