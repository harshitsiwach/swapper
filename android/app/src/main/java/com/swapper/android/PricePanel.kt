package com.swapper.android

import android.Manifest
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
internal fun WatchPrices() {
    val context = LocalContext.current.applicationContext
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val watches by PriceTracker.watches.collectAsState()
    LaunchedEffect(Unit) { PriceTracker.restore(context) }
    LaunchedEffect(lifecycle, watches.any { it.hitAt == null }) {
        if (watches.none { it.hitAt == null }) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val hits = PriceTracker.check(context)
                if (hits.isNotEmpty()) {
                    PriceTracker.schedule(context)
                    Toast.makeText(context, "Price target reached: ${hits.first().summary}", Toast.LENGTH_LONG).show()
                }
                delay(60_000)
            }
        }
    }
}

@Composable
internal fun PricePanel(preview: CoachAction.Price) {
    val context = LocalContext.current.applicationContext
    val focus = LocalFocusManager.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val watches by PriceTracker.watches.collectAsState()
    var asset by remember { mutableStateOf(preview.asset) }
    var above by remember { mutableStateOf(preview.above) }
    var input by remember { mutableStateOf(preview.target) }
    var expanded by remember { mutableStateOf(false) }
    var rates by remember { mutableStateOf<MarketRates?>(null) }
    var loading by remember { mutableStateOf(true) }
    var retry by remember { mutableIntStateOf(0) }
    var status by remember { mutableStateOf("") }
    var permission by remember { mutableStateOf("") }
    val notifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        permission = if (it) "Notifications enabled." else "Allow notifications in Android Settings."
    }

    LaunchedEffect(lifecycle, retry) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            loading = true
            while (true) {
                rates = try { MarketRates.fetch() } catch (_: Exception) { ensureActive(); null }
                loading = false
                delay(60_000)
            }
        }
    }
    ReplyHeading(if (preview.target.isEmpty()) "Price alerts" else "Review price alert", "Coinbase · One time", R.drawable.swappythink)
    Column(Modifier.fillMaxWidth().sticker(Color.White, 21, 4).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Box {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { expanded = true },
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Image(painterResource(asset.icon), null, Modifier.size(36.dp))
                Title("${asset.ticker} / USD", 21, Modifier.weight(1f))
                Icon(Icons.Default.ArrowDropDown, "Change market")
            }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                PulseQuery.supported.forEach { token ->
                    DropdownMenuItem(text = { Title("${token.ticker} / USD", 18) },
                        leadingIcon = { Image(painterResource(token.icon), null, Modifier.size(24.dp)) },
                        onClick = {
                            if (token != asset) { asset = token; input = ""; status = "" }
                            expanded = false
                        })
                }
            }
        }
        val now = Instant.now()
        val prices = rates
        val point = prices?.point(asset, now)
        when {
            loading -> Busy("Checking price...")
            point == null -> TextButton(onClick = { retry++ }) { Text("Price unavailable. Retry", color = Red) }
            else -> Text("1 ${asset.ticker} ≈ ${point.price}")
        }
        CoachChoices(listOf("At or above", "At or below"), if (above) 0 else 1) { above = it == 0; status = "" }
        val draft = remember(input, above, asset) { exactAmount(input, 18)?.let { PriceWatch(asset, above, it) } }
        OutlinedTextField(input, { input = it; status = "" }, label = { Text("Target price in USD") },
            modifier = Modifier.fillMaxWidth(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            singleLine = true, isError = input.isNotEmpty() && draft == null)
        if (input.isNotEmpty() && draft == null) Text("Use a positive price with up to 18 decimals.", color = Red)
        if (!loading && draft != null && prices != null && draft.meetsTarget(prices, now)) {
            Text("This price already meets your target. The alert could fire on the next check.", color = Red, fontSize = 14.sp)
        }
        Action("Set one-time alert", Aqua, !loading && point != null && draft != null) {
            focus.clearFocus()
            if (draft != null && rates?.point(asset, Instant.now()) != null) {
                if (PriceTracker.add(context, draft)) {
                    input = ""
                    status = "Saved. See My alerts for its status."
                } else status = "You're already watching that target."
            } else { retry++; status = "Refreshing the price. Please try again." }
        }
        if (status.isNotEmpty()) Text(status)
        else Text("Check the market and target. Nothing is saved until you confirm.", color = Muted, fontSize = 14.sp)
    }
    if (watches.isNotEmpty()) {
        Title("My alerts", 21)
        val stamp = remember { DateTimeFormatter.ofPattern("MMM d, HH:mm").withZone(ZoneId.systemDefault()) }
        watches.forEach { item ->
            Row(Modifier.fillMaxWidth().sticker(if (item.hitAt == null) Mint else Color.White).padding(14.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Title(item.summary, 16)
                    Text(item.hitAt?.let { "Reached · ${stamp.format(it)}" } ?: "Watching", fontSize = 14.sp)
                }
                IconButton(onClick = { PriceTracker.remove(context, item.id); status = "" }) {
                    Icon(Icons.Default.Delete, "Remove ${item.summary}")
                }
            }
        }
    }
    Text("Reference prices, not Rift quotes. Checked about once a minute while open. Android may delay background checks. Alerts never trade.",
        color = Muted, fontSize = 14.sp)
    if (Build.VERSION.SDK_INT >= 33) {
        TextButton(onClick = { notifications.launch(Manifest.permission.POST_NOTIFICATIONS) }) { Text("Enable notifications") }
        if (permission.isNotEmpty()) Text(permission)
    }
}
