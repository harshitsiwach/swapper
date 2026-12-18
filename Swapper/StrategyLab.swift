import BigInt
import Foundation

struct LabQuery: Equatable {
    static let sizes = [100, 500, 1000]
    static let periods: [HistoryPeriod] = [.week, .month, .year]
    var asset: Asset = PulseQuery.supported[2]
    var dollars = 500
    var period: HistoryPeriod = .month
    var paper = false
}

// Virtual cash is in cents. Floor simulated coins at 12 decimal places and
// round marks to the nearest cent. These are not transferable token units.
private let labScale = BigUInt(10).power(18 + 12 - 2)
private let tradeCost: BigUInt = 50

private func coins(_ cents: BigUInt, _ price: BigUInt) -> BigUInt {
    (cents - tradeCost) * labScale / price
}

private func mark(_ units: BigUInt, _ price: BigUInt) -> BigUInt {
    (units * price + labScale / 2) / labScale
}

func labMoney(_ cents: BigUInt) -> String {
    MarketRate.dollars(cents: cents, positive: cents > 0)
}

func labChange(_ value: BigUInt, from start: BigUInt) -> String {
    if start == value { return "0.00%" }
    let gain = value > start
    let bps = ((gain ? value - start : start - value) * 10_000 + start / 2) / start
    let sign = gain ? "+" : "-"
    if bps == 0 { return sign + "<0.01%" }
    return sign + "\(bps / 100)." + (bps % 100 < 10 ? "0" : "") + "\(bps % 100)%"
}

struct LabRun {
    let curve: [BigUInt]
    let drawdown: String
    let entries: [Int]
    var end: BigUInt { curve[curve.count - 1] }
}

struct Backtest {
    let points: [ValuePoint]
    let start: BigUInt
    let once, split: LabRun

    var lesson: String {
        if once.end == split.end { return "Both plans finished at the same value after entry costs." }
        let winner = once.end > split.end ? "Buying once" : "Splitting the buys"
        let gap = max(once.end, split.end) - min(once.end, split.end)
        return "\(winner) ended \(labMoney(gap)) ahead. Four buys kept cash on the sidelines longer and cost $1.50 more."
    }

    init?(_ query: LabQuery, points: [ValuePoint], now: Date) {
        let window = query.period.duration
        guard LabQuery.sizes.contains(query.dollars), LabQuery.periods.contains(query.period),
              PulseQuery.supported.contains(query.asset), (9...1000).contains(points.count),
              let first = points.first?.date, let last = points.last?.date,
              (0...(window / 20 + 300)).contains(now.timeIntervalSince(last)),
              now.timeIntervalSince(first) <= window + 300, last.timeIntervalSince(first) >= window * 0.9,
              points.allSatisfy({ $0.value > 0 }),
              zip(points, points.dropFirst()).allSatisfy({ (1...(window / 8)).contains($1.date.timeIntervalSince($0.date)) })
        else { return nil }
        let start = BigUInt(query.dollars * 100)
        func plan(_ count: Int) -> LabRun {
            var cash = start, position: BigUInt = 0
            var peak = start, worst = start, worstPeak = start
            let ticket = start / BigUInt(count)
            var entries: [Int] = []
            let curve = points.enumerated().map { index, point in
                // The first observed sample at or after each scheduled time, with no hindsight.
                if entries.count < count, point.date.timeIntervalSince(first) * Double(count) >= window * Double(entries.count) {
                    position += coins(ticket, point.value)
                    cash -= ticket
                    entries.append(index)
                }
                let value = cash + mark(position, point.value)
                peak = max(peak, value)
                if value * worstPeak < worst * peak {
                    worst = value
                    worstPeak = peak
                }
                return value
            }
            return LabRun(curve: curve, drawdown: labChange(worst, from: worstPeak), entries: entries)
        }
        self.points = points
        self.start = start
        once = plan(1)
        split = plan(4)
    }
}

struct PaperFill: Codable, Equatable {
    let assetID: String
    let dollars: Int?
    let price: ValuePoint
    var asset: Asset? { PulseQuery.supported.first { $0.id == assetID } }
    var label: String { (dollars.map { "Buy $\($0) of " } ?? "Sell all ") + (asset?.ticker ?? "") }
    func fresh(at now: Date) -> Bool { (0...60).contains(now.timeIntervalSince(price.date)) }
}

struct PaperBook {
    static let key = "swappy.paper.v1"
    static let start: BigUInt = 1_000_000
    private(set) var cash = start
    private(set) var positions: [Asset: BigUInt] = [:]
    private(set) var fills: [PaperFill] = []

    func value(prices: [Asset: ValuePoint], now: Date) -> BigUInt? {
        var total = cash
        for (asset, amount) in positions {
            guard let price = prices[asset], (0...60).contains(now.timeIntervalSince(price.date)), price.value > 0 else { return nil }
            total += mark(amount, price.value)
        }
        return total
    }

    mutating func trade(_ fill: PaperFill, now: Date) -> Bool {
        guard let asset = fill.asset, fill.fresh(at: now), fill.price.value > 0,
              (fills.last?.price.date ?? .distantPast) <= fill.price.date else { return false }
        if let dollars = fill.dollars {
            guard LabQuery.sizes.contains(dollars) else { return false }
            let budget = BigUInt(dollars * 100)
            let bought = coins(budget, fill.price.value)
            guard cash >= budget, bought > 0 else { return false }
            cash -= budget
            positions[asset, default: 0] += bought
        } else {
            guard let held = positions[asset] else { return false }
            let proceeds = mark(held, fill.price.value)
            guard proceeds > tradeCost else { return false }
            cash += proceeds - tradeCost
            positions[asset] = nil
        }
        fills.append(fill)
        return true
    }

    // Reconstruct balances from the virtual trades only. Corrupt storage must
    // not look like a fresh account or become an excuse to overwrite history.
    static func restore(_ data: Data) -> Self? {
        var book = PaperBook()
        if data.isEmpty { return book }
        guard let fills = try? JSONDecoder().decode([PaperFill].self, from: data) else { return nil }
        for fill in fills where !book.trade(fill, now: fill.price.date) { return nil }
        return book
    }
}
