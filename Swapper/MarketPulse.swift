import BigInt
import Foundation

enum PulseLens: String, CaseIterable {
    case move, range, dip

    var label: String {
        switch self {
        case .move: "Change"
        case .range: "Range"
        case .dip: "Biggest dip"
        }
    }

    var explanation: String {
        switch self {
        case .move: "Change compares the first and last prices. It doesn't include trading costs."
        case .range: "The gap between the highest and lowest samples, as a share of the starting price."
        case .dip: "The largest drop from a peak to a later sample. A recovery can hide this in the final change."
        }
    }
}

struct PulseQuery: Hashable {
    static let supported = ["bitcoin.btc", "ethereum.eth", "solana.sol", "bsc.bnb", "ethereum.usdc", "ethereum.usdt"]
        .compactMap { AssetRegistry.asset(id: $0) }
    var assets = supported
    var period: HistoryPeriod = .day
    var lens: PulseLens = .move

    var single: Asset? { assets.count == 1 ? assets.first : nil }
    var title: String { assets.count > 2 ? "Market pulse" : assets.map(\.ticker).joined(separator: " vs ") }

    static func asset(_ name: String) -> Asset? {
        let aliases = ["bitcoin": "BTC", "ether": "ETH", "ethereum": "ETH", "solana": "SOL", "tether": "USDT"]
        let symbol = aliases[name.lowercased()] ?? name.uppercased()
        return supported.first { $0.marketSymbol == symbol }
    }

    var example: String? {
        guard let asset = single else { return nil }
        if asset.ticker == "USDC" { return "Swap 1 SOL on Solana to USDC on Ethereum" }
        return "Swap 100 USDC on Base to \(asset.ticker) on \(asset.chainMeta.name)"
    }
}

// Keep the original fractions for comparisons. Rounded labels can look equal.
private struct PulseRatio: Comparable {
    let n: BigUInt
    let d: BigUInt
    static func < (a: Self, b: Self) -> Bool { a.n * b.d < b.n * a.d }
    static func == (a: Self, b: Self) -> Bool { a.n * b.d == b.n * a.d }

    var magnitude: String {
        let bps = (n * 10_000 + d / 2) / d
        if bps == 0 && n > 0 { return "<0.01%" }
        return "\(bps / 100)." + (bps % 100 < 10 ? "0" : "") + "\(bps % 100)%"
    }
}

struct PulseReading {
    let asset: Asset
    let points: [ValuePoint]
    let historyChecked: Date
    let first, last, low, high: ValuePoint
    private let dip: PulseRatio

    init?(asset: Asset, history: [ValuePoint], current: ValuePoint, period: HistoryPeriod, now: Date, historyChecked: Date? = nil) {
        self.historyChecked = historyChecked ?? now
        guard let start = history.first, let end = history.last, start.value > 0,
              (0..<300).contains(now.timeIntervalSince(self.historyChecked)),
              current.value > 0, (0...90).contains(now.timeIntervalSince(current.date)),
              current.date >= end.date, end.date.timeIntervalSince(start.date) >= period.duration * 0.9,
              now.timeIntervalSince(end.date) <= period.duration * 0.05,
              now.timeIntervalSince(start.date) <= period.duration + 300 else { return nil }
        let samples = history.filter { $0.date < current.date } + [current]
        var peak = start, bottom = start, previous = start
        var largest = PulseRatio(n: 0, d: 1)
        for point in samples.dropFirst() {
            guard point.value > 0, point.date > previous.date else { return nil }
            if point.value > peak.value { peak = point }
            if point.value < bottom.value { bottom = point }
            largest = max(largest, PulseRatio(n: peak.value - point.value, d: peak.value))
            previous = point
        }
        self.asset = asset
        points = samples
        first = start
        last = current
        high = peak
        low = bottom
        dip = largest
    }

    private func ratio(_ lens: PulseLens) -> PulseRatio {
        switch lens {
        case .move: PulseRatio(n: last.value, d: first.value)
        case .range: PulseRatio(n: high.value - low.value, d: first.value)
        case .dip: dip
        }
    }

