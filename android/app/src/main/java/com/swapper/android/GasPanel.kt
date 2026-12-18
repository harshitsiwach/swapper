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
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

@Composable
internal fun WatchGas(open: Boolean, preview: FeeChain? = null) {
    val context = LocalContext.current.applicationContext
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, open, preview) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val hits = GasTracker.refresh(context, all = open, only = preview)
                if (hits.isNotEmpty()) {
                    GasTracker.schedule(context)
                    Toast.makeText(context, hits.joinToString("; "), Toast.LENGTH_LONG).show()
                }
                delay(60_000)
            }
        }
    }
}

@Composable
internal fun GasPanel(preview: CoachAction.Gas? = null) {
    val context = LocalContext.current.applicationContext
    val samples by GasTracker.samples.collectAsState()
    val watches by GasTracker.watches.collectAsState()
    val loading by GasTracker.loading.collectAsState()
    var selected by remember(preview) { mutableStateOf(preview?.chain) }
    var input by remember(preview) { mutableStateOf(preview?.target.orEmpty()) }
    var permission by remember { mutableStateOf("") }
    val notifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        permission = if (it) "Notifications enabled." else "Allow notifications in Android Settings."
    }
    if (preview == null) Text("Tap a network for a one-time alert at or below a target. Rates are not total fees.")
    else {
        ReplyHeading("Review gas alert", "One time · At or below", R.drawable.swappythink)
        Text("Check the network and target. Nothing is saved until you confirm.")
        WatchGas(open = false, preview = preview.chain)
    }
    Text("EVM gas per unit, Bitcoin ~30 min rate, Solana median recent priority fee per compute unit.", color = Muted, fontSize = 13.sp)
    val clock = remember { DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault()) }
    for (chain in preview?.let { listOf(it.chain) } ?: FeeChain.entries) {
        val watch = watches[chain]
        Column(Modifier.fillMaxWidth().sticker(if (chain == selected) Mint else Color.White, 16).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) {
                selected = if (chain == selected) null else chain
                input = watch?.limit.orEmpty()
            }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Image(painterResource(chain.token.badge), null, Modifier.size(30.dp))
                Column(Modifier.weight(1f)) {
                    Title(chain.token.network, 18)
                    Text(samples[chain]?.let { "${it.rate} ${chain.unit} at ${clock.format(it.time)}" }
                        ?: if (chain in loading) "Checking..." else "Unavailable", fontSize = 13.sp)
                }
                Title(if (watch == null) "Alert" else "Edit", 15)
            }
            if (watch != null) Text(watch.hit?.let { "Reached at $it ${chain.unit}" } ?: "Alert at or below ${watch.limit} ${chain.unit}")
            if (chain == selected) {
                val limit = chain.limit(input.replace(',', '.'))
                OutlinedTextField(input, { input = it }, label = { Text("Target in ${chain.unit}") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true,
                    isError = input.isNotEmpty() && limit == null)
                if (input.isNotEmpty() && limit == null) Text("Enter a positive rate in ${chain.unit}.", color = Red)
                val sample = samples[chain]
                val now = Instant.now()
                if (limit != null && sample != null && sample.time in now.minusSeconds(90)..now &&
                    sample.rate.toBigDecimal() <= limit.toBigDecimal()) {
                    Text("This rate already meets your target. The alert could fire on the next check.", color = Red, fontSize = 14.sp)
                }
                Action(if (watch == null) "Set alert" else "Replace alert", Aqua, limit != null) {
                    if (limit != null) GasTracker.set(context, chain, GasWatch(limit))
                    selected = null
                }
                if (watch != null) TextButton(onClick = { GasTracker.set(context, chain, null); selected = null }) { Text("Remove alert") }
            }
        }
    }
    Text("Checks every minute while open. Android schedules background checks, so brief drops can be missed.", color = Muted)
    if (Build.VERSION.SDK_INT >= 33) {
        TextButton(onClick = { notifications.launch(Manifest.permission.POST_NOTIFICATIONS) }) { Text("Enable notifications") }
        if (permission.isNotEmpty()) Text(permission)
    }
}
