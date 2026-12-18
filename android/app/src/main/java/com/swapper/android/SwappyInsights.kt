package com.swapper.android

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant

@Composable
internal fun ExplainQuoteButton(quote: Quote) {
    var showing by remember(quote) { mutableStateOf(false) }
    TextButton(onClick = { showing = true }) {
        Image(painterResource(R.drawable.swappyhello), null, Modifier.size(38.dp))
        Spacer(Modifier.width(8.dp))
        Title("Explain this quote", 17)
    }
    if (showing) AnswerSheet(false, { showing = false }) { QuoteAnswer(quote, false) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AnswerSheet(privateData: Boolean, close: () -> Unit, content: @Composable () -> Unit) {
    ModalBottomSheet(onDismissRequest = close, containerColor = Paper,
        properties = ModalBottomSheetProperties(securePolicy =
            if (privateData) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 22.dp)
            .padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            content()
            Action("Done", Gold, onClick = close)
        }
    }
}

@Composable
internal fun InsightSheet(question: SwappyQuestion, model: SwapModel, close: () -> Unit) {
    if (question == SwappyQuestion.LastOrder) {
        val history by model.book.orders.collectAsState()
        AnswerSheet(true, close) {
            LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { close() }
            Answer(SwappyAnswer.lastOrder(history.firstOrNull(), Instant.now()), "Latest order on this device")
        }
        return
    }
    val balances = question != SwappyQuestion.Explain && question != SwappyQuestion.Fees
    AnswerSheet(balances, close) {
        if (balances) {
            LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { close() }
            if (model.hideBalances) {
                ReplyHeading("Balances hidden", "Privacy is on", R.drawable.swappyhello)
                Text("Turn off Hide balances in the wallet panel to check holdings.")
            } else {
                val scope = model.balanceScope
                key(scope) { BalanceAnswer(question, scope) }
            }
        } else QuoteAnswer(model.quote, question == SwappyQuestion.Fees)
    }
}

@Composable
private fun QuoteAnswer(quote: Quote?, fees: Boolean) {
    var now by remember(quote) { mutableStateOf(Instant.now()) }
    LaunchedEffect(quote) {
        while (quote != null && now < quote.expires) {
            delay(1_000)
            now = Instant.now()
        }
    }
    Answer(SwappyAnswer.quote(quote, fees, now), "Swap screen · Rift estimate")
}

@Composable
private fun BalanceAnswer(question: SwappyQuestion, scope: BalanceScope) {
    var request by remember { mutableIntStateOf(0) }
    var result by remember { mutableStateOf<SwappyAnswer?>(null) }
    val networks = scope.owners(Instant.now()).keys.filter { chain ->
        Asset.entries.any { it.network == chain.token.network && question.matches(it) }
    }
    if (networks.isEmpty()) {
        Answer(SwappyAnswer.noWallet, "Portfolio")
        return
    }
    LaunchedEffect(request) {
        if (request == 0) return@LaunchedEffect
        val answer = withTimeoutOrNull(30_000) { WalletBalances.read(scope, question) }
            ?: SwappyAnswer("Check timed out", emptyList(), "No total shown. Check your connection and retry.")
        result = if (scope.owners(Instant.now()).keys.containsAll(networks)) answer else SwappyAnswer.noWallet
        delay(90_000)
        result = null
        request = 0
    }
    val answer = result
    when {
        answer != null -> Answer(answer, "Wallet snapshot · Just checked")
        request != 0 -> Busy("Checking balances...")
        else -> {
            ReplyHeading("Check balances?", "Read only · No signing", R.drawable.swappyhello)
            Text(networks.joinToString(" · ") { it.token.network }, Modifier.fillMaxWidth().sticker(Mint).padding(14.dp))
            Text("Public RPC providers will receive your approved addresses on these networks. Coinbase provides USD prices without receiving wallet data. Nothing goes to Rift or the AI model.")
        }
    }
    if (answer != null || request == 0) Action(if (answer == null) "Check balances" else "Refresh balances", Aqua) {
        result = null
        request++
    }
}

@Composable
private fun Answer(answer: SwappyAnswer, subtitle: String) {
    ReplyHeading(answer.title, subtitle, if (answer.lines.isEmpty()) R.drawable.swappyhelp else R.drawable.swappyhello)
    if (answer.lines.isNotEmpty()) {
        Column(Modifier.fillMaxWidth().sticker(Color.White).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            answer.lines.forEachIndexed { index, line ->
                if (index > 0) HorizontalDivider()
                Text(line)
            }
        }
    }
    Text(answer.note, color = Muted)
}
