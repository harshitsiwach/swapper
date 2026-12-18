package com.swapper.android

import org.json.JSONArray
import org.json.JSONObject

internal enum class BoardSection(val title: String, val source: String) {
    Sentiment("Bitcoin sentiment", "Alternative.me"),
    Trending("Trending searches", "CoinGecko"),
    News("Market headlines", "CoinDesk and Decrypt"),
    Volume("Trading volume", "CoinGecko"),
    Ecosystem("Chain TVL", "DefiLlama")
}

internal data class MarketBoard(
    val assets: List<Asset> = PulseQuery.supported.take(3),
    val period: PulsePeriod = PulsePeriod.Day,
    val lens: PulseLens = PulseLens.Move,
    val sections: List<BoardSection> = BoardSection.entries,
    val intelFirst: Boolean = false
) {
    val title get() = if (assets.size > 3) "${assets.size} markets" else assets.joinToString(" + ") { it.ticker }
    val valid get() = assets.isNotEmpty() && PulseQuery.supported.containsAll(assets) && assets.distinct() == assets &&
        period in listOf(PulsePeriod.Day, PulsePeriod.Week) && sections.distinct() == sections && (!intelFirst || sections.isNotEmpty())
}

// Only known markets and read-only modules can enter a draft. An unsupported
// board request must not fall through to the swap parser.
internal sealed interface BoardIntent {
    data object Open : BoardIntent
    data object Invalid : BoardIntent
    data class Preview(val board: MarketBoard, val chooseLens: Boolean) : BoardIntent

    companion object {
        private val modules = mapOf(
            "news" to BoardSection.News, "headlines" to BoardSection.News, "stories" to BoardSection.News,
            "sentiment" to BoardSection.Sentiment, "mood" to BoardSection.Sentiment, "fear" to BoardSection.Sentiment,
            "greed" to BoardSection.Sentiment, "trending" to BoardSection.Trending, "trends" to BoardSection.Trending,
            "searches" to BoardSection.Trending, "volume" to BoardSection.Volume, "volumes" to BoardSection.Volume,
            "tvl" to BoardSection.Ecosystem, "ecosystem" to BoardSection.Ecosystem, "ecosystems" to BoardSection.Ecosystem
        )
        private val separators = Regex("[\\s,&+:]+")
        private val open = Regex("(?:open |show (?:me )?)?my (?:board|dashboard)s?")
        private val vocabulary = """
            a about add all an and are assets at biggest board boards brief build can chain chains change changes chart charts
            check coins create crypto current daily dashboard dashboards data day display doing drawdown drop drops dip dips
            for from give happening headlines high how i in include including index indicators intel intelligence is it its
            last latest like live locked look low make market markets me movers my new of on one only open or over performance
            please price prices pullback range recent risk risky see show stablecoins stats swappy that the their them these
            this to today tokens top total track tracking trading updates usd value view want watch week weekly what which
            with would you 1d 24h 1w 7d
        """.trim().split(separators).toSet()

        fun parse(text: String, previous: PulseQuery?): BoardIntent? {
            // The provider's rolling volume window is independent of the chart.
            val words = text.trimEnd('.', '?', '!').replace("total value locked", "tvl")
                .replace("stable coins", "stablecoins").replace("7-day", "7d")
                .replace("24-hour", "24h").replace("24 hour", "24h")
                .replace("24h trading volume", "volume").replace("24h volume", "volume")
                .split(separators).filter { it.isNotEmpty() }
            fun has(vararg options: String) = words.any { it in options }
            val board = has("board", "boards", "dashboard", "dashboards")
            if (!board && !has("intel", "intelligence") && words.none { it in modules }) return null
            val command = words.joinToString(" ")
            if (command in setOf("boards", "swappy boards", "open boards", "open swappy boards") || command.matches(open)) return Open
            val assets = mutableListOf<Asset>()
            val sections = mutableListOf<BoardSection>()
            for (word in words) {
                val asset = PulseQuery.asset(word)
                val module = modules[word]
                when {
                    asset != null -> if (asset !in assets) assets += asset
                    module != null -> if (module !in sections) sections += module
                    word !in vocabulary -> return Invalid
                }
            }
            val inherited = has("it", "its", "them", "these") || "this a board" in text
            if (inherited) {
                if (previous == null || assets.isNotEmpty()) return Invalid
                assets.addAll(previous.assets)
            }
            if (has("stablecoins")) {
                if (assets.isNotEmpty()) return Invalid
                assets.addAll(listOf(Asset.EthUSD, Asset.EthTether))
            } else if (assets.isEmpty()) assets.addAll(if (has("all")) PulseQuery.supported else MarketBoard().assets)
            val week = has("week", "weekly", "1w", "7d")
            val day = has("day", "daily", "today", "1d", "24h")
            val range = has("range", "high", "low")
            val dip = has("dip", "dips", "drawdown", "pullback", "drop", "drops")
            val move = has("changes", "change", "performance", "movers")
            if (week && day || listOf(range, dip, move).count { it } > 1) return Invalid
            val focus = has("risk", "risky", "doing", "happening") && !range && !dip && !move
            val lens = when {
                range -> PulseLens.Range
                dip || focus && has("risk", "risky") -> PulseLens.Dip
                else -> PulseLens.Move
            }
            val period = if (week) PulsePeriod.Week else if (day || !inherited) PulsePeriod.Day else previous?.period ?: PulsePeriod.Day
            if (sections.isEmpty() && !has("only")) sections.addAll(BoardSection.entries)
            val draft = MarketBoard(assets, period, lens, sections, intelFirst = !board && sections.isNotEmpty())
            return if (draft.valid) Preview(draft, focus) else Invalid
        }
    }
}

