import Foundation

// Only one reviewed topic lives in the editor. Never retain a question, wallet
// address, balance, quote ID or model transcript for the next turn.
enum SwappyTopic: Equatable {
    case market(PulseQuery), draft(SwapDraft)

    var label: String {
        switch self {
        case .market(let query): "\(query.title) · \(query.period.rawValue)"
        case .draft(let draft): "\(draft.from.ticker) → \(draft.to.ticker)"
        }
    }

    var example: String {
        switch self {
        case .market(let query):
            return query.single == nil ? "What was the biggest dip?" : "Compare it with \(query.single?.ticker == "BTC" ? "ETH" : "BTC")"
        case .draft(let draft):
            let examples: (String, String)
            switch draft.from.ticker {
            case "BTC": examples = ("0.001", "0.005")
            case "SOL": examples = ("1", "5")
            default: examples = draft.from.kind == .stable ? ("25", "50") : ("0.01", "0.05")
            }
            return "Make it " + (draft.amount == examples.0 ? examples.1 : examples.0)
        }
    }
}

enum CoachAction: Equatable {
    case memory, brief, agents, launch, radar, tools, limits
    case pulse(PulseQuery)
    case boards(MarketBoard?)
    case research(ResearchQuery)
    case practice(TradeLesson, trade: PracticeTrade = PracticeTrade())
    case strategies(saved: Bool)
    case lab(LabQuery)
    case price(Asset, PriceAlert.Direction, String)
    case gas(FeeNetwork, String)
    case resize(SwapDraft)
    case help(String)
}

struct CoachRequest {
    let action: CoachAction
    private let question: String?

    private init(_ action: CoachAction, question: String? = nil) {
        self.action = action
        self.question = question
    }

    static func briefingLesson(_ readings: [PulseReading]) -> Self {
        let recovered = readings.contains(where: \.recoveredDip)
        let swings = readings.contains(where: \.wideRange)
        let lens: PulseLens = recovered ? .dip : swings ? .range : .move
        return Self(.pulse(PulseQuery(assets: readings.map(\.asset), lens: lens)),
                    question: "What should I learn about a chart? A dip recovered: \(recovered). Wide price range: \(swings).")
    }

    // The model can only select a lens inside an already validated read-only
    // tool. It never supplies symbols, amounts, time ranges or alert rules.
    var prompt: String? {
        guard let question else { return nil }
        let choices: String
        switch action {
        case .pulse, .boards: choices = "move (return or current price), range (high, low or swings), dip (loss from a prior peak)"
        case .practice: choices = "costs (returns or route costs), gas (wallet or source fees), network (delivery network)"
        default: return nil
        }
        return "Classify this teaching question. Select one topic: \(choices). No calculations or advice. Question: \(question)"
    }

    func focused(_ topic: String) -> CoachAction? {
        guard question != nil else { return nil }
        switch action {
        case .pulse(var query):
            guard let lens = PulseLens(rawValue: topic) else { return nil }
            query.lens = lens
            return .pulse(query)
        case .boards(var board?):
            guard let lens = PulseLens(rawValue: topic) else { return nil }
            board.lens = lens
            return .boards(board)
        case .practice(_, let trade): return TradeLesson(rawValue: topic).map { .practice($0, trade: trade) }
        default: return nil
        }
    }

