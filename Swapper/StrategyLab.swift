import BigInt
import Foundation

struct LabQuery: Equatable {
    static let sizes = [100, 500, 1000]
    static let periods: [HistoryPeriod] = [.week, .month, .year]
    var asset: Asset = PulseQuery.supported[2]
    var dollars = 500
    var period: HistoryPeriod = .month
    var paper = false
    var rule: StrategyRule = .split
}

struct TrendRule: Equatable, Codable {
    static let fastOptions = [2, 5, 10]
    static let slowOptions = [12, 20, 50]
    static let allocations = [25, 50, 100]
    var fast = 5
    var slow = 20
    var allocation = 100
    var valid: Bool {
        Self.fastOptions.contains(fast) && Self.slowOptions.contains(slow) && Self.allocations.contains(allocation)
    }
}

enum StrategyRule: Equatable, Codable {
    case split, trend(TrendRule), dip(Int)

    static let drops = [3, 5, 10]

    var name: String {
        switch self {
        case .split: "Steady buys"
        case .trend: "Follow the trend"
        case .dip: "Dip and rebound"
        }
    }

    var label: String {
        switch self {
        case .split: "Four buys"
        case .trend(let rule): "Trend \(rule.fast)/\(rule.slow)"
        case .dip(let drop): "\(drop)% dip"
        }
    }

    var explanation: String {
        switch self {
        case .split: "Make four equal buys, one at the start of each quarter of the period. Hold to the end."
        case .trend(let rule):
            "Buy with \(rule.allocation)% of cash when the last \(rule.fast) prices average more than the last \(rule.slow). Sell all when they no longer do."
        case .dip(let drop):
            "Buy with half the cash after a \(drop)% drop from a high. Sell when the price returns to that high."
        }
    }

    var risk: String {
        switch self {
        case .split: "The full budget is at risk after the fourth buy."
        case .trend: "Repeated price reversals can pile up fees."
        case .dip: "There's no stop-loss. The price might never recover."
        }
    }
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
    let entries, exits: [Int]
    let exposure: String
    var end: BigUInt { curve[curve.count - 1] }
    var fees: String { labMoney(BigUInt(entries.count + exits.count) * tradeCost) }

    enum Action { case buy(BigUInt), exit, hold }

    init(points: [ValuePoint], start: BigUInt, decide: (Int, BigUInt, Bool, Int) -> Action) {
        var cash = start, position: BigUInt = 0
        var peak = start, worst = start, worstPeak = start
        var buys: [Int] = [], sales: [Int] = []
        var invested = 0
        curve = points.enumerated().map { index, point in
            switch decide(index, cash, position > 0, buys.count) {
            case .buy(let ticket) where ticket > tradeCost && ticket <= cash:
                let units = coins(ticket, point.value)
                if units > 0 {
                    position += units
                    cash -= ticket
                    buys.append(index)
                }
            case .exit:
                let proceeds = mark(position, point.value)
                if proceeds > tradeCost {
                    cash += proceeds - tradeCost
                    position = 0
                    sales.append(index)
                }
            default: break
            }
            if position > 0, index + 1 < points.count {
                invested += Int(points[index + 1].date.timeIntervalSince(point.date))
            }
            let value = cash + mark(position, point.value)
            peak = max(peak, value)
            if value * worstPeak < worst * peak { worst = value; worstPeak = peak }
            return value
        }
        entries = buys
        exits = sales
        drawdown = labChange(worst, from: worstPeak)
        let span = BigUInt(Int(points[points.count - 1].date.timeIntervalSince(points[0].date)))
        exposure = span == 0 ? "--" : labChange(span + BigUInt(invested), from: span).replacingOccurrences(of: "+", with: "")
    }
}

struct Backtest {
    let points: [ValuePoint]
    let start: BigUInt
    let once, split: LabRun

    // Give every replay the same starting cash, independent of any saved paper trades.
    func practiceTotal(_ run: LabRun) -> BigUInt {
        PaperBook.start - start + run.end
    }

    var lesson: String {
        if once.end == split.end { return "Both plans finished at the same value after entry costs." }
        let winner = once.end > split.end ? "Buying once" : "Splitting the buys"
        let gap = max(once.end, split.end) - min(once.end, split.end)
        return "\(winner) ended \(labMoney(gap)) ahead. Four buys kept cash on the sidelines longer and cost $1.50 more."
    }

