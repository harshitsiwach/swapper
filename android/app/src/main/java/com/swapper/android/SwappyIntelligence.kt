package com.swapper.android

import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln1p
import kotlin.math.roundToInt

// A model can rank labels, not define new commands, arguments or callbacks.
internal class SwappyIntelligence private constructor(data: JSONObject) {
    data class Hint(val id: String, val title: String, val detail: String, val command: String)

    private val blocked = data.getJSONArray("blocked").strings().toSet()
    private val guide = commands.mapValues { (id, command) ->
        val entry = data.getJSONObject("guide").getJSONObject(id)
        require(entry.getString("command") == command)
        Hint(id, entry.getString("title"), entry.getString("detail"), command)
    }
    // The exact Radar command is not a new classifier label.
    val tools = (guide.values + Hint("radar", "Meme Radar",
        "Compare mint controls with Swappy Shield and preview a round trip in USDC. No wallet or trade.", "Meme Radar")).sortedBy { it.title }
    private val floor: Int
    private val margin: Int
    private val weights: Map<String, IntArray>
    val launches: List<LaunchReading>

    init {
        require(data.getInt("version") == 1 && blocked.isNotEmpty() && data.getJSONObject("guide").length() == commands.size)
        val router = data.getJSONObject("router")
        require(router.getJSONArray("labels").strings() == labels)
        floor = router.getInt("floor")
        margin = router.getInt("margin")
        require(floor in 210..360 && margin in 90..210)
        val table = router.getJSONObject("weights")
        require(table.length() in 1..4096)
        weights = table.keys().asSequence().associateWith { term ->
            val votes = table.getJSONArray(term)
            require(termPattern.matches(term) && votes.length() == labels.size)
            IntArray(votes.length()) { index -> (votes.get(index) as Int).also { require(it in -2048..2048) } }
        }
        val risk = data.getJSONObject("risk")
        val coefficients = risk.getJSONArray("coefficients")
        val cases = risk.getJSONArray("cases")
        val w = DoubleArray(coefficients.length()) { coefficients.getDouble(it) }
        launches = (0 until cases.length()).mapNotNull { i ->
            runCatching { LaunchReading(cases.getJSONObject(i), w) }.getOrNull()
        }
    }

    fun suggest(text: String): Hint? {
        if (text.length > 180 || !plain.matches(text) || CoachRequest.needsTradingLimits(text) ||
            CoachRequest.vagueReply(text)) return null
        val words = letters.findAll(text.lowercase()).map { it.value }.toList()
        if (words.size !in 2..24 || words.any { it.length > 20 || it in blocked }) return null
        for ((index, word) in words.withIndex()) {
            if (word in swapVerbs && (index == 0 || (index == 1 && words[0] == "please") ||
                    words.drop(index + 1).any { it == "to" || it == "into" || it == "for" })) return null
        }
        val scores = IntArray(labels.size)
        val terms = words.toSet() + words.zipWithNext { a, b -> "$a $b" }
        for (term in terms) {
            val votes = weights[term] ?: continue
            for (i in scores.indices) scores[i] += votes[i]
        }
        val ranked = scores.indices.sortedByDescending { scores[it] }
        if (scores[ranked[0]] < floor || scores[ranked[0]] - scores[ranked[1]] < margin) return null
        return guide[labels[ranked[0]]]
    }

    companion object {
        val commands = mapOf(
            "agents" to "Agent dashboard", "alerts" to "Price alerts", "appearance" to "", "autopilot" to "Swappy Autopilot",
            "boards" to "Swappy Boards", "brief" to "Daily brief", "copies" to "My copies", "draft" to "", "gas" to "Gas tracker",
            "lab" to "Strategy lab", "launch" to "Launch replay", "memory" to "Swappy Memory", "paper" to "Paper trading",
            "perps" to "Open perps", "portfolio" to "My portfolio", "practice" to "Practice", "pulse" to "Markets",
            "quote" to "Explain fees", "research" to "Research", "strategies" to "Browse strategies", "tracking" to "", "wallet" to ""
        )
        private val labels = (commands.keys + "other").sorted()
        private val letters = Regex("[a-z]+")
        private val termPattern = Regex("[a-z]{1,20}( [a-z]{1,20})?")
        private val plain = Regex("[a-zA-Z .,?!'-]+")
        private val swapVerbs = setOf("swap", "convert", "trade", "exchange", "bridge")
        private fun JSONArray.strings() = (0 until length()).map { getString(it) }

        fun decode(text: String): SwappyIntelligence? = runCatching { SwappyIntelligence(JSONObject(text)) }.getOrNull()
    }
}

internal class LaunchReading(row: JSONObject, coefficients: DoubleArray) {
    private val start = row.getLong("start")
    val timestamp: String get() = utc.format(Instant.ofEpochSecond(start))
    val buys = row.getInt("buys")
    val sells = row.getInt("sells")
    val idle = row.getInt("idle")
    val largest = row.getInt("largest")
    val reserve = units(row, "reserve")
    val peak = units(row, "peak")
    val low = units(row, "low")
    val halved = low * 2 <= reserve
    val estimate: Int

    init {
        require(coefficients.size == 7 && coefficients.all { it.isFinite() && abs(it) <= 20 })
        require(start in 1..4_102_444_800L && buys in 1..10000 && sells in 0..10000 && idle in 1..60 &&
            largest in 0..10000 && reserve >= 100_000_000L && peak >= reserve)
        // Only the first minute feeds the score. Use integer lamports for the recorded outcome.
        val drawdown = (peak - reserve) * 10000 / peak
        val features = doubleArrayOf(1.0, ln1p((reserve / 1_000_000).toDouble()), ln1p(buys.toDouble()),
            ln1p(sells.toDouble()), drawdown / 10000.0, largest / 10000.0, idle / 60.0)
        val score = features.indices.sumOf { features[it] * coefficients[it] }
        estimate = (100 / (1 + exp(-score))).roundToInt()
    }

    companion object {
        private val utc = DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm:ss 'UTC'", Locale.ROOT).withZone(ZoneOffset.UTC)
        private val digits = Regex("[0-9]{1,12}")
        private fun units(row: JSONObject, name: String) =
            (row.get(name) as String).also { require(digits.matches(it)) }.toLong()

        fun amount(units: Long): String = if (units in 1L until 1_000_000L) "<0.001 SOL" else
            BigDecimal.valueOf((units + 500_000) / 1_000_000, 3).stripTrailingZeros().toPlainString() + " SOL"
    }
}
