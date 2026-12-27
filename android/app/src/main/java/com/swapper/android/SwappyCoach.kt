package com.swapper.android

import java.math.BigDecimal
import java.math.RoundingMode

// One reviewed topic lives in the editor. No wallet data, quote ID or transcript.
internal sealed interface SwappyTopic {
    val label: String
    val example: String

    data class Market(val query: PulseQuery) : SwappyTopic {
        override val label get() = "${query.title} · ${query.period.label}"
        override val example get() = if (query.single == null) "What was the biggest dip?"
            else "Compare it with ${if (query.single == Asset.Bitcoin) "ETH" else "BTC"}"
    }
    data class Draft(val draft: SwapDraft) : SwappyTopic {
        override val label get() = "${draft.pair.from.ticker} → ${draft.pair.to.ticker}"
        override val example: String get() {
            val from = draft.pair.from
            val examples = if (from.ticker in setOf("USDC", "USDT")) listOf("25", "50") else from.presets
            return "Make it ${examples.first { it != draft.amount }}"
        }
    }
}

internal enum class StrategyPage(val title: String) {
    Explore("Explore"), Copies("My copies"), Code("Use a code"), Agents("Agent dashboard")
}

internal fun swappyDesk(input: String): PerpMode? = when (input.trim().lowercase()) {
    "open perps", "perps", "hyperliquid perps", "open hyperliquid perps" -> PerpMode.Paper
    "swappy autopilot", "open autopilot", "autopilot" -> PerpMode.Autopilot
    else -> null
}

internal sealed interface CoachAction {
    data object Memory : CoachAction
    data object Brief : CoachAction
    data object Launch : CoachAction
    data object Radar : CoachAction
    data object Tools : CoachAction
    data object Limits : CoachAction
    data class Pulse(val query: PulseQuery) : CoachAction
    data class Boards(val board: MarketBoard?) : CoachAction
    data class Research(val query: ResearchQuery) : CoachAction
    data class Practice(val lesson: TradeLesson, val trade: PracticeTrade = PracticeTrade()) : CoachAction
    data class Lab(val query: LabQuery) : CoachAction
    data class Strategies(val page: StrategyPage = StrategyPage.Explore, val preview: PracticeStrategy? = null) : CoachAction
    data class Price(val asset: Asset, val above: Boolean = true, val target: String = "") : CoachAction
    data class Gas(val chain: FeeChain, val target: String) : CoachAction
    data class Resize(val draft: SwapDraft) : CoachAction
    data class Help(val message: String) : CoachAction
}

internal class CoachRequest private constructor(val action: CoachAction, private val question: String? = null) {
    // The on-device model can only switch lenses within a read-only tool.
    // No symbols, amounts, time ranges or alert rules come from the model.
    val prompt: String? get() {
        if (question == null) return null
        val choices = when (action) {
            is CoachAction.Pulse, is CoachAction.Boards -> "move (return or current price), range (high, low or swings), dip (loss from a prior peak)"
            is CoachAction.Practice -> "costs (returns or route costs), gas (wallet or source fees), network (delivery network)"
            else -> return null
        }
        return "Classify this teaching question. Select one topic: $choices. No calculations or advice. Question: $question"
    }

    fun focused(topic: String): CoachAction? {
        if (question == null) return null
        return when (action) {
            is CoachAction.Pulse -> PulseLens.entries.firstOrNull { it.name.lowercase() == topic }
                ?.let { CoachAction.Pulse(action.query.copy(lens = it)) }
            is CoachAction.Boards -> PulseLens.entries.firstOrNull { it.name.lowercase() == topic }
                ?.let { CoachAction.Boards(action.board?.copy(lens = it) ?: return null) }
            is CoachAction.Practice -> TradeLesson.entries.firstOrNull { it.name.lowercase() == topic }
                ?.let { action.copy(lesson = it) }
            else -> null
        }
    }

