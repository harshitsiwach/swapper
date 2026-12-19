import Foundation

struct ResearchQuery: Equatable {
    let asset, benchmark: Asset
    var period: HistoryPeriod

    init(asset: Asset, period: HistoryPeriod = .week, benchmark: Asset? = nil) {
        self.asset = asset
        self.period = period
        if let benchmark, benchmark != asset, PulseQuery.supported.contains(benchmark) {
            self.benchmark = benchmark
        } else {
            self.benchmark = PulseQuery.supported[asset.ticker == "BTC" ? 1 : 0]
        }
    }

    var chain: String? {
        ["BTC": "Bitcoin", "ETH": "Ethereum", "SOL": "Solana", "BNB": "BSC"][asset.ticker]
    }

    func load() async -> ResearchReport {
        async let prices = PulseSnapshot.load(assets: [asset, benchmark], period: period)
        let sections: [BoardSection] = [.volume, .sentiment, .news] + (chain == nil ? [] : [.ecosystem])
        let feeds = await withTaskGroup(of: (BoardSection, IntelSample?).self) { group in
            for section in sections {
                group.addTask { (section, await IntelClient.shared.load(section)) }
            }
            var values = [BoardSection: IntelSample]()
            for await (section, sample) in group { values[section] = sample }
            return values
        }
        let snapshot = await prices
        return ResearchReport(query: self, prices: snapshot, feeds: feeds, now: Date())
    }
}

// The report and its export share a frozen set of public observations. There
// is no prompt, account, saved board or model response in this data type.
struct ResearchReport {
    struct Fact {
        let title, body, source: String
        let url: URL
        let checked: Date
        var published: Date?
    }

    static let limits = "Sampled USD references, not a forecast or a Rift quote. Headlines do not establish why a price moved. Public feeds may be cached for up to five minutes."
    let query: ResearchQuery
    let checked: Date
    let market: PulseReading?
    let facts: [Fact]
    let missing: [String]
    let note: String?
    let canExport: Bool
    var providers: Int { Set(facts.map(\.source)).count }

