import Foundation

extension String {
    func intelLabel(limit: Int) -> String? {
        let label = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...limit).contains(label.count), !label.contains("<"), !label.contains(">"),
              label.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return label
    }
}

struct BitcoinMood {
    let score: Int
    let label: String
    let date: Date
    let previous: Int?

    static func parse(_ data: Data, now: Date) throws -> Self {
        struct Response: Decodable {
            struct Row: Decodable {
                let value, value_classification, timestamp: String
                var score: Int? { Int(value).flatMap { (0...100).contains($0) ? $0 : nil } }
                var date: Date? { Int(timestamp).map { Date(timeIntervalSince1970: Double($0)) } }
            }
            let data: [Row]
        }
        let rows = try JSONDecoder().decode(Response.self, from: data).data
        let labels = ["Extreme Fear", "Fear", "Neutral", "Greed", "Extreme Greed"]
        guard let row = rows.first, let score = row.score, let date = row.date,
              (0...129_600).contains(now.timeIntervalSince(date)), labels.contains(row.value_classification) else {
            throw URLError(.badServerResponse)
        }
        let yesterday = rows.dropFirst().first.flatMap { other -> Int? in
            guard let earlier = other.date, date.timeIntervalSince(earlier) == 86_400 else { return nil }
            return other.score
        }
        return Self(score: score, label: row.value_classification, date: date, previous: yesterday)
    }
}

// Search results are display-only. An external ticker cannot add a token to the registry.
struct SearchTrend: Identifiable {
    let id: String
    let rank: Int
    let name, symbol: String

    static func parse(_ data: Data) throws -> [Self] {
        struct Response: Decodable {
            struct Coin: Decodable {
                struct Item: Decodable { let name, id, symbol: String; let score: Int }
                let item: Item
            }
            let coins: [Coin]
        }
        let coins = try JSONDecoder().decode(Response.self, from: data).coins
        let trends = coins.compactMap { coin -> Self? in
            let item = coin.item
            guard (0..<5).contains(item.score), let name = item.name.intelLabel(limit: 52),
                  let symbol = item.symbol.intelLabel(limit: 14),
                  item.id.range(of: #"^[a-z0-9_-]{1,100}$"#, options: .regularExpression) != nil else { return nil }
            return Self(id: item.id, rank: item.score + 1, name: name, symbol: symbol)
        }.sorted { $0.rank < $1.rank }
        guard !trends.isEmpty, Set(trends.map(\.id)).count == trends.count, Set(trends.map(\.rank)).count == trends.count else {
            throw URLError(.badServerResponse)
        }
        return trends
    }
}

enum IntelFigures {
    static let volumeURL = URL(string: "https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&ids=bitcoin,ethereum,solana,binancecoin,usd-coin,tether")!
    static let chainsURL = URL(string: "https://api.llama.fi/v2/chains")!
    static let networks = ["Ethereum", "Solana", "BSC", "Base", "Arbitrum", "Bitcoin"]
    private static let coins = ["bitcoin": "BTC", "ethereum": "ETH", "solana": "SOL", "binancecoin": "BNB",
                                "usd-coin": "USDC", "tether": "USDT"]

    // One bad or ambiguous row must not be presented as a zero or counted twice.
    static func parse(_ data: Data, volume: Bool, now: Date) throws -> [String: Decimal] {
        struct Row: Decodable {
            let id, symbol, last_updated, name: String?
            let total_volume, tvl: Decimal?
        }
        struct Record: Decodable {
            let row: Row?
            init(from decoder: Decoder) { row = try? Row(from: decoder) }
        }
        let rows = try JSONDecoder().decode([Record].self, from: data)
        let iso = ISO8601DateFormatter()
        iso.formatOptions.insert(.withFractionalSeconds)
        var result: [String: Decimal] = [:], seen = Set<String>()
        for row in rows.compactMap(\.row) {
            let key: String
            if volume {
                guard let id = row.id, let ticker = coins[id], row.symbol?.uppercased() == ticker,
                      let raw = row.last_updated, let date = iso.date(from: raw) ?? (try? Date(raw, strategy: .iso8601)),
                      (0...1_800).contains(now.timeIntervalSince(date)) else { continue }
                key = ticker
            } else {
                guard let name = row.name, networks.contains(name) else { continue }
                key = name
            }
            guard let amount = volume ? row.total_volume : row.tvl, amount > 0, amount <= 1_000_000_000_000_000 else { continue }
            result[key] = seen.insert(key).inserted ? amount : nil
        }
        guard !result.isEmpty else { throw URLError(.badServerResponse) }
        return result
    }