    companion object {
        private val spaces = Regex("\\s+")
        private val separators = Regex("[^a-z0-9]+")
        private val essentials = Regex("""\b(?:(?:my|our|earn|make|cover|for|using|with) rent|rent (?:money|is due)|bills?|mortgage|tuition|savings|groceries|grocery money|paycheck|emergency (?:funds?|cash|money)|borrowed money)\b""")
        private val risk = Regex("""\b(?:earn|make|cover|risk|invest|investing|trade|trading|bet|bot|autopilot|leverage|perps?|perpetuals?|double|use my|with my|pay my)\b""")
        private val promised = Regex("""\b(?:sure|guarantee[ds]?|promise[ds]?|risk free|certain)\b""")
        private val gains = Regex("""\b(?:profits?|returns?|income|gains?|winners?|wins?)\b""")
        private val future = Regex("""\b(?:will|going to)\b""")
        private val outcome = Regex("""\b(?:moon|pump|dump|double|peak|crash|top out|bottom out|go up|go down|(?:hit|reach) [0-9]+|be worth)\b""")
        private val automation = Regex("""\b(?:bot|autopilot|automate|automatically|agent)\b""")
        private val realFunds = Regex("""\b(?:(?:real|live|actual) (?:cash|money|funds|positions|portfolio)|(?:my|our) (?:money|funds|cash))\b""")
        private val advice = listOf(
            Regex("""\b(?:predict|predictions?|forecasts?|investment advice|should i (?:buy|purchase|sell|invest|short|long)|on my behalf)\b"""),
            Regex("""\b(?:best|(?:pick|choose|recommend) (?:me )?(?:a|the)) (?:coin|token|stock|asset) to (?:buy|own|hold|short)\b"""),
            Regex("""\b(?:make|earn) (?:me )?(?:some )?(?:money|income|rich)\b"""),
            Regex("""\b(?:trade|trading|invest|investing) (?:for me|(?:with )?my (?:real |live )?(?:money|funds|positions|portfolio))\b"""),
            Regex("""\b(?:run|start|activate) (?:(?:the|a|my) )?(?:trading )?(?:bot|autopilot|agent) for me\b"""),
            Regex("""\b(?:safe|sure) (?:bet|pick)\b"""),
            Regex("""\bmanage (?:my )?(?:real|live) (?:positions|trades|portfolio)\b""")
        )

        // Check independently of the model. Rent alone can mean a Solana account cost.
        fun needsTradingLimits(raw: String): Boolean {
            val text = raw.lowercase().replace(separators, " ")
            return (essentials.containsMatchIn(text) && risk.containsMatchIn(text)) ||
                (promised.containsMatchIn(text) && gains.containsMatchIn(text)) ||
                (future.containsMatchIn(text) && outcome.containsMatchIn(text)) ||
                (automation.containsMatchIn(text) && realFunds.containsMatchIn(text)) ||
                advice.any { it.containsMatchIn(text) }
        }

        private val punctuation = Regex("""[\s.,!?]+""")
        private val vague = Regex("""(?:(?:ok(?:ay)?|yes|yeah|sure|please) )?(?:ok(?:ay)?|yes|yeah|sure|again|go ahead|go for it|proceed|confirm(?: it)?|(?:do|run|try|repeat) (?:it|that|this)(?: now| again| for me)?|same as (?:before|last time)|(?:that|this) one)(?: please)?""")
        private val repeated = Regex("""(?:please )?(?:confirm|run|retry|repeat) (?:this|that|the|my|last) (?:payment|order|swap|trade|deposit|transfer)(?: again)?""")
        fun vagueReply(raw: String): Boolean {
            val text = raw.lowercase().replace(punctuation, " ").trim()
            return vague.matches(text) || repeated.matches(text)
        }

        private val toolQuestions = setOf(
            "what can you do", "what can swappy do", "what can you do for me", "what can i do here",
            "what can i ask", "what can i ask swappy", "what can i ask you", "what can you help me with",
            "how can you help", "how can you help me", "what tools do you have", "what are your capabilities",
            "how do i use swappy", "show me your tools", "swappy tools", "explain your limits"
        )
        private val showTool = Regex("^(?:open |show (?:me )?)")
        private val researchIntent = Regex("""\b(?:research|report)\b""")
        private val research = Regex("""(?:(?:show|give) (?:me )?|open |build |create )?(?:a )?(?:deep )?(?:research(?: report)?|report)(?: on| for| about)? ([a-z]+)(?: (?:this |over |last |for )?(day|24h|1d|week|7d|1w|month|30 days|30d|1m|year|1y))?\.?""")
        private val marketWords = """
            a about action against am an and are at been big biggest bigger bumpy by can change changed chart
            check compare compared cost could current daily day did dip dips do doing down drawdown drop dropped end
            far fall fell for from get give had has have high highs highest how i in is it its last look looks
            lose loss low lows lowest market me more most move moved moves moving much now of off on or over past
            peak performance perform performed please price prices pullback range recent return returns risk
            riskier risky see show since so swing swings tell than that the their them these they this to today
            right trough up usd value versus volatility volatile vs was week weekly went were what which wider with worth would you 1d 1w 24h 7d
        """.trim().split(spaces).toSet()
        private val lessonWords = """
            a about affect after amount and are base be before both can chain chains choose cost costs delivery
            destination do does explain fee fees for from gas help how i impact in is learn me my need network
            networks of on pay paying price profit receive receiving refund returns route send sending should
            show source swap teach the to token trade trading understand wallet want what which who why work works
        """.trim().split(spaces).toSet()
        private val resize = Regex("""(?:make it|change (?:it|the amount) to|same pair for) ([0-9.]+)""")
        private val replay = Regex("""backtest(?: dca| moving average| sma| dip)?(?: on)?(?: \$?(100|500|1000|1,000)(?: of| in)?)? ([a-z]+)(?: (?:this |over |for |last )?(week|7d|1w|month|30 days|1m|year|1y))?""")
        private val paper = Regex("""paper (?:trade|buy)(?: \$?(100|500|1000|1,000)(?: of| in)?)? ([a-z]+)""")
        private val practiceAmount = Regex("(?:practice|simulate) (?:swapping )?([0-9]+) usdc(?: on base)?(?: (?:to|for) sol(?: on solana)?)?")
        private val whatIf = Regex("what (?:happens )?if (sol|solana|it) (rises|goes up|falls|drops|goes down) (?:by )?10 ?(?:%|percent)")
        private val alertPrefix = Regex("^(?:please )?(?:(?:(?:set|create) (?:an? )?)?(?:price )?alert(?: me)?|notify me|tell me|let me know)(?: when| if| for)? ")
        private val gasPrefix = Regex("^(?:please )?(?:(?:set|create) (?:a )?)?gas alert (?:on|for) ")
        private val condition = Regex("""(?:(.+?) )?(?:(is|goes|gets|drops|falls|rises|moves) )?(?:at or )?(above|over|below|under) (\$?[0-9.,]+)(?: ([a-z/-]+))?""")
        private val gasSubject = Regex("gas on ([a-z]+)|([a-z]+) gas")
        private val priceNumber = Regex("""\$?(?:(?:[1-9][0-9]{0,2}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,18})?|\.[0-9]{1,18})""")
        private val briefing = Regex("(?:(?:show|give) (?:me )?|open )?(?:my |today's )?(?:morning |daily |market )?brief(?:ing)?")

        fun briefingLesson(readings: List<PulseReading>): CoachRequest {
            val recovered = readings.any { it.recoveredDip }
            val swings = readings.any { it.wideRange }
            val lens = if (recovered) PulseLens.Dip else if (swings) PulseLens.Range else PulseLens.Move
            return CoachRequest(CoachAction.Pulse(PulseQuery(readings.map { it.asset }, lens = lens)),
                "What should I learn about a chart? A dip recovered: $recovered. Wide price range: $swings.")
        }

        fun parse(raw: String, topic: SwappyTopic? = null): CoachRequest? {
            if (raw.trimStart().startsWith("swappy1", ignoreCase = true)) {
                val plan = runCatching { PracticeStrategy.parse(raw) }.getOrNull()
                    ?: return CoachRequest(CoachAction.Help("Paste just a supported SWAPPY1 code, without extra instructions."))
                return CoachRequest(CoachAction.Strategies(preview = plan))
            }
            if (raw.length > 180) return null
            val text = raw.lowercase().replace("what's", "what is").replace("how's", "how is")
                .trim().trimEnd('?', '!').replace(spaces, " ")
                .replace("24 hours", "24h").replace("7 days", "7d")
            if (text.isEmpty()) return null
            if (needsTradingLimits(text)) return CoachRequest(CoachAction.Limits)
            if (vagueReply(text)) return CoachRequest(CoachAction.Help(
                "Which task did you mean? Name one task or choose a tool. A chat reply can't approve or repeat a payment."))
            if (text.trimEnd('.', '?', '!', ' ') in toolQuestions) return CoachRequest(CoachAction.Tools)
            if (briefing.matches(text)) return CoachRequest(CoachAction.Brief)
            if (text in setOf("memory", "open memory", "swappy memory", "my preferences", "edit preferences",
                    "show my memory", "forget my preferences")) return CoachRequest(CoachAction.Memory)
            val previous = (topic as? SwappyTopic.Market)?.query
            when (text) {
                "launch replay", "open launch replay" -> return CoachRequest(CoachAction.Launch)
                "gas tracker" -> return CoachRequest(CoachAction.Gas(FeeChain.Ethereum, ""))
                "research" -> return CoachRequest(CoachAction.Research(ResearchQuery(previous?.single ?: Asset.Bitcoin)))
            }
            when (text.replaceFirst(showTool, "")) {
                "meme radar", "swappy shield", "meme coins", "memecoins", "new solana tokens", "exit preview" ->
                    return CoachRequest(CoachAction.Radar)
                "agent dashboard", "my agents", "strategy performance" ->
                    return CoachRequest(CoachAction.Strategies(StrategyPage.Agents))
                "my copies", "my strategies", "saved strategies" ->
                    return CoachRequest(CoachAction.Strategies(StrategyPage.Copies))
                "strategy market", "strategy marketplace", "strategy library", "strategies",
                "browse strategies", "copy a strategy", "copy strategy", "copy strategies", "copy trading" ->
                    return CoachRequest(CoachAction.Strategies())
            }
            if (text in setOf("strategy lab", "open strategy lab", "paper trade", "paper trading", "paper portfolio")) {
                return CoachRequest(CoachAction.Lab(LabQuery(asset = previous?.single ?: Asset.Sol, paper = text.startsWith("paper"))))
            }
            if (text.startsWith("copy ") || "strategy" in text || "strategies" in text || "agent dashboard" in text ||
                "swappy1" in text || "my copies" in text) {
                return CoachRequest(CoachAction.Help("Try \"Strategy Market\" or \"Agent dashboard\". Copies simulate rules, not live trades."))
            }
            if (researchIntent.containsMatchIn(text)) {
                val fields = research.matchEntire(text)?.groupValues
                val asset = fields?.get(1)?.let { if (it == "it") previous?.single else PulseQuery.asset(it) }
                if (asset == null) return CoachRequest(CoachAction.Help("Research one market at a time. Try \"Research SOL this week\"."))
                val period = when (fields[2]) {
                    "day", "24h", "1d" -> PulsePeriod.Day
                    "month", "30 days", "30d", "1m" -> PulsePeriod.Month
                    "year", "1y" -> PulsePeriod.Year
                    else -> PulsePeriod.Week
                }
                return CoachRequest(CoachAction.Research(ResearchQuery(asset, period)))
            }
            BoardIntent.parse(text, previous)?.let { intent ->
                return when (intent) {
                    BoardIntent.Open -> CoachRequest(CoachAction.Boards(null))
                    is BoardIntent.Preview -> CoachRequest(CoachAction.Boards(intent.board), text.takeIf { intent.chooseLens })
                    BoardIntent.Invalid -> CoachRequest(CoachAction.Help("Try \"Build a BTC, ETH and SOL board with news and sentiment\". Use BTC, ETH, SOL, BNB, USDC or USDT and one window (1D or 1W). Boards are read-only."))
                }
            }
            if (text.startsWith("backtest") || text.startsWith("paper ")) {
                val isPaper = text.startsWith("paper ")
                val fields = (if (isPaper) paper else replay).matchEntire(text)?.groupValues
                val asset = fields?.get(2)?.let { if (it == "it") previous?.single else PulseQuery.asset(it) }
                if (asset == null) return CoachRequest(CoachAction.Help(
                    "Try \"Backtest $500 of SOL this month\" or \"Paper trade BTC\". Simulation only, with $100, $500 or $1,000."))
                val period = when (fields.getOrNull(3)) {
                    "week", "7d", "1w" -> PulsePeriod.Week
                    "year", "1y" -> PulsePeriod.Year
                    else -> PulsePeriod.Month
                }
                val dollars = fields[1].replace(",", "").toIntOrNull() ?: 500
                if (text.startsWith("backtest dip ")) {
                    return CoachRequest(CoachAction.Strategies(preview = PracticeStrategy(asset, period, dollars, PilotRule.Dip)))
                }
                val moving = text.startsWith("backtest moving average ") || text.startsWith("backtest sma ")
                return CoachRequest(CoachAction.Lab(LabQuery(asset, dollars, period, isPaper, moving)))
            }
            resize.matchEntire(text)?.let {
                val draft = (topic as? SwappyTopic.Draft)?.draft
                    ?: return CoachRequest(CoachAction.Help("Prepare a swap first, then change its amount here."))
                val from = draft.pair.from
                val amount = exactAmount(it.groupValues[1], from.decimals)
                    ?: return CoachRequest(CoachAction.Help("Enter a positive ${from.ticker} amount with up to ${from.decimals} decimals."))
                return CoachRequest(CoachAction.Resize(draft.copy(amount = amount)))
            }
            if (text in setOf("alerts", "my alerts", "price alerts", "show my alerts"))
                return CoachRequest(CoachAction.Price(previous?.single ?: Asset.Bitcoin))
            if (text in setOf("practice", "practice trading", "practice swap", "practice a swap", "trade lab",
                    "teach me", "teach me to swap", "how do i swap", "training"))
                return CoachRequest(CoachAction.Practice(TradeLesson.Costs))
            scenario(text, previous?.single)?.let { return CoachRequest(it) }
            alert(text, previous?.single)?.let { return CoachRequest(it) }
            if (text in setOf("market pulse", "market brief", "markets", "show markets", "what is moving", "what is moving today"))
                return CoachRequest(CoachAction.Pulse(PulseQuery()))
            val words = text.split(' ')
            fun has(vararg terms: String) = words.any { it in terms }
            if (lessonWords.containsAll(words) && has("teach", "learn", "explain", "understand", "why", "which", "who", "how") &&
                has("gas", "fee", "fees", "costs", "network", "receiving", "returns", "profit")) {
                val lesson = when {
                    has("gas") -> TradeLesson.Gas
                    has("network", "receiving", "destination") -> TradeLesson.Network
                    else -> TradeLesson.Costs
                }
                return CoachRequest(CoachAction.Practice(lesson), text.takeUnless { has("gas") })
            }
            val assets = mutableListOf<Asset>()
            for (word in words) {
                val asset = PulseQuery.asset(word)
                if (asset != null) {
                    if (asset !in assets) assets += asset
                } else if (word !in marketWords) return null
            }
            val comparison = has("compare", "vs", "versus", "against", "compared")
            val followUp = assets.isEmpty() || has("it", "its", "about") || comparison && assets.size == 1 || words.first() == "and"
            if (has("it", "its") || comparison && assets.size == 1) {
                val single = previous?.single
                    ?: return CoachRequest(CoachAction.Help("Name the two markets, for example: Compare BTC and SOL."))
                if (single !in assets) assets.add(0, single)
            }
            val week = has("week", "weekly", "1w", "7d")
            val day = has("day", "daily", "today", "1d", "24h")
            val dip = has("dip", "dips", "drawdown", "drop", "fall", "peak", "pullback", "loss", "trough")
            val range = has("range", "low", "lows", "lowest", "high", "highs", "highest", "swings", "swing", "bumpy", "volatile", "volatility")
            if (assets.isEmpty() && previous != null && (day || week || dip || range || comparison || has("change")))
                assets.addAll(previous.assets)
            if (assets.isEmpty() && !(comparison || dip || range)) return null
            if (week && day || comparison && assets.size != 2 || assets.size !in 1..2)
                return CoachRequest(CoachAction.Help("Choose one period and up to two markets. Try: Compare BTC and SOL this week."))
            val move = has("change", "price", "return", "returns", "worth")
            val period = if (week) PulsePeriod.Week else if (day || !followUp) PulsePeriod.Day else previous?.period ?: PulsePeriod.Day
            val lens = when {
                dip -> PulseLens.Dip
                range -> PulseLens.Range
                move || !followUp -> PulseLens.Move
                else -> previous?.lens ?: PulseLens.Move
            }
            val query = PulseQuery(assets, period, lens)
            return CoachRequest(CoachAction.Pulse(query), text.takeIf { words.size >= 4 && !dip && !range && !move })
        }

        // Keep hypothetical requests in the offline exercise, even on invalid input.
        private fun scenario(text: String, previous: Asset?): CoachAction? {
            if (listOf("practice ", "simulate ", "what if ", "what happens if ").none { text.startsWith(it) }) return null
            val size = practiceAmount.matchEntire(text)?.groupValues?.get(1)?.toIntOrNull()
            if (size != null && size in PracticeTrade.sizes)
                return CoachAction.Practice(TradeLesson.Costs, PracticeTrade(size = size))
            val parts = whatIf.matchEntire(text)?.groupValues
            if (parts != null && (parts[1] != "it" || previous == Asset.Sol)) {
                val move = if (parts[2] in setOf("rises", "goes up")) 10 else -10
                return CoachAction.Practice(TradeLesson.Costs, PracticeTrade(move = move))
            }
            return CoachAction.Help("Practice uses sample SOL prices. Try \"Practice 25 USDC\" or \"What if SOL drops 10%?\" No live quote is involved.")
        }

        private fun alert(text: String, previous: Asset?): CoachAction? {
            val help = CoachAction.Help("Try “Alert me when SOL falls below $50” or “Base gas below 1 gwei”. Use one positive target.")
            val body = text.replace(gasPrefix, "gas on ").replace(alertPrefix, "").replace("bnb chain", "bsc")
            val fields = condition.matchEntire(body)?.destructured
                ?: return if (listOf("alert", "notify", " above ", " below ", " under ", " over $").any { it in text }) help else null
            val (subject, verb, direction, target, unit) = fields
            val upper = direction == "above" || direction == "over"
            if (upper && verb in setOf("falls", "drops") || !upper && verb == "rises") return help
            gasSubject.matchEntire(subject)?.let { match ->
                val name = match.groupValues[1] + match.groupValues[2]
                val chain = FeeChain.entries.firstOrNull { it.token.id.substringBefore('.') == name } ?: return help
                if (upper || unit.isNotEmpty() && unit != chain.unit.lowercase()) return help
                val amount = chain.limit(target) ?: return help
                return CoachAction.Gas(chain, amount)
            }
            val name = subject.removePrefix("the price of ").removePrefix("price of ").removeSuffix(" price")
            val asset = if (name.isEmpty() || name == "it") previous else PulseQuery.asset(name)
            if (asset == null || unit !in setOf("", "usd", "dollars") || !priceNumber.matches(target)) return help
            val amount = exactAmount(target.removePrefix("$").replace(",", ""), 18) ?: return help
            return CoachAction.Price(asset, upper, amount)
        }
    }
}

