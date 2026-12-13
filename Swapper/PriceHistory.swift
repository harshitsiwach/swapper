import BigInt
import Foundation

enum HistoryPeriod: String, CaseIterable {
    case day = "1D", week = "1W", month = "1M", year = "1Y"

    var query: String {
        switch self {
        case .day: return "day"
        case .week: return "week"
        case .month: return "month"
        case .year: return "year"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .year: return 365 * 86_400
        }
    }
}

// A series has one scale: 18 decimal places for prices, 6 for observed wallet totals.
struct ValuePoint: Equatable, Codable {
    let date: Date
    let value: BigUInt

    var price: String {
        let rate = MarketRate(numerator: value, denominator: BigUInt(10).power(18))
        if value >= rate.denominator * 10 {
            return MarketRate.dollars(cents: rate.value(places: 2), positive: value > 0)
        }
        return "$" + rate.display
    }

    func change(from start: ValuePoint) -> String? {
        guard start.value > 0, date > start.date else { return nil }
        if start.value == value { return "0.00%" }
        let rising = value > start.value
        let delta = rising ? value - start.value : start.value - value
        let bps = (delta * 10_000 + start.value / 2) / start.value
        let sign = rising ? "+" : "-"
        if bps == 0 { return sign + "<0.01%" }
        return "\(sign)\(bps / 100)." + (bps % 100 < 10 ? "0" : "") + "\(bps % 100)%"
    }
}

extension MarketSnapshot {
    func reference(for asset: Asset, now: Date = Date()) -> ValuePoint? {
        guard (0...90).contains(now.timeIntervalSince(checkedAt)), asset.marketSymbol != nil,
              let price = rate(MarketPair(fromId: asset.id, toId: nil)) else { return nil }
        return ValuePoint(date: checkedAt, value: price.value(places: 18))
    }
}

actor PriceHistory {
    static let shared = PriceHistory()
    private struct Response: Decodable {
        struct Series: Decodable {
            struct Sample: Decodable { let price: String; let time: String }
            let base: String
            let currency: String
            let prices: [Sample]
        }
        let data: Series
    }
    private var cache: [URL: (date: Date, points: [ValuePoint])] = [:]
    private var pending: [URL: Task<[ValuePoint], Error>] = [:]
    private let fetch: RPCTransport.Fetch

    init(fetch: @escaping RPCTransport.Fetch = RPCTransport.data) { self.fetch = fetch }

    func series(for asset: Asset, period: HistoryPeriod, now: Date = Date()) async throws -> [ValuePoint] {
        guard let symbol = asset.marketSymbol,
              let url = URL(string: "https://api.coinbase.com/v2/prices/\(symbol)-USD/historic?period=\(period.query)")
        else { throw URLError(.unsupportedURL) }
        if let hit = cache[url], (0..<300).contains(now.timeIntervalSince(hit.date)) { return hit.points }
        if let request = pending[url] { return try await request.value }
        let request = Task {
            let data = try await fetch(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
            guard data.count < 512_000 else { throw URLError(.dataLengthExceedsMaximum) }
            let series = try JSONDecoder().decode(Response.self, from: data).data
            guard series.base == symbol, series.currency == "USD", (2...1_000).contains(series.prices.count)
            else { throw URLError(.badServerResponse) }
            var values: [Date: BigUInt] = [:]
            for sample in series.prices {
                guard let seconds = Int(sample.time), let price = MarketSnapshot.scaled(sample.price)
                else { throw URLError(.cannotParseResponse) }
                let date = Date(timeIntervalSince1970: TimeInterval(seconds))
                guard date <= now, values[date] == nil || values[date] == price
                else { throw URLError(.badServerResponse) }
                if now.timeIntervalSince(date) <= period.duration {
                    values[date] = price
                }
            }
            let points = values.map { ValuePoint(date: $0.key, value: $0.value) }.sorted { $0.date < $1.date }
            guard let first = points.first, let last = points.last,
                  last.date.timeIntervalSince(first.date) >= 0.9 * period.duration,
                  now.timeIntervalSince(last.date) <= 0.05 * period.duration else {
                throw URLError(.resourceUnavailable)
            }
            return points
        }
        pending[url] = request
        defer { pending[url] = nil }
        let points = try await request.value
        cache[url] = (now, points)
        return points
    }
}