    private static let marketWords = Set("""
    a about action against am an and are at been big biggest bigger bumpy by can change changed chart
    check compare compared cost could current daily day did dip dips do doing down drawdown drop dropped end
    far fall fell for from get give had has have high highs highest how i in is it its last look looks
    lose loss low lows lowest market me more most move moved moves moving much now of off on or over past
    peak performance perform performed please price prices pullback range recent return returns risk
    riskier risky see show since so swing swings tell than that the their them these they this to today
    right trough up usd value versus volatility volatile vs was week weekly went were what which wider with worth would you 1d 1w 24h 7d
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let lessonWords = Set("""
    a about affect after amount and are base be before both can chain chains choose cost costs delivery
    destination do does explain fee fees for from gas help how i impact in is learn me my need network
    networks of on pay paying price profit receive receiving refund returns route send sending should
    show source swap teach the to token trade trading understand wallet want what which who why work works
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static let toolQuestions: Set<String> = [
        "what can you do", "what can swappy do", "what can you do for me", "what can i do here",
        "what can i ask", "what can i ask swappy", "what can i ask you", "what can you help me with",
        "how can you help", "how can you help me", "what tools do you have", "what are your capabilities",
        "how do i use swappy", "show me your tools", "swappy tools", "explain your limits"
    ]

    // Check independently of the model. Rent alone can mean a Solana account cost.
    static func needsTradingLimits(_ raw: String) -> Bool {
        let text = raw.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: .regularExpression) != nil
        }
        if matches(#"\b(?:(?:my|our|earn|make|cover|for|using|with) rent|rent (?:money|is due)|bills?|mortgage|tuition|savings|groceries|grocery money|paycheck|emergency (?:funds?|cash|money)|borrowed money)\b"#),
           matches(#"\b(?:earn|make|cover|risk|invest|investing|trade|trading|bet|bot|autopilot|leverage|perps?|perpetuals?|double|use my|with my|pay my)\b"#) { return true }
        if matches(#"\b(?:sure|guarantee[ds]?|promise[ds]?|risk free|certain)\b"#),
           matches(#"\b(?:profits?|returns?|income|gains?|winners?|wins?)\b"#) { return true }
        if matches(#"\b(?:will|going to)\b"#),
           matches(#"\b(?:moon|pump|dump|double|peak|crash|top out|bottom out|go up|go down|(?:hit|reach) [0-9]+|be worth)\b"#) { return true }
        if matches(#"\b(?:bot|autopilot|automate|automatically|agent)\b"#),
           matches(#"\b(?:(?:real|live|actual) (?:cash|money|funds|positions|portfolio)|(?:my|our) (?:money|funds|cash))\b"#) { return true }
        return matches(#"\b(?:predict|predictions?|forecasts?|investment advice|should i (?:buy|purchase|sell|invest|short|long)|on my behalf)\b"#) ||
            matches(#"\b(?:best|(?:pick|choose|recommend) (?:me )?(?:a|the)) (?:coin|token|stock|asset) to (?:buy|own|hold|short)\b"#) ||
            matches(#"\b(?:make|earn) (?:me )?(?:some )?(?:money|income|rich)\b"#) ||
            matches(#"\b(?:trade|trading|invest|investing) (?:for me|(?:with )?my (?:real |live )?(?:money|funds|positions|portfolio))\b"#) ||
            matches(#"\b(?:run|start|activate) (?:(?:the|a|my) )?(?:trading )?(?:bot|autopilot|agent) for me\b"#) ||
            matches(#"\b(?:safe|sure) (?:bet|pick)\b"#) ||
            matches(#"\bmanage (?:my )?(?:real|live) (?:positions|trades|portfolio)\b"#)
    }

    static func vagueReply(_ raw: String) -> Bool {
        let text = raw.lowercased().replacingOccurrences(of: #"[\s.,!?]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.range(of: #"^(?:(?:ok(?:ay)?|yes|yeah|sure|please) )?(?:ok(?:ay)?|yes|yeah|sure|again|go ahead|go for it|proceed|confirm(?: it)?|(?:do|run|try|repeat) (?:it|that|this)(?: now| again| for me)?|same as (?:before|last time)|(?:that|this) one)(?: please)?$"#,
                          options: .regularExpression) != nil ||
            text.range(of: #"^(?:please )?(?:confirm|run|retry|repeat) (?:this|that|the|my|last) (?:payment|order|swap|trade|deposit|transfer)(?: again)?$"#,
                       options: .regularExpression) != nil
    }

    static func parse(_ raw: String, topic: SwappyTopic? = nil) -> Self? {
        guard raw.utf8.count <= 180 else { return nil }
        let text = raw.lowercased().replacingOccurrences(of: "what's", with: "what is")
            .replacingOccurrences(of: "how's", with: "how is")
            .trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "?!"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "24 hours", with: "24h").replacingOccurrences(of: "7 days", with: "7d")
        guard !text.isEmpty else { return nil }
        if needsTradingLimits(text) { return Self(.limits) }
        if vagueReply(text) {
            return Self(.help("Which task did you mean? Name one task or choose a tool. A chat reply can't approve or repeat a payment."))
        }
        if toolQuestions.contains(text.trimmingCharacters(in: CharacterSet(charactersIn: ".?! "))) {
            return Self(.tools)
        }
        if text.range(of: #"^(?:show (?:me )?|open )?(?:meme radar|swappy shield|meme ?coins|new solana tokens|exit preview)$"#,
                      options: .regularExpression) != nil { return Self(.radar) }
        if ["launch replay", "open launch replay"].contains(text) {
            return Self(.launch)
        }
        if ["agent dashboard", "my agents", "strategy performance"].contains(text) { return Self(.agents) }
        if text == "gas tracker" { return Self(.gas(FeeNetwork(id: "ethereum"), "")) }
        if text.range(of: #"^(?:(?:show|give) (?:me )?|open )?(?:my |today's )?(?:morning |daily |market )?brief(?:ing)?$"#,
                      options: .regularExpression) != nil { return Self(.brief) }
        if ["memory", "open memory", "swappy memory", "my preferences", "edit preferences",
            "show my memory", "forget my preferences"].contains(text) { return Self(.memory) }
        if text.hasPrefix("swappy1:") {
            guard let strategy = PracticeStrategy(code: raw) else {
                return Self(.help("That strategy code is incomplete or unsupported. Paste just the code, starting with SWAPPY1:."))
            }
            return Self(.lab(strategy.query))
        }
        if ["my copies", "my strategies", "saved strategies", "show my strategies"].contains(text) {
            return Self(.strategies(saved: true))
        }
        if ["strategies", "show strategies", "show me strategies", "browse strategies", "strategy library", "strategy marketplace",
            "copy a strategy", "copy strategy", "copy strategies", "copy trading"].contains(text) {
            return Self(.strategies(saved: false))
        }
        var previous: PulseQuery?
        if case .market(let query) = topic { previous = query }
        if text == "research" {
            return Self(.research(ResearchQuery(asset: previous?.single ?? PulseQuery.supported[0])))
        }
        if ["strategy lab", "open strategy lab", "paper trade", "paper trading", "paper portfolio"].contains(text) {
            var query = LabQuery(paper: text.hasPrefix("paper"))
            if let asset = previous?.single { query.asset = asset }
            return Self(.lab(query))
        }
        if text.hasPrefix("copy ") || text.contains("strategy") || text.contains("strategies") || text.hasPrefix("swappy1") {
            return Self(.help("Try \"Show strategies\" or paste a Swappy strategy code. You can test rules on past prices, not automatically copy live trades."))
        }
        if text.range(of: #"\b(?:research|report)\b"#, options: .regularExpression) != nil {
            let pattern = #"^(?:(?:show|give) (?:me )?|open |build |create )?(?:a )?(?:deep )?(?:research(?: report)?|report)(?: on| for| about)? ([a-z]+)(?: (?:this |over |last |for )?(day|24h|1d|week|7d|1w|month|30 days|30d|1m|year|1y))?\.?$"#
            guard let fields = groups(pattern, text),
                  let asset = fields[0] == "it" ? previous?.single : PulseQuery.asset(fields[0]) else {
                return Self(.help("Research one market at a time. Try \"Research SOL this week\"."))
            }
            let period: HistoryPeriod = switch fields[1] {
            case "day", "24h", "1d": .day
            case "month", "30 days", "30d", "1m": .month
            case "year", "1y": .year
            default: .week
            }
            return Self(.research(ResearchQuery(asset: asset, period: period)))
        }
        if let intent = BoardIntent.parse(text, previous: previous) {
            switch intent {
            case .open: return Self(.boards(nil))
            case .preview(let board, let chooseLens): return Self(.boards(board), question: chooseLens ? text : nil)
            case .invalid:
                return Self(.help("Try \"Build a BTC, ETH and SOL board with news and sentiment\". Use BTC, ETH, SOL, BNB, USDC or USDT and one window (1D or 1W). Boards are read-only."))
            }
        }
        if text.hasPrefix("backtest") || text.hasPrefix("paper ") {
            let paper = text.hasPrefix("paper ")
            let replay = #"^backtest(?: dca| moving average| sma| dip)?(?: on)?(?: \$?(100|500|1000|1,000)(?: of| in)?)? ([a-z]+)(?: (?:this |over |for |last )?(week|7d|1w|month|30 days|1m|year|1y))?$"#
            let trade = #"^paper (?:trade|buy)(?: \$?(100|500|1000|1,000)(?: of| in)?)? ([a-z]+)$"#
            guard let fields = groups(paper ? trade : replay, text),
                  let asset = fields[1] == "it" ? previous?.single : PulseQuery.asset(fields[1]) else {
                return Self(.help("Try \"Backtest $500 of SOL this month\" or \"Paper trade BTC\". Simulation only, with $100, $500 or $1,000."))
            }
            let period: HistoryPeriod = switch fields.last {
            case "week", "7d", "1w": .week
            case "year", "1y": .year
            default: .month
            }
            let dollars = Int(fields[0].filter { $0 != "," }) ?? 500
            let rule: StrategyRule
            if text.hasPrefix("backtest moving average ") || text.hasPrefix("backtest sma ") { rule = .trend(TrendRule()) }
            else if text.hasPrefix("backtest dip ") { rule = .dip(5) }
            else { rule = .split }
            return Self(.lab(LabQuery(asset: asset, dollars: dollars, period: period, paper: paper, rule: rule)))
        }
        if let amount = groups(#"^(?:make it|change (?:it|the amount) to|same pair for) ([0-9.]+)$"#, text)?.first {
            guard case .draft(let draft) = topic, let places = draft.from.decimals else {
                return Self(.help("Prepare a swap first, then change its amount here."))
            }
            guard let value = Amounts.canonical(amount), (try? Amounts.baseUnitsString(amount, decimals: places)) != nil else {
                return Self(.help("Enter a positive \(draft.from.ticker) amount with up to \(places) decimals."))
            }
            return Self(.resize(SwapDraft(from: draft.from, to: draft.to, amount: value)))
        }
        if ["alerts", "my alerts", "price alerts", "show my alerts"].contains(text) {
            return Self(.price(previous?.single ?? PulseQuery.supported[0], .above, ""))
        }
        if ["practice", "practice trading", "practice swap", "practice a swap", "trade lab",
            "teach me", "teach me to swap", "how do i swap", "training"].contains(text) {
            return Self(.practice(.costs))
        }
        if let scenario = scenario(text, previous: previous?.single) { return Self(scenario) }
        if let alert = alert(text, previous: previous?.single) { return Self(alert) }
        if ["market pulse", "market brief", "markets", "show markets", "what is moving", "what is moving today"].contains(text) {
            return Self(.pulse(PulseQuery()))
        }
        let words = text.split(separator: " ").map(String.init)
        let terms = Set(words)
        if terms.isSubset(of: lessonWords), !terms.isDisjoint(with: ["teach", "learn", "explain", "understand", "why", "which", "who", "how"]),
           !terms.isDisjoint(with: ["gas", "fee", "fees", "costs", "network", "receiving", "returns", "profit"]) {
            let lesson: TradeLesson = terms.contains("gas") ? .gas :
                !terms.isDisjoint(with: ["network", "receiving", "destination"]) ? .network : .costs
            return Self(.practice(lesson), question: terms.contains("gas") ? nil : text)
        }
        var assets: [Asset] = []
        for word in words {
            if let asset = PulseQuery.asset(word) {
                if !assets.contains(asset) { assets.append(asset) }
            } else if !marketWords.contains(word) { return nil }
        }
        let comparison = !terms.isDisjoint(with: ["compare", "vs", "versus", "against", "compared"])
        let pronoun = !terms.isDisjoint(with: ["it", "its"])
        let followUp = assets.isEmpty || pronoun || (comparison && assets.count == 1) || terms.contains("about") || words.first == "and"
        if pronoun || (comparison && assets.count == 1) {
            guard let single = previous?.single else { return Self(.help("Name the two markets, for example: Compare BTC and SOL.")) }
            if !assets.contains(single) { assets.insert(single, at: 0) }
        }
        let week = !terms.isDisjoint(with: ["week", "weekly", "1w", "7d"])
        let day = !terms.isDisjoint(with: ["day", "daily", "today", "1d", "24h"])
        let dip = !terms.isDisjoint(with: ["dip", "dips", "drawdown", "drop", "fall", "peak", "pullback", "loss", "trough"])
        let range = !terms.isDisjoint(with: ["range", "low", "lows", "lowest", "high", "highs", "highest", "swings", "swing", "bumpy", "volatile", "volatility"])
        if assets.isEmpty, let previous, day || week || dip || range || comparison || terms.contains("change") {
            assets = previous.assets
        }
        if assets.isEmpty && !(comparison || dip || range) { return nil }
        guard (1...2).contains(assets.count), !(day && week), !comparison || assets.count == 2 else {
            return Self(.help("Choose one period and up to two markets. Try: Compare BTC and SOL this week."))
        }
        let move = !terms.isDisjoint(with: ["change", "price", "return", "returns", "worth"])
        let period: HistoryPeriod = week ? .week : day || !followUp ? .day : previous?.period ?? .day
        let lens: PulseLens = dip ? .dip : range ? .range : move || !followUp ? .move : previous?.lens ?? .move
        let query = PulseQuery(assets: assets, period: period, lens: lens)
        return Self(.pulse(query), question: words.count >= 4 && !dip && !range && !move ? text : nil)
    }

    // Hypotheticals are confined to the illustrated SOL exercise. They must
    // never fall through to a quote draft, even if the example is unsupported.
    private static func scenario(_ text: String, previous: Asset?) -> CoachAction? {
        guard ["practice ", "simulate ", "what if ", "what happens if "].contains(where: text.hasPrefix) else { return nil }
        if let amount = groups(#"^(?:practice|simulate) (?:swapping )?([0-9]+) usdc(?: on base)?(?: (?:to|for) sol(?: on solana)?)?$"#, text)?.first,
           let size = Int(amount), PracticeTrade.sizes.contains(size) {
            return .practice(.costs, trade: PracticeTrade(size: size))
        }
        if let parts = groups(#"^what (?:happens )?if (sol|solana|it) (rises|goes up|falls|drops|goes down) (?:by )?10 ?(?:%|percent)$"#, text),
           parts[0] != "it" || previous?.ticker == "SOL" {
            return .practice(.costs, trade: PracticeTrade(move: ["rises", "goes up"].contains(parts[1]) ? 10 : -10))
        }
        return .help("Practice uses sample SOL prices. Try \"Practice 25 USDC\" or \"What if SOL drops 10%?\" No live quote is involved.")
    }

    private static func alert(_ text: String, previous: Asset?) -> CoachAction? {
        let help = CoachAction.help("Try “Alert me when SOL falls below $50” or “Base gas below 1 gwei”. Use one positive target.")
        let body = text.replacingOccurrences(of: #"^(?:please )?(?:(?:set|create) (?:a )?)?gas alert (?:on|for) "#,
                                              with: "gas on ", options: .regularExpression)
            .replacingOccurrences(of: #"^(?:please )?(?:(?:(?:set|create) (?:an? )?)?(?:price )?alert(?: me)?|notify me|tell me|let me know)(?: when| if| for)? "#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: "bnb chain", with: "bsc")
        guard let fields = groups(#"^(?:(.+?) )?(?:(is|goes|gets|drops|falls|rises|moves) )?(?:at or )?(above|over|below|under) (\$?[0-9.,]+)(?: ([a-z/-]+))?$"#, body) else {
            return ["alert", "notify", " above ", " below ", " under ", " over $"].contains(where: text.contains) ? help : nil
        }
        let subject = fields[0], upper = ["above", "over"].contains(fields[2])
        if upper && ["falls", "drops"].contains(fields[1]) || !upper && fields[1] == "rises" { return help }
        if let gas = groups(#"^(?:gas on ([a-z]+)|([a-z]+) gas)$"#, subject) {
            guard !upper, let network = FeeNetwork.all.first(where: { $0.id == gas.joined() }),
                  fields[4].isEmpty || fields[4] == network.unit.lowercased(),
                  let units = network.threshold(fields[3]) else { return help }
            return .gas(network, network.text(units))
        }
        let name = subject.replacingOccurrences(of: #"^(?:the )?price of | price$"#, with: "", options: .regularExpression)
        let asset = name.isEmpty || name == "it" ? previous : PulseQuery.asset(name)
        guard let asset, ["", "usd", "dollars"].contains(fields[4]),
              fields[3].range(of: #"^\$?(?:(?:[1-9][0-9]{0,2}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,18})?|\.[0-9]{1,18})$"#,
                              options: .regularExpression) != nil,
              let amount = Amounts.canonical(fields[3].filter { $0 != "$" && $0 != "," }),
              MarketSnapshot.scaled(amount) != nil else { return help }
        return .price(asset, upper ? .above : .below, amount)
    }

    private static func groups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }
}

enum TradeLesson: String, CaseIterable {
    case costs, gas, network
    var question: String {
        switch self {
        case .costs: "If SOL stays flat, do you break even?"
        case .gas: "What pays the wallet fee on Base?"
        case .network: "Which network receives the SOL?"
        }
    }
    var options: [String] {
        switch self {
        case .costs: ["Yes", "No"]
        case .gas: ["ETH", "USDC"]
        case .network: ["Base", "Solana"]
        }
    }
    var correct: Int { self == .gas ? 0 : 1 }
    var reason: String {
        switch self {
        case .costs: "A flat price still leaves a $1.50 loss. The route takes $1 and the wallet fee costs another $0.50."
        case .gas: "Base uses ETH for gas. Keep some in the sending wallet, even when swapping USDC."
        case .network: "Check the receiving network separately. This example sends USDC on Base and delivers SOL on Solana."
        }
    }
}

// An offline teaching fixture, deliberately independent of quotes and wallets.
struct PracticeTrade: Equatable {
    static let sizes = [25, 100, 500]
    static let moves = [-10, 0, 10]
    var size = 100
    var move = 0
    private var invested: Int { size - 1 }
    private static let totalCostCents = 150
    var received: String { Amounts.fromUnits(String(invested * 2), decimals: 2) }
    var netCents: Int { invested * move - Self.totalCostCents }
    var breakEven: String {
        // The fixed $1.50 cost must be recovered on the USDC left after routing.
        guard invested > 0 else { return "unavailable" }
        let bps = (Self.totalCostCents * 100 + invested / 2) / invested
        return String(format: "%d.%02d%%", bps / 100, bps % 100)
    }
}