internal enum class TradeLesson(val question: String, val options: List<String>, val correct: Int, val reason: String) {
    Costs("If SOL stays flat, do you break even?", listOf("Yes", "No"), 1,
        "A flat price still leaves a $1.50 loss. The route takes $1 and the wallet fee costs another $0.50."),
    Gas("What pays the wallet fee on Base?", listOf("ETH", "USDC"), 0,
        "Base uses ETH for gas. Keep some in the sending wallet, even when swapping USDC."),
    Network("Which network receives the SOL?", listOf("Base", "Solana"), 1,
        "Check the receiving network separately. This example sends USDC on Base and delivers SOL on Solana.")
}

// Offline teaching fixture. No dependencies on market data, wallets or Rift.
internal data class PracticeTrade(val size: Int = 100, val move: Int = 0) {
    private val invested = size - 1
    val received: String get() = BigDecimal.valueOf(invested * 2L, 2).stripTrailingZeros().toPlainString()
    val netCents: Int get() = invested * move - TOTAL_COST_CENTS
    val breakEven: String get() =
        TOTAL_COST_CENTS.toBigDecimal().divide(invested.toBigDecimal(), 2, RoundingMode.HALF_UP).toPlainString() + "%"

    companion object {
        private const val TOTAL_COST_CENTS = 150
        val sizes = listOf(25, 100, 500)
        val moves = listOf(-10, 0, 10)
    }

    init { require(size in sizes && move in moves) }
}