internal data class SavedBoard(val name: String, val board: MarketBoard)

internal data class BoardLibrary(val entries: List<SavedBoard> = emptyList()) {
    fun issue(name: String, replacing: SavedBoard?): String? = when {
        !name.matches(Regex("[A-Za-z0-9][A-Za-z0-9 +&-]{0,23}")) || name.trim() != name ->
            "Use 1-24 characters: letters, numbers, spaces, +, & or -."
        entries.any { it.name.equals(name, ignoreCase = true) && it != replacing } -> "Choose a different board name."
        replacing == null && entries.size >= 8 -> "Remove a board first. You can save up to eight."
        else -> null
    }

    fun saving(entry: SavedBoard, replacing: SavedBoard? = null): BoardLibrary? {
        if (!entry.board.valid || issue(entry.name, replacing) != null || replacing != null && replacing !in entries) return null
        return BoardLibrary(listOf(entry) + entries.filterNot { it == replacing })
    }

    fun removing(entry: SavedBoard) = BoardLibrary(entries - entry)

    // Save registered IDs and layout choices only, never a prompt, prices or fetched text.
    fun encode(): String = JSONArray().apply {
        for ((name, board) in entries) {
            put(JSONObject().put("name", name).put("ids", JSONArray(board.assets.map { it.id }))
                .put("period", board.period.name).put("lens", board.lens.name)
                .put("sections", JSONArray(board.sections.map { it.name })).put("intelFirst", board.intelFirst))
        }
    }.toString()

    companion object {
        const val KEY = "swappy.boards.v1"

        fun restore(raw: String?): BoardLibrary? {
            if (raw == null) return BoardLibrary()
            return runCatching {
                require(raw.length < 16_384)
                val rows = JSONArray(raw)
                require(rows.length() <= 8)
                (rows.length() - 1 downTo 0).fold(BoardLibrary()) { result, i ->
                    val item = rows.getJSONObject(i)
                    val ids = item.getJSONArray("ids")
                    val assets = List(ids.length()) { n -> PulseQuery.supported.single { it.id == ids.get(n) } }
                    val sections = item.getJSONArray("sections")
                    val board = MarketBoard(assets, PulsePeriod.valueOf(item.get("period") as String),
                        PulseLens.valueOf(item.get("lens") as String),
                        List(sections.length()) { BoardSection.valueOf(sections.get(it) as String) },
                        item.get("intelFirst") as Boolean)
                    requireNotNull(result.saving(SavedBoard(item.get("name") as String, board)))
                }
            }.getOrNull()
        }
    }
}
