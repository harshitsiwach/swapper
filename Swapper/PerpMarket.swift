import BigInt
import Foundation

struct PerpError: LocalizedError {
    let message: String
    init(_ message: String = "Incomplete Hyperliquid data. Refresh and try again.") { self.message = message }
    var errorDescription: String? { message }
}

func perpMessage(_ error: Error) -> String {
    (error as? PerpError)?.message ?? "Could not verify the market or account. Check your connection and refresh."
}

enum PerpNet: String, Codable {
    case mainnet, testnet
    var host: String { self == .mainnet ? "api.hyperliquid.xyz" : "api.hyperliquid-testnet.xyz" }
}

let perpScale = BigInt(10).power(18)
let perpFee = perpScale * 45 / 100_000
let perpLeverages = [1, 2, 3, 5]
let perpWalletCoins = ["BTC", "ETH", "SOL"]
let perpAge = 15_000
func perpNow() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
func perpFresh(_ time: Int, _ now: Int) -> Bool { time > now - perpAge && time <= now + 1500 }
func perpCoin(_ name: String) -> Bool {
    (1...16).contains(name.utf8.count) && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
}
func perpCeil(_ value: BigInt, _ divisor: BigInt) -> BigInt { (value + divisor - 1) / divisor }

// Exchange amounts, margin, fees and P&L stay in signed 18-place units.
// Only timestamps and the chart's final screen coordinates use floating point.
func perpUnits(_ text: String) throws -> BigInt {
    guard text.utf8.count <= 44, text.range(of: #"^\-?[0-9]{1,24}(?:\.[0-9]{1,18})?\z"#, options: .regularExpression) != nil
    else { throw PerpError() }
    let unsigned = text.hasPrefix("-") ? String(text.dropFirst()) : text
    if !unsigned.contains(where: { $0 != "0" && $0 != "." }) { return 0 }
    let scaled = try Amounts.baseUnitsString(unsigned, decimals: 18)
    guard let value = BigInt(scaled) else { throw PerpError() }
    return text.hasPrefix("-") ? -value : value
}

extension BigInt {
    var perpString: String { (self < 0 ? "-" : "") + Amounts.fromUnits(String(magnitude), decimals: 18) }
    var perpUSD: String {
        let cents = (magnitude * 100 + perpScale.magnitude / 2) / perpScale.magnitude
        return (self < 0 ? "-" : "") + MarketRate.dollars(cents: cents, positive: self != 0)
    }
    var perpPrice: String {
        guard self > 0, self < 1000 * perpScale else { return perpUSD }
        // Keep six significant digits so adjacent sub-cent book levels stay distinct.
        let step = BigInt(10).power(Swift.max(0, String(self).count - 6))
        let price = (self + step / 2) / step * step
        return price % (perpScale / 100) == 0 ? price.perpUSD : "$" + price.perpString
    }
    func perpPercent(of total: BigInt) -> String {
        guard total > 0 else { return "--" }
        let bps = (magnitude * 10_000 + total.magnitude / 2) / total.magnitude
        let sign = self > 0 ? "+" : self < 0 ? "-" : ""
        return "\(sign)\(bps / 100)." + (bps % 100 < 10 ? "0" : "") + "\(bps % 100)%"
    }
}

typealias PerpJSON = [String: Any]

func perpJSON(_ data: Data) throws -> Any {
    guard (1...2_000_000).contains(data.count) else { throw PerpError() }
    return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
}

func perpObject(_ value: Any?) throws -> PerpJSON {
    guard let data = value as? PerpJSON else { throw PerpError() }
    return data
}

func perpInt(_ value: Any?) throws -> Int {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          let integer = Int(number.stringValue) else { throw PerpError() }
    return integer
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) throws -> String {
        guard let raw = self[key] as? String else { throw PerpError() }
        return raw
    }
    func number(_ key: String) throws -> BigInt { try perpUnits(string(key)) }
    func positive(_ key: String) throws -> BigInt {
        let value = try number(key)
        guard value > 0 else { throw PerpError() }
        return value
    }
    func integer(_ key: String) throws -> Int { try perpInt(self[key]) }
    func bool(_ key: String) throws -> Bool {
        guard let number = self[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
        else { throw PerpError() }
        return number.boolValue
    }
    func object(_ key: String) throws -> PerpJSON { try perpObject(self[key]) }
    func array(_ key: String) throws -> [Any] {
        guard let values = self[key] as? [Any] else { throw PerpError() }
        return values
    }
}

protocol PerpFeed {
    func info(_ net: PerpNet, _ query: PerpJSON) async throws -> Data
}

struct Hyperliquid: PerpFeed {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    private func fetch(_ endpoint: String, body: Data? = nil) async throws -> Data {
        guard let url = URL(string: endpoint), url.scheme == "https" else { throw PerpError() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        try Task.checkCancellation()
        let (data, response) = try await Self.session.data(for: request, delegate: NoRPCRedirects())
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == url else { throw PerpError() }
        if http.statusCode == 429 { throw PerpError("Hyperliquid is busy. Wait a minute before retrying.") }
        guard http.statusCode == 200 else { throw PerpError("Hyperliquid unavailable. Check your connection and retry.") }
        return data
    }

    func info(_ net: PerpNet, _ query: PerpJSON) async throws -> Data {
        try await fetch("https://\(net.host)/info", body: JSONSerialization.data(withJSONObject: query))
    }

    func exchange(_ net: PerpNet, _ body: Data) async throws -> Data {
        try await fetch("https://\(net.host)/exchange", body: body)
    }

    static var liveOrigin: String? {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "PerpsLiveHost") as? String,
              host.range(of: #"^[a-z0-9.-]+\.[a-z]{2,}\z"#, options: .regularExpression) != nil else { return nil }
        return "https://\(host)"
    }

    func released(_ net: PerpNet) async throws -> Bool {
        if net == .testnet { return true }
        guard let origin = Self.liveOrigin else { return false }
        let data = try await fetch(origin + "/perps-release")
        return try perpObject(perpJSON(data))["origin"] as? String == origin
    }
}

struct PerpMarket: Equatable {
    let net: PerpNet
    let coin: String
    let id: Int
    let decimals: Int
    let maxLeverage: Int
    let nextTier: BigInt?
    var checked: Int
    var mark: BigInt
    var oracle: BigInt
    let previous: BigInt
    var funding: BigInt
    let volume: BigInt
    let interest: BigInt
    var fundingLabel: String { (funding * 100).perpString + "%" }

    static func parse(_ data: Data, net: PerpNet, checked: Int) throws -> [String: Self] {
        guard let root = try perpJSON(data) as? [Any], root.count == 2, let contexts = root[1] as? [Any]
        else { throw PerpError() }
        let meta = try perpObject(root[0]), universe = try meta.array("universe")
        guard try meta.integer("collateralToken") == 0, (1...2000).contains(universe.count), universe.count == contexts.count
        else { throw PerpError() }
        var tables = [Int: [Any]]()
        if meta["marginTables"] != nil {
            for row in try meta.array("marginTables") {
                guard let pair = row as? [Any], pair.count == 2 else { throw PerpError() }
                let index = try perpInt(pair[0])
                guard tables[index] == nil else { throw PerpError() }
                tables[index] = try perpObject(pair[1]).array("marginTiers")
            }
        }
        var result = [String: Self]()
        var seen = Set<String>()
        // Resolve the network's asset index before filtering any unavailable rows.
        for (index, raw) in universe.enumerated() {
            let asset = try perpObject(raw), name = try asset.string("name")
            if asset["isDelisted"] != nil, (try? asset.bool("isDelisted")) != false { continue }
            guard perpCoin(name) else { continue }
            guard seen.insert(name).inserted else { throw PerpError() }
            do {
                let ctx = try perpObject(contexts[index])
                let decimals = try asset.integer("szDecimals"), maximum = try asset.integer("maxLeverage")
                let table = try asset.integer("marginTableId")
                guard (0...6).contains(decimals), (1...100).contains(maximum), try ctx.positive("midPx") > 0 else { continue }
                var next: BigInt?
                if let tiers = tables[table] {
                    let first = try perpObject(tiers.first)
                    guard try first.integer("maxLeverage") == maximum, try first.number("lowerBound") == 0 else { continue }
                    if tiers.count > 1 { next = try perpObject(tiers[1]).positive("lowerBound") }
                } else if table != maximum { continue }
                let item = try Self(net: net, coin: name, id: index, decimals: decimals, maxLeverage: maximum, nextTier: next,
                                    checked: checked, mark: ctx.positive("markPx"), oracle: ctx.positive("oraclePx"),
                                    previous: ctx.positive("prevDayPx"), funding: ctx.number("funding"),
                                    volume: ctx.number("dayNtlVlm"), interest: ctx.number("openInterest"))
                if item.volume >= 0, item.interest >= 0, abs(item.funding) <= perpScale { result[name] = item }
            } catch { continue }
        }
        guard !result.isEmpty else { throw PerpError() }
        return result
    }

    func limit(buy: Bool) -> BigInt {
        let cap = buy ? mark * 1005 / 1000 : perpCeil(mark * 995, 1000)
        let places = max(0, min(6 - decimals, 23 - String(cap).count))
        let tick = BigInt(10).power(18 - places)
        return (buy ? cap / tick : perpCeil(cap, tick)) * tick
    }
}

struct PerpLevel: Equatable {
    let price: BigInt
    let size: BigInt
}

struct PerpDepth: Equatable {
    let net: PerpNet
    let coin: String
    let time: Int
    let bids: [PerpLevel]
    let asks: [PerpLevel]

    static func parse(_ data: Data, coin: String, net: PerpNet, now: Int) throws -> Self {
        let raw = try perpObject(perpJSON(data))
        let levels = try raw.array("levels"), time = try raw.integer("time")
        guard try raw.string("coin") == coin, perpFresh(time, now), levels.count == 2 else {
            throw PerpError("Stale book. Check your clock and refresh.")
        }
        let sides = try levels.enumerated().map { index, side -> [PerpLevel] in
            guard let rows = side as? [PerpJSON], (1...20).contains(rows.count) else { throw PerpError() }
            let values = try rows.map { try PerpLevel(price: $0.positive("px"), size: $0.positive("sz")) }
            for (a, b) in zip(values, values.dropFirst()) {
                guard index == 0 ? a.price > b.price : a.price < b.price else { throw PerpError() }
            }
            return values
        }
        guard sides[0][0].price < sides[1][0].price else { throw PerpError() }
        return Self(net: net, coin: coin, time: time, bids: sides[0], asks: sides[1])
    }

    func sweep(buy: Bool, size: BigInt, limit: BigInt) throws -> (price: BigInt, notional: BigInt) {
        var cost = BigInt(0), left = size
        for level in buy ? asks : bids {
            if left == 0 || (buy ? level.price > limit : level.price < limit) { break }
            let fill = min(level.size, left)
            cost += fill * level.price
            left -= fill
        }
        guard size > 0, left == 0 else { throw PerpError("Not enough depth within 0.50% of mark. Try a smaller size.") }
        return (buy ? perpCeil(cost, size) : cost / size, perpCeil(cost, perpScale))
    }
}

enum PerpInterval: String, CaseIterable {
    case minute = "1m", quarter = "15m", hour = "1h", fourHours = "4h", day = "1d"
    var step: Int {
        switch self {
        case .minute: 60_000
        case .quarter: 900_000
        case .hour: 3_600_000
        case .fourHours: 14_400_000
        case .day: 86_400_000
        }
    }
}

struct PerpCandle {
    let time: Int
    let open: BigInt
    let high: BigInt
    let low: BigInt
    let close: BigInt
}

extension PerpFeed {
    func snapshot(_ net: PerpNet, coin: String, now: () -> Int = perpNow) async throws -> PerpSnapshot {
        guard perpCoin(coin) else { throw PerpError() }
        let time = now()
        async let meta = info(net, ["type": "metaAndAssetCtxs"])
        async let book = info(net, ["type": "l2Book", "coin": coin])
        let markets = try await PerpMarket.parse(meta, net: net, checked: time)
        guard let row = markets[coin] else { throw PerpError("No active \(coin) perpetual. Choose another contract.") }
        let depth = try await PerpDepth.parse(book, coin: coin, net: net, now: now())
        try Task.checkCancellation()
        let result = PerpSnapshot(markets: markets, row: row, depth: depth)
        guard result.fresh(now()) else { throw PerpError("Prices expired. Refresh the market.") }
        return result
    }

    func candles(_ net: PerpNet, coin: String, interval: PerpInterval, count: Int, end: Int) async throws -> [PerpCandle] {
        guard perpCoin(coin), (2...370).contains(count) else { throw PerpError() }
        let start = end - interval.step * count
        let req: PerpJSON = ["coin": coin, "interval": interval.rawValue, "startTime": start, "endTime": end]
        let raw = try await info(net, ["type": "candleSnapshot", "req": req])
        guard let rows = try perpJSON(raw) as? [PerpJSON], (2...(count + 2)).contains(rows.count) else { throw PerpError() }
        var previous = start - interval.step - 1
        let bars = try rows.map { row in
            let bar = try PerpCandle(time: row.integer("t"), open: row.positive("o"), high: row.positive("h"),
                                     low: row.positive("l"), close: row.positive("c"))
            guard try row.string("s") == coin, try row.string("i") == interval.rawValue, try row.number("v") >= 0,
                  bar.time > previous, bar.time <= end, bar.high >= max(bar.open, bar.close), bar.low <= min(bar.open, bar.close)
            else { throw PerpError() }
            previous = bar.time
            return bar
        }
        guard end - previous < 2 * interval.step else { throw PerpError() }
        return bars
    }
}

enum PerpSide: String, Codable { case long = "Long", short = "Short" }

struct PerpInput: Equatable {
    var side: PerpSide = .long
    var margin = "100"
    var leverage = 2
}

struct PerpSnapshot {
    let markets: [String: PerpMarket]
    let row: PerpMarket
    let depth: PerpDepth

    func fresh(_ now: Int) -> Bool { perpFresh(row.checked, now) && perpFresh(depth.time, now) }

    func check(_ now: Int) throws {
        guard fresh(now), row.net == depth.net, row.coin == depth.coin, markets[row.coin] == row,
              let bid = depth.bids.first?.price, let ask = depth.asks.first?.price, bid < ask
        else { throw PerpError("Prices expired. Refresh the market.") }
        guard abs(row.mark - row.oracle) * 100 <= row.oracle * 3 else { throw PerpError("Mark and oracle differ by more than 3%.") }
        guard bid * 1000 >= row.mark * 995, ask * 1000 <= row.mark * 1005 else { throw PerpError("Wait for a tighter spread.") }
    }

    func ticket(_ input: PerpInput, now: Int, close: BigInt? = nil, rate: BigInt = perpFee) throws -> PerpQuote {
        try check(now)
        let leverage = input.leverage
        guard leverage > 0, leverage <= row.maxLeverage, (0...perpScale / 100).contains(rate) else { throw PerpError() }
        let buy = (input.side == .long) != (close != nil)
        let limit = row.limit(buy: buy), lot = BigInt(10).power(18 - row.decimals)
        let size: BigInt
        if let close { size = close }
        else {
            guard perpLeverages.contains(leverage),
                  input.margin.range(of: #"^[0-9]{1,4}(?:\.[0-9]{1,2})?\z"#, options: .regularExpression) != nil,
                  let budget = try? perpUnits(input.margin), budget >= 10 * perpScale, budget <= 1000 * perpScale
            else { throw PerpError("Use $10 to $1,000 margin with at most two decimals.") }
            let reference = buy ? limit : max(row.mark, depth.bids[0].price)
            guard reference > 0 else { throw PerpError() }
            size = budget * BigInt(leverage) * perpScale / reference / lot * lot
            guard size * min(limit, row.mark) >= 10 * perpScale * perpScale else {
                throw PerpError("Increase margin to reach $10 after lot rounding.")
            }
            if let tier = row.nextTier, size * row.limit(buy: true) >= tier * perpScale {
                throw PerpError("Size reaches a higher margin tier.")
            }
        }
        guard size > 0, size % lot == 0, limit > 0 else { throw PerpError() }
        let fill = try depth.sweep(buy: buy, size: size, limit: limit)
        return PerpQuote(row: row, time: depth.time, side: input.side, leverage: leverage, closing: close != nil,
                         size: size, limit: limit, rate: rate, price: fill.price, notional: fill.notional)
    }
}

struct PerpQuote: Identifiable {
    let id = UUID()
    let row: PerpMarket
    let time: Int
    let side: PerpSide
    let leverage: Int
    let closing: Bool
    let size: BigInt
    let limit: BigInt
    let rate: BigInt
    let price: BigInt
    let notional: BigInt
    var buy: Bool { (side == .long) != closing }
    var margin: BigInt { perpCeil(notional, BigInt(leverage)) }
    var fee: BigInt { perpCeil(notional * rate, perpScale) }
    var expires: Int { min(row.checked, time) + perpAge }

    func reprice(_ snapshot: PerpSnapshot, now: Int, deadline: Int? = nil) throws -> Self {
        try snapshot.check(now)
        let next = snapshot.row
        guard now < (deadline ?? expires), row.coin == next.coin, row.net == next.net, row.id == next.id,
              row.decimals == next.decimals, row.maxLeverage == next.maxLeverage, row.nextTier == next.nextTier,
              snapshot.depth.time >= time, abs(next.mark - row.mark) * 1000 <= row.mark * 5
        else { throw PerpError("Market changed or review expired. Review a new price.") }
        let cap = next.limit(buy: buy)
        let fill = try snapshot.depth.sweep(buy: buy, size: size, limit: buy ? min(limit, cap) : max(limit, cap))
        return Self(row: next, time: snapshot.depth.time, side: side, leverage: leverage, closing: closing,
                    size: size, limit: limit, rate: rate, price: fill.price, notional: fill.notional)
    }
}