    func trend(_ rule: TrendRule) -> LabRun? {
        guard rule.valid, points.count > rule.slow else { return nil }
        var sums: [BigUInt] = [0]
        for point in points { sums.append(sums[sums.count - 1] + point.value) }
        return LabRun(points: points, start: start) { i, cash, held, _ in
            guard i >= rule.slow else { return .hold }
            // Prefix i only includes observations before the simulated fill.
            let fast = (sums[i] - sums[i - rule.fast]) * BigUInt(rule.slow)
            let slow = (sums[i] - sums[i - rule.slow]) * BigUInt(rule.fast)
            if (fast > slow) == held { return .hold }
            return held ? .exit : .buy(cash * BigUInt(rule.allocation) / 100)
        }
    }

    func simulate(_ rule: StrategyRule) -> LabRun? {
        switch rule {
        case .split: return split
        case .trend(let rule): return trend(rule)
        case .dip(let drop):
            guard StrategyRule.drops.contains(drop) else { return nil }
            var high = points[0].value
            return LabRun(points: points, start: start) { i, cash, held, _ in
                guard i > 0 else { return .hold }
                // Freeze the pre-dip high while invested. Signals fill one sample later.
                let previous = points[i - 1].value
                if held {
                    guard previous >= high else { return .hold }
                    high = previous
                    return .exit
                }
                high = max(high, previous)
                return previous * 100 <= high * BigUInt(100 - drop) ? .buy(cash / 2) : .hold
            }
        }
    }

    func lesson(for rule: StrategyRule, run: LabRun) -> String {
        if rule == .split { return lesson }
        if run.entries.isEmpty { return "No buy signal triggered a trade in this period. The full budget stayed in cash." }
        let winner = once.end > run.end ? "Buying once" : rule.name
        let gap = max(once.end, run.end) - min(once.end, run.end)
        let lead = gap == 0 ? "Both plans finished even." : "\(winner) ended \(labMoney(gap)) ahead."
        return "\(lead) The rule held the coin for \(run.exposure) of the period."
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
        guard start <= PaperBook.start else { return nil }
        func plan(_ count: Int) -> LabRun {
            let ticket = start / BigUInt(count)
            return LabRun(points: points, start: start) { i, _, _, buys in
                let elapsed = points[i].date.timeIntervalSince(first)
                return buys < count && elapsed * Double(count) >= window * Double(buys) ? .buy(ticket) : .hold
            }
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
    var marks: [String: BigUInt]?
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
    private(set) var equity: [BigUInt?] = []

    func value(prices: [Asset: ValuePoint], now: Date) -> BigUInt? {
        var total = cash
        for (asset, amount) in positions {
            guard let price = prices[asset], (0...60).contains(now.timeIntervalSince(price.date)), price.value > 0 else { return nil }
            total += mark(amount, price.value)
        }
        return total
    }

    mutating func trade(_ fill: PaperFill, now: Date, prices: [Asset: ValuePoint] = [:]) -> Bool {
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
        // Only record public marks at the fill's own observation time. Older
        // ledgers may lack marks for other holdings, so preserve explicit gaps.
        var saved = fill
        var marks: [String: BigUInt] = [:]
        var total = cash
        var complete = true
        for (held, units) in positions {
            if held == asset { total += mark(units, fill.price.value); continue }
            let quote = prices[held]
            let value = quote?.date == fill.price.date ? quote?.value : fill.marks?[held.id]
            guard let value, value > 0 else { complete = false; continue }
            marks[held.id] = value
            total += mark(units, value)
        }
        saved.marks = marks.isEmpty ? nil : marks
        fills.append(saved)
        equity.append(complete ? total : nil)
        return true
    }

    // Reconstruct balances from the virtual trades only. Corrupt storage must
    // not look like a fresh account or become an excuse to overwrite history.
    static func read(_ defaults: UserDefaults = .standard) -> Self? {
        guard let stored = defaults.object(forKey: key) else { return PaperBook() }
        guard let data = stored as? Data else { return nil }
        return restore(data)
    }

    static func restore(_ data: Data) -> Self? {
        var book = PaperBook()
        guard let fills = try? JSONDecoder().decode([PaperFill].self, from: data) else { return nil }
        let supported = Set(PulseQuery.supported.map(\.id))
        for fill in fills {
            guard fill.price.date.timeIntervalSince1970 > 0,
                  fill.marks?.allSatisfy({ supported.contains($0.key) && $0.value > 0 }) ?? true,
                  book.trade(fill, now: fill.price.date) else { return nil }
        }
        return book
    }
}