    init(query: ResearchQuery, prices: PulseSnapshot, feeds: [BoardSection: IntelSample], now: Date) {
        self.query = query
        checked = now
        var facts: [Fact] = [], missing: [String] = []
        let symbol = query.asset.ticker, peer = query.benchmark.ticker, window = query.period.rawValue
        func row(_ asset: Asset) -> PulseReading? {
            prices.rows.first {
                $0.asset == asset && $0.last.date == prices.checked &&
                (0..<90).contains(now.timeIntervalSince($0.last.date)) &&
                (0..<300).contains(now.timeIntervalSince($0.historyChecked)) &&
                $0.last.date.timeIntervalSince($0.first.date) >= query.period.duration * 0.9 &&
                now.timeIntervalSince($0.first.date) <= query.period.duration + 300
            }
        }
        let other = row(query.benchmark)
        market = row(query.asset)
        if let market, let url = PriceHistory.endpoint(query.asset, period: query.period) {
            let recovery = market.recoveredDip ? " The finish hides an earlier dip." : ""
            let body = "\(market.first.price) to \(market.last.price) (\(market.value(.move))). Low \(market.low.price), high \(market.high.price). " +
                "Biggest peak-to-trough drop: \(market.value(.dip)).\(recovery)"
            facts.append(Fact(title: "\(symbol) over \(window)", body: body, source: "Coinbase", url: url, checked: market.historyChecked))
            if let other, let url = PriceHistory.endpoint(query.benchmark, period: query.period) {
                let body = "\(peer) changed \(other.value(.move)) over \(window). Its largest dip was \(other.value(.dip)). " +
                    "Returns compare endpoints; dips include the path in between."
                facts.append(Fact(title: "Against \(peer)", body: body, source: "Coinbase", url: url, checked: other.historyChecked))
            }
        } else { missing.append("Coinbase \(symbol)") }
        if other == nil { missing.append("Coinbase \(peer)") }

        let recent = feeds.filter { (0..<IntelSample.lifetime).contains(now.timeIntervalSince($0.value.checked)) }
        var hasMarketData = market != nil
        if let sample = recent[.volume], case .amounts(let values) = sample.content, let volume = values[symbol], volume > 0 {
            let body = "\(IntelFigures.dollars(volume)) in \(symbol) over 24 hours. Reported turnover is not the liquidity available for a swap."
            facts.append(Fact(title: "Trading volume", body: body, source: "CoinGecko", url: IntelFigures.volumeURL, checked: sample.checked))
            hasMarketData = true
        } else { missing.append("CoinGecko \(symbol) volume") }
        if let chain = query.chain {
            if let sample = recent[.ecosystem], case .amounts(let values) = sample.content, let tvl = values[chain], tvl > 0 {
                let name = chain == "BSC" ? "BNB Chain" : chain
                let body = "\(name) has \(IntelFigures.dollars(tvl)) locked in DeFi. This is network TVL, not \(symbol) market cap."
                facts.append(Fact(title: "Network context", body: body, source: "DefiLlama", url: IntelFigures.chainsURL, checked: sample.checked))
            } else { missing.append("DefiLlama \(chain) TVL") }
        }
        if let sample = recent[.sentiment], case .mood(let mood) = sample.content,
           (0..<129_600).contains(now.timeIntervalSince(mood.date)) {
            let body = "Fear & Greed: \(mood.score)/100 (\(mood.label)). This daily index covers Bitcoin only."
            facts.append(Fact(title: "Bitcoin sentiment", body: body, source: "Alternative.me",
                              url: URL(string: "https://alternative.me/crypto/fear-and-greed-index/")!,
                              checked: sample.checked, published: mood.date))
        } else { missing.append("Alternative.me") }

        if let sample = recent[.news], case .news(let stories, let absent) = sample.content {
            missing += absent.map(\.rawValue).sorted()
            var counts = [NewsSource: Int]()
            for story in stories where !absent.contains(story.source) && counts[story.source, default: 0] < 2 {
                guard story.fresh(at: now), story.mentions([query.asset]),
                      story.source.article(story.url.absoluteString) == story.url else { continue }
                let body = story.title + (story.author.map { " / \($0)" } ?? "")
                facts.append(Fact(title: "In the news", body: body, source: story.source.rawValue, url: story.url,
                                  checked: story.checked, published: story.published))
                counts[story.source, default: 0] += 1
            }
            note = counts.isEmpty ? "No \(symbol) titles in the available feeds over the last 72 hours." : nil
            hasMarketData = hasMarketData || !counts.isEmpty
        } else {
            missing += NewsSource.allCases.map(\.rawValue)
            note = nil
        }
        self.facts = facts
        self.missing = missing
        canExport = hasMarketData
    }

    var text: String {
        var lines = ["SWAPPY RESEARCH / \(query.asset.ticker) / \(query.period.rawValue)",
                     "Comparison: \(query.benchmark.ticker)",
                     "Snapshot: \(checked.ISO8601Format()) / \(providers) \(providers == 1 ? "provider" : "providers") cited", Self.limits]
        if !missing.isEmpty { lines.append("Unavailable: " + missing.joined(separator: ", ")) }
        if let note { lines.append(note) }
        for (index, fact) in facts.enumerated() { lines.append("\n\(fact.title) [\(index + 1)]\n\(fact.body)") }
        lines.append("\nSOURCES")
        for (index, fact) in facts.enumerated() {
            let published = fact.published.map { " / published \($0.ISO8601Format())" } ?? ""
            lines.append("[\(index + 1)] \(fact.source) / checked \(fact.checked.ISO8601Format())\(published)\n\(fact.url.absoluteString)")
        }
        if let market {
            lines.append("Coinbase USD rates / checked \(market.last.date.ISO8601Format())\n\(ReferencePrices.url.absoluteString)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
