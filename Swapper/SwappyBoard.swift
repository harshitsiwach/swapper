import Foundation

enum BoardSection: String, Codable, CaseIterable {
    case sentiment, trending, news, volume, ecosystem

    var title: String {
        switch self {
        case .sentiment: "Bitcoin sentiment"
        case .trending: "Trending searches"
        case .news: "Market headlines"
        case .volume: "Trading volume"
        case .ecosystem: "Chain TVL"
        }
    }

    var source: String {
        switch self {
        case .sentiment: "Alternative.me"
        case .trending, .volume: "CoinGecko"
        case .news: "CoinDesk and Decrypt"
        case .ecosystem: "DefiLlama"
        }
    }
}

struct MarketBoard: Equatable {
    var assets = Array(PulseQuery.supported.prefix(3))
    var period: HistoryPeriod = .day
    var lens: PulseLens = .move
    var sections = BoardSection.allCases
    var intelFirst = false

    var title: String {
        assets.count > 3 ? "\(assets.count) markets" : assets.map(\.ticker).joined(separator: " + ")
    }

    var valid: Bool {
        !assets.isEmpty && Set(assets).isSubset(of: PulseQuery.supported) && Set(assets).count == assets.count &&
        [.day, .week].contains(period) && Set(sections).count == sections.count && (!intelFirst || !sections.isEmpty)
    }
}

// Only known markets and read-only modules can enter a draft. In particular,
// an unsupported board request must not fall through to the swap parser.
enum BoardIntent: Equatable {
    case open, preview(MarketBoard, chooseLens: Bool), invalid