    func value(_ lens: PulseLens) -> String {
        if lens == .move { return last.change(from: first) ?? "Unavailable" }
        return ratio(lens).magnitude
    }

    var recoveredDip: Bool { last.value >= first.value && dip.n * 100 >= dip.d }
    var wideRange: Bool { (high.value - low.value) * 20 >= first.value }

    static func boardBrief(_ board: MarketBoard, readings: [PulseReading]) -> String {
        let query = PulseQuery(assets: board.assets, period: board.period, lens: board.lens)
        let rows = board.assets.compactMap { asset in readings.first { $0.asset == asset } }
        guard rows.count == board.assets.count, rows.count > 2,
              let leader = rows.max(by: { $0.ratio(board.lens) < $1.ratio(board.lens) }) else {
            return summary(query, readings: rows)
        }
        let label = switch board.lens {
        case .move: "highest return"
        case .range: "widest range"
        case .dip: "biggest dip"
        }
        let result = leader.value(board.lens)
        let same = rows.filter { $0.value(board.lens) == result }.count
        let subject = same == 1 ? "\(leader.asset.ticker) had" : "\(same) markets show"
        let rising = rows.filter { $0.last.value > $0.first.value }.count
        return "\(subject) the \(label): \(result)." + (board.lens == .move ? " \(rising) of \(rows.count) markets rose." : "")
    }

    static func summary(_ query: PulseQuery, readings: [PulseReading]) -> String {
        let rows = query.assets.compactMap { asset in readings.first { $0.asset == asset } }
        guard rows.count == query.assets.count, let first = rows.first else {
            return "Only \(rows.count) of \(query.assets.count) markets available. No comparison until all prices are fresh."
        }
        if rows.count > 2 {
            let up = rows.filter { $0.last.value > $0.first.value }.count
            let down = rows.filter { $0.last.value < $0.first.value }.count
            return "\(up) up, \(down) down, \(rows.count - up - down) flat across these six markets."
        }
        let lens = query.lens
        if rows.count == 1 {
            switch lens {
            case .move: return "\(first.asset.ticker) went from \(first.first.price) to \(first.last.price) (\(first.value(lens)))."
            case .range: return "\(first.asset.ticker) ranged from \(first.low.price) to \(first.high.price), a spread of \(first.value(lens))."
            case .dip: return "\(first.asset.ticker)'s biggest peak-to-trough drop was \(first.value(lens))."
            }
        }
        let a = first.ratio(lens), b = rows[1].ratio(lens)
        if a == b { return "Both markets had the same \(lens.label.lowercased()): \(first.value(lens))." }
        let (leader, other) = a > b ? (first, rows[1]) : (rows[1], first)
        let label = lens == .move ? "higher return" : lens == .range ? "wider range" : "larger dip"
        if leader.value(lens) == other.value(lens) { return "The two results are equal at the precision shown." }
        return "\(leader.asset.ticker) had the \(label): \(leader.value(lens)) vs \(other.value(lens)) for \(other.asset.ticker)."
    }
}

struct PulseSnapshot {
    let rows: [PulseReading]
    let checked: Date?

    static func load(assets: [Asset], period: HistoryPeriod) async -> Self {
        async let prices = try? MarketSnapshot.fetch()
        let histories = await withTaskGroup(of: (Asset, PriceHistory.Snapshot?).self) { group in
            for asset in assets {
                group.addTask {
                    (asset, try? await PriceHistory.shared.snapshot(for: asset, period: period))
                }
            }
            var data: [Asset: PriceHistory.Snapshot] = [:]
            for await (asset, history) in group { data[asset] = history }
            return data
        }
        let snapshot = await prices
        let now = Date()
        let rows = assets.compactMap { asset -> PulseReading? in
            guard let point = snapshot?.reference(for: asset, now: now), let history = histories[asset] else { return nil }
            return PulseReading(asset: asset, history: history.points, current: point, period: period, now: now,
                                historyChecked: history.checked)
        }
        return Self(rows: rows, checked: snapshot?.checkedAt)
    }
}
