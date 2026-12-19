import Foundation

enum ReferencePrices {
    static let url = URL(string: "https://api.coinbase.com/v2/exchange-rates?currency=USD")!

    static func fetch() async throws -> [String: String] {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> [String: String] {
        struct Response: Decodable {
            struct Exchange: Decodable { let currency: String; let rates: [String: String] }
            let data: Exchange
        }
        let result = try JSONDecoder().decode(Response.self, from: data).data
        guard result.currency == "USD", let base = result.rates["USD"],
              base.range(of: #"^0*1(\.0+)?$"#, options: .regularExpression) != nil
        else { throw URLError(.cannotParseResponse) }
        return result.rates
    }
}

enum WidgetMarket: String, CaseIterable, Sendable {
    case bitcoin = "BTC", ether = "ETH", solana = "SOL", usdc = "USDC", tether = "USDT"
    case paypal = "PYUSD", bnb = "BNB", polygon = "POL", plasma = "XPL", hype = "HYPE", jito = "JITOSOL"

    var ticker: String { self == .jito ? "JitoSOL" : rawValue }
    var url: URL { URL(string: "swapper-ios://market/\(rawValue)")! }

    static func destination(_ url: URL) -> WidgetMarket? {
        guard let market = WidgetMarket(rawValue: url.lastPathComponent),
              url.absoluteString == market.url.absoluteString else { return nil }
        return market
    }

    // The medium widget needs three distinct destinations even if a user
    // selects the same market twice in the system configuration sheet.
    static func selection(_ requested: [WidgetMarket]) -> [WidgetMarket] {
        var seen = Set<WidgetMarket>()
        return Array((requested + [.bitcoin, .ether, .solana]).filter { seen.insert($0).inserted }.prefix(3))
    }
}

struct WidgetPrice {
    let market: WidgetMarket
    let display: String?

    init(_ market: WidgetMarket, rates: [String: String]) {
        self.market = market
        guard let raw = rates[market.rawValue], raw.count <= 38,
              raw.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let rate = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")), rate > 0 else {
            display = nil
            return
        }
        let price = 1 / rate
        let style = Decimal.FormatStyle.number.locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(2...(price >= 10 ? 2 : 6)))
        display = price < Decimal(1) / 1_000_000 ? "<$0.000001" : "$" + price.formatted(style)
    }
}