    static func dollars(_ amount: Decimal) -> String {
        let scales: [(Decimal, String)] = [(1_000_000_000_000, "T"), (1_000_000_000, "B"), (1_000_000, "M"), (1_000, "K"), (1, "")]
        let (scale, suffix) = scales.first { amount >= $0.0 } ?? (1, "")
        var raw = amount / scale, rounded = Decimal.zero
        NSDecimalRound(&rounded, &raw, 2, .plain)
        return rounded == .zero && amount > 0 ? "<$0.01" : "$\(rounded)\(suffix)"
    }
}

struct IntelSample {
    static let lifetime: TimeInterval = 300
    enum Content {
        case mood(BitcoinMood)
        case trends([SearchTrend])
        case amounts([String: Decimal])
        case news([MarketHeadline], missing: [NewsSource])
    }
    let content: Content
    let checked: Date

    func isComplete(_ section: BoardSection, assets: [Asset] = PulseQuery.supported) -> Bool {
        switch content {
        case .mood: return true
        case .news(let items, let missing): return !items.isEmpty && missing.isEmpty
        case .trends(let items): return items.count == 5
        case .amounts(let values):
            let keys = section == .volume ? assets.map(\.ticker) : IntelFigures.networks
            return keys.allSatisfy { values[$0] != nil }
        }
    }

    // Switching boards must not restart the lifetime of a cached response.
    func secondsToRefresh(at now: Date) -> TimeInterval {
        max(1, min(Self.lifetime, Self.lifetime - now.timeIntervalSince(checked)))
    }
}

actor IntelClient {
    static let shared = IntelClient()
    private let fetch: RPCTransport.Fetch
    private let now: () -> Date
    private var cache: [BoardSection: IntelSample] = [:]
    private var headlines: [NewsSource: [MarketHeadline]] = [:]
    private var pending: [BoardSection: Task<IntelSample?, Never>] = [:]

    init(fetch: @escaping RPCTransport.Fetch = RPCTransport.data, now: @escaping () -> Date = Date.init) {
        self.fetch = fetch
        self.now = now
    }

    func load(_ section: BoardSection) async -> IntelSample? {
        if let cached = cache[section], (0..<IntelSample.lifetime).contains(now().timeIntervalSince(cached.checked)) { return cached }
        if let task = pending[section] { return await task.value }
        let task = Task { try? await read(section) }
        pending[section] = task
        defer { pending[section] = nil }
        let value = await task.value
        if section != .news { cache[section] = value?.isComplete(section) == true ? value : nil }
        return value
    }

    private func bytes(_ endpoint: String) async throws -> Data {
        var request = URLRequest(url: URL(string: endpoint)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 9)
        request.httpShouldHandleCookies = false
        let data = try await fetch(request)
        guard data.count <= 256_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    private func read(_ section: BoardSection) async throws -> IntelSample {
        let content: IntelSample.Content
        switch section {
        case .sentiment:
            let data = try await bytes("https://api.alternative.me/fng/?limit=2")
            content = .mood(try BitcoinMood.parse(data, now: now()))
        case .trending:
            content = .trends(try SearchTrend.parse(await bytes("https://api.coingecko.com/api/v3/search/trending")))
        case .ecosystem, .volume:
            // The public request is identical for every board. Filter selections on device.
            let endpoint = section == .volume ? IntelFigures.volumeURL : IntelFigures.chainsURL
            let data = try await bytes(endpoint.absoluteString)
            content = .amounts(try IntelFigures.parse(data, volume: section == .volume, now: now()))
        case .news: return try await news()
        }
        return IntelSample(content: content, checked: now())
    }

    // A failed publisher must not invalidate the other feed or reset its clock.
    private func news() async throws -> IntelSample {
        let start = now()
        await withTaskGroup(of: (NewsSource, [MarketHeadline]?).self) { group in
            for source in NewsSource.allCases {
                if headlines[source]?.contains(where: { $0.fresh(at: start) }) == true { continue }
                group.addTask {
                    let data = try? await self.bytes(source.feed)
                    let time = self.now()
                    return (source, data.flatMap { try? source.headlines($0, now: time) })
                }
            }
            for await (source, items) in group { headlines[source] = items }
        }
        let end = now()
        let stories = headlines.values.flatMap { $0 }.filter { $0.fresh(at: end) }
        guard let oldest = stories.map(\.checked).min() else { throw URLError(.resourceUnavailable) }
        let sources = Set(stories.map(\.source))
        let missing = NewsSource.allCases.filter { !sources.contains($0) }
        return IntelSample(content: .news(MarketHeadline.latest(stories), missing: missing), checked: oldest)
    }
}