    private static let modules: [String: BoardSection] = [
        "news": .news, "headlines": .news, "stories": .news, "sentiment": .sentiment,
        "mood": .sentiment, "fear": .sentiment, "greed": .sentiment, "trending": .trending,
        "trends": .trending, "searches": .trending, "volume": .volume, "volumes": .volume,
        "tvl": .ecosystem, "ecosystem": .ecosystem, "ecosystems": .ecosystem
    ]
    private static let vocabulary = Set("""
    a about add all an and are assets at biggest board boards brief build can chain chains change changes chart charts
    check coins create crypto current daily dashboard dashboards data day display doing drawdown drop drops dip dips
    for from give happening headlines high how i in include including index indicators intel intelligence is it its
    last latest like live locked look low make market markets me movers my new of on one only open or over performance
    please price prices pullback range recent risk risky see show stablecoins stats swappy that the their them these
    this to today tokens top total track tracking trading updates usd value view want watch week weekly what which
    with would you 1d 24h 1w 7d
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func parse(_ text: String, previous: PulseQuery?) -> Self? {
        let words = text.trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
            .replacingOccurrences(of: "total value locked", with: "tvl")
            .replacingOccurrences(of: "stable coins", with: "stablecoins")
            .replacingOccurrences(of: "7-day", with: "7d")
            .replacingOccurrences(of: "24-hour", with: "24h")
            .replacingOccurrences(of: "24 hour", with: "24h")
            // The provider's rolling volume window is independent of the chart.
            .replacingOccurrences(of: "24h trading volume", with: "volume")
            .replacingOccurrences(of: "24h volume", with: "volume")
            .split(whereSeparator: { $0.isWhitespace || ",&+:".contains($0) }).map(String.init)
        let terms = Set(words)
        func has(_ options: String...) -> Bool { !terms.isDisjoint(with: options) }
        let board = has("board", "boards", "dashboard", "dashboards")
        let overview = has("intel", "intelligence")
        guard board || overview || !terms.isDisjoint(with: modules.keys) else { return nil }
        let command = words.joined(separator: " ")
        if ["boards", "swappy boards", "open boards", "open swappy boards"].contains(command) ||
            command.range(of: #"^(?:open |show (?:me )?)?my (?:board|dashboard)s?$"#, options: .regularExpression) != nil {
            return .open
        }
        var assets: [Asset] = []
        var sections: [BoardSection] = []
        for word in words {
            if let asset = PulseQuery.asset(word) {
                if !assets.contains(asset) { assets.append(asset) }
            } else if let module = modules[word] {
                if !sections.contains(module) { sections.append(module) }
            } else if !vocabulary.contains(word) { return .invalid }
        }
        let inherited = has("it", "its", "them", "these") || text.contains("this a board")
        if inherited {
            guard let previous, assets.isEmpty else { return .invalid }
            assets = previous.assets
        }
        if has("stablecoins") {
            guard assets.isEmpty else { return .invalid }
            assets = PulseQuery.supported.filter { ["USDC", "USDT"].contains($0.ticker) }
        } else if assets.isEmpty {
            assets = has("all") ? PulseQuery.supported : MarketBoard().assets
        }
        let week = has("week", "weekly", "1w", "7d")
        let day = has("day", "daily", "today", "1d", "24h")
        let range = has("range", "high", "low")
        let dip = has("dip", "dips", "drawdown", "pullback", "drop", "drops")
        let move = has("changes", "change", "performance", "movers")
        guard !(week && day), [range, dip, move].filter({ $0 }).count <= 1 else { return .invalid }
        let focus = has("risk", "risky", "doing", "happening") && !range && !dip && !move
        let lens: PulseLens = range ? .range : dip || focus && has("risk", "risky") ? .dip : .move
        let period: HistoryPeriod = week ? .week : day || !inherited ? .day : previous?.period ?? .day
        if sections.isEmpty && !has("only") { sections = BoardSection.allCases }
        let draft = MarketBoard(assets: assets, period: period, lens: lens, sections: sections,
                                intelFirst: !board && !sections.isEmpty)
        return draft.valid ? .preview(draft, chooseLens: focus) : .invalid
    }
}

struct SavedBoard: Equatable, Identifiable {
    let name: String
    let board: MarketBoard
    var id: String { name.lowercased() }
}

struct BoardLibrary: Equatable {
    static let key = "swappy.boards.v1"
    private(set) var entries: [SavedBoard] = []

    // Store registered IDs and layout choices only, never a prompt, prices or fetched text.
    private struct Layout: Codable {
        let name: String
        let ids: [String]
        let period, lens: String
        let sections: [BoardSection]
        let intelFirst: Bool
    }

    func issue(_ name: String, replacing original: SavedBoard?) -> String? {
        if name.range(of: #"^[A-Za-z0-9][A-Za-z0-9 +&-]{0,23}$"#, options: .regularExpression) == nil ||
            name.trimmingCharacters(in: .whitespacesAndNewlines) != name {
            return "Use 1-24 characters: letters, numbers, spaces, +, & or -."
        }
        if entries.contains(where: { $0.id == name.lowercased() && $0 != original }) { return "Choose a different board name." }
        if original == nil && entries.count >= 8 { return "Remove a board first. You can save up to eight." }
        return nil
    }

    func saving(_ entry: SavedBoard, replacing original: SavedBoard? = nil) -> Self? {
        guard entry.board.valid, issue(entry.name, replacing: original) == nil,
              original.map(entries.contains) ?? true else { return nil }
        return Self(entries: [entry] + entries.filter { $0 != original })
    }

    func removing(_ entry: SavedBoard) -> Self { Self(entries: entries.filter { $0 != entry }) }

    func encode() throws -> Data {
        try JSONEncoder().encode(entries.map {
            Layout(name: $0.name, ids: $0.board.assets.map(\.id), period: $0.board.period.rawValue,
                   lens: $0.board.lens.rawValue, sections: $0.board.sections, intelFirst: $0.board.intelFirst)
        })
    }

    static func restore(_ data: Data?) -> Self? {
        guard let data else { return Self() }
        guard data.count < 16_384, let layouts = try? JSONDecoder().decode([Layout].self, from: data),
              layouts.count <= 8 else { return nil }
        var result = Self()
        for item in layouts.reversed() {
            let assets = item.ids.compactMap { id in PulseQuery.supported.first { $0.id == id } }
            guard assets.count == item.ids.count, let window = HistoryPeriod(rawValue: item.period),
                  let lens = PulseLens(rawValue: item.lens) else { return nil }
            let board = MarketBoard(assets: assets, period: window, lens: lens, sections: item.sections, intelFirst: item.intelFirst)
            guard let updated = result.saving(SavedBoard(name: item.name, board: board)) else { return nil }
            result = updated
        }
        return result
    }
}
