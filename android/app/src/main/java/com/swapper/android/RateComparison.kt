package com.swapper.android

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.net.URL
import java.time.Instant
import javax.net.ssl.HttpsURLConnection

data class RouteEstimate(
    val venues: List<String>, val via: List<String>, val output: BigDecimal,
    val expires: Instant, val selected: Boolean = false
)

// Only costed quotes, never the graph's preliminary rankings or raw hop amounts.
internal fun routeEstimates(audit: JSONObject?, pair: SwapPair, input: String): List<RouteEstimate> = buildList {
    val groups = listOf(audit?.optJSONObject("single_hop")?.optJSONArray("candidates"),
        audit?.optJSONObject("multi_hop")?.optJSONArray("routes"))
    for (group in groups.filterNotNull()) for (index in 0 until group.length()) {
        val item = group.optJSONObject(index) ?: continue
        if (item.optString("status") != "quoted" || item.opt("best") != false) continue
        val q = item.optJSONObject("quote") ?: continue
        if (q.optString("format", "formatted") != "formatted" || q.optString("from") != pair.from.id ||
            q.optString("to") != pair.to.id || exactAmount(q.opt("amount_in") as? String ?: "", pair.from.decimals) != input) continue
        val net = exactAmount(q.opt("estimated_amount_out") as? String ?: "", pair.to.decimals) ?: continue
        val expiry = runCatching { Instant.parse(q.optString("expires_at")) }.getOrNull() ?: continue
        val path = q.optJSONArray("route") ?: continue
        val hops = (0 until path.length()).mapNotNull(path::optJSONObject).filter { it.optString("type") == "venue" }
        if (hops.isEmpty() || hops.any { it.optString("venue").isBlank() || it.optString("to").isBlank() }) continue
        add(RouteEstimate(hops.map { it.optString("venue") }, hops.dropLast(1).map { it.optString("to") },
            net.toBigDecimal(), expiry))
    }
}

fun Quote.ranked(now: Instant): List<RouteEstimate> {
    if (expires <= now) return emptyList()
    val selected = RouteEstimate(hops.map { it.venue }, hops.dropLast(1).map { it.to }, output.toBigDecimal(), expires, true)
    return (listOf(selected) + alternatives.filter { it.expires > now }.sortedByDescending { it.output })
        .distinctBy { it.venues to it.via }.sortedByDescending { it.output }
}

internal suspend fun readPublicJson(url: String, body: JSONObject? = null): JSONObject = withContext(Dispatchers.IO) {
    val connection = URL(url).openConnection() as HttpsURLConnection
    try {
        connection.instanceFollowRedirects = false
        connection.useCaches = false
        connection.connectTimeout = 6_000
        connection.readTimeout = 8_000
        if (body != null) {
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
        }
        require(connection.responseCode == 200)
        JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
    } finally {
        connection.disconnect()
    }
}

internal fun Quote.impact(data: JSONObject, checked: Instant, now: Instant): String? {
    if (checked > now || checked.plusSeconds(90) < now || expires <= now || data.optString("currency") != "USD") return null
    fun rate(ticker: String): BigDecimal? {
        val raw = data.optJSONObject("rates")?.opt(ticker) as? String ?: return null
        return exactAmount(raw, 18)?.toBigDecimal()
    }
    if (rate("USD")?.compareTo(BigDecimal.ONE) != 0) return null
    val net = output.toBigDecimal() * (rate(pair.from.ticker) ?: return null)
    val reference = amount.toBigDecimal() * (rate(pair.to.ticker) ?: return null)
    val delta = net - reference
    val value = delta.abs().movePointRight(2).divide(reference, 2, RoundingMode.HALF_UP)
    val sign = when (delta.signum()) { -1 -> "-"; 1 -> "+"; else -> "" }
    return sign + (if (sign.isNotEmpty() && value.signum() == 0) "<0.01" else value.toPlainString()) + "%"
}

@Composable
internal fun RateComparison(quote: Quote) {
    var expanded by remember(quote) { mutableStateOf(false) }
    var instant by remember(quote) { mutableStateOf(Instant.now()) }
    var reference by remember(quote) { mutableStateOf<Pair<JSONObject, Instant>?>(null) }
    var loading by remember(quote) { mutableStateOf(true) }
    LaunchedEffect(quote) {
        while (Instant.now() < quote.expires) {
            val started = Instant.now()
            reference = try {
                readPublicJson("https://api.coinbase.com/v2/exchange-rates?currency=USD").getJSONObject("data") to started
            } catch (_: Exception) { ensureActive(); null }
            loading = false
            delay(60_000)
        }
    }
    LaunchedEffect(quote) {
        while (instant < quote.expires) { delay(5_000); instant = Instant.now() }
    }
    val rows = quote.ranked(instant)
    val impact = reference?.let { quote.impact(it.first, it.second, instant) }
    Column(Modifier.fillMaxWidth().sticker(Mint, 16).padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Title("Price impact: ${impact ?: if (loading) "Checking..." else "Unavailable"}", 16)
        Text("Net output vs. Coinbase, including route costs. Not slippage or a wallet fee.", fontSize = 13.sp, color = Muted)
        if (rows.size > 1) {
            val gap = rows[0].output - rows[1].output
            Text(when {
                !rows[0].selected -> "A higher estimate was reported. Rift's pick is shown above."
                gap.signum() == 0 -> "Best estimates tied"
                else -> "Best estimate: ${gap.toPlainString()} ${quote.pair.to.ticker} more than next"
            }, fontWeight = FontWeight.Bold)
            TextButton(onClick = { expanded = !expanded }) {
                Title(if (expanded) "Hide comparison" else "Compare ${rows.size} routes", 17)
            }
            if (expanded) {
                rows.forEach { row ->
                    HorizontalDivider()
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        VenueIcon(row.venues.firstOrNull().orEmpty())
                        Text(row.venues.joinToString(" > ") { it.replace('_', ' ') } +
                            if (row.selected) " (Rift pick)" else "", fontWeight = FontWeight.Bold)
                    }
                    if (row.via.isNotEmpty()) Text("Via ${row.via.joinToString(" > ")}", fontSize = 13.sp, color = Muted)
                    Text("${row.output.toPlainString()} ${quote.pair.to.ticker}", fontFamily = FontFamily.Monospace)
                }
                Text("Comparison only. Rift re-prices at execution.", fontSize = 13.sp)
            }
        } else Text("No comparable route returned.", fontSize = 13.sp)
    }
}
