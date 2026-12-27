package com.swapper.android

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// A separate task keeps a widget tap from resuming an in-progress wallet review.
// This activity never constructs SwapModel or a wallet client.
class WidgetActivity : ComponentActivity() {
    private var request by mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        if (!accept(intent)) return
        setContent {
            val dark = Appearance.read(this).dark(isSystemInDarkTheme())
            SideEffect {
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = !dark
                    isAppearanceLightNavigationBars = !dark
                }
            }
            SwapperTheme(dark) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                    PaperBackground()
                    // A second tap on SOL should reopen SOL even after browsing other markets.
                    key(request) {
                        val link = request?.dataString
                        Column(Modifier.widthIn(max = 540.dp).fillMaxWidth().safeDrawingPadding()
                            .verticalScroll(rememberScrollState()).padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            val asset = WidgetLinks.market(link)
                            if (asset != null) {
                                MarketPulsePanel(PulseQuery(listOf(asset)), "Market prices", close = ::finish)
                            } else if (link == WidgetLinks.orders) {
                                val book = (application as SwapperApplication).orders
                                StatusDetail(book, ::finish) { OrderWidget.update(this@WidgetActivity, book) }
                            }
                        }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (accept(intent)) setIntent(intent)
    }

    private fun accept(intent: Intent): Boolean {
        val url = intent.dataString
        if (intent.action != Intent.ACTION_VIEW || (url != WidgetLinks.orders && WidgetLinks.market(url) == null)) {
            finish()
            return false
        }
        request = intent
        return true
    }
}

@Composable
internal fun StatusDetail(book: OrderBook, close: () -> Unit, update: () -> Unit) {
    val orders by book.orders.collectAsState()
    val id = remember { SavedSwap.current(orders)?.id }
    val item = orders.firstOrNull { it.id == id }
    val scope = rememberCoroutineScope()
    var checking by remember { mutableStateOf(false) }
    var checked by remember { mutableStateOf<Instant?>(null) }
    var failed by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Title("Swap tracker", 26, Modifier.weight(1f))
        TextButton(onClick = close) { Text("Done") }
    }
    Column(Modifier.fillMaxWidth().sticker(CardFill, 22).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (!book.readable) {
            Text("Order history unavailable. Check storage and reopen Swapper.", color = Red)
        } else if (item == null) {
            Title("No swaps yet", 21)
            Text("Your latest active swap appears here. To recover an order, open Orders in Swapper.")
        } else {
            val swap = SavedSwap.from(item)
            Title(swap.pair, 24)
            Text("${item.from.network} to ${item.to.network}", color = Muted)
            Title(swap.status, 20, Modifier.fillMaxWidth().sticker(Mint, 14, 1).padding(12.dp))
            val stamp = checked?.let { DateTimeFormatter.ofPattern("MMM d, HH:mm:ss").withZone(ZoneId.systemDefault()).format(it) }
            Text(when {
                failed -> "Could not verify the status. Showing the last saved update."
                stamp != null -> "Checked $stamp"
                else -> "Last saved status. This view does not update in the background."
            }, color = if (failed) Red else Muted)
            if (!item.order.status.terminal) {
                Action(if (checking) "Checking..." else "Check status", enabled = !checking) {
                    checking = true
                    scope.launch {
                        try {
                            val fresh = available { book.refresh(item.id) }
                            failed = fresh == null
                            if (fresh != null) {
                                checked = Instant.now()
                                update()
                            }
                        } finally { checking = false }
                    }
                }
            }
            Text("Open Orders in Swapper for details. If you already paid, do not send again.", color = Muted)
        }
    }
}
