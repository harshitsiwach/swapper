import BigInt
import Foundation

// Only public observations are stored. Rebuild both curves from the same
// post-copy prices, never from a balance or performance claim in a share code.
struct StrategyTrack: Codable, Equatable, Identifiable {
    let code: String
    let since: Date?
    private(set) var samples: [ValuePoint] = []
    private(set) var mark: ValuePoint?
    var id: String { code }
    var plan: PracticeStrategy? { PracticeStrategy(code: code) }

    static func spacing(_ period: HistoryPeriod) -> TimeInterval {
        switch period {
        case .week: 1800
        case .month: 7200
        case .year: 86400
        case .day: 900
        }
    }

    var valid: Bool {
        guard let plan, plan.code == code else { return false }
        guard let since else { return samples.isEmpty && mark == nil }
        let step = Self.spacing(plan.query.period), end = since.addingTimeInterval(plan.query.period.duration)
        func good(_ p: ValuePoint) -> Bool {
            p.date >= since && p.date <= end && p.value > 0 && p.value.bitWidth <= 113
        }
        return since.timeIntervalSince1970 > 0 && end.timeIntervalSince1970 < 8_640_000_000_000 &&
            samples.count <= 400 && samples.allSatisfy(good) &&
            zip(samples, samples.dropFirst()).allSatisfy { $1.date.timeIntervalSince($0.date) >= step } &&
            (mark.map { good($0) && !samples.isEmpty && $0.date > (samples.last?.date ?? since) } ?? true)
    }

    func updated(history: [ValuePoint], spot: ValuePoint?, now: Date) -> Self {
        guard let since, let plan else { return self }
        let step = Self.spacing(plan.query.period), end = since.addingTimeInterval(plan.query.period.duration)
        var next = self
        func eligible(_ point: ValuePoint) -> Bool {
            point.date >= since && point.date <= min(end, now) && point.value > 0 && point.value.bitWidth <= 113
        }
        for point in history where eligible(point) {
            if let last = next.samples.last, point.date.timeIntervalSince(last.date) < step { continue }
            next.samples.append(point)
        }
        // A fresh quote can establish the opening price. Later refreshes
        // only mark the position; tapping Refresh cannot manufacture fills.
        if let spot, eligible(spot), now.timeIntervalSince(spot.date) <= 60 {
            if next.samples.isEmpty { next.samples = [spot] }
            else if spot.date > (next.mark?.date ?? since) { next.mark = spot }
        }
        if let mark = next.mark, let last = next.samples.last, last.date >= mark.date { next.mark = nil }
        return next
    }
}

struct StrategyPerformance {
    let points: [ValuePoint]
    let start: BigUInt
    let once: LabRun
    let run: LabRun
    let wins: Int
    let gaps: [Int]
    let decision: String
    var net: BigInt { BigInt(run.end) - BigInt(start) }
    var realized: BigInt { BigInt(run.exits.last.map { run.curve[$0] } ?? start) - BigInt(start) }

    init?(_ record: StrategyTrack) {
        guard let query = record.plan?.query, let since = record.since, let first = record.samples.first else { return nil }
        let prices = record.samples + (record.mark.map { [$0] } ?? [])
        let budget = BigUInt(query.dollars * 100)
        let step = StrategyTrack.spacing(query.period)
        var high = first.value, slot = -1, window = 0, breaks: [Int] = []
        let result = LabRun(points: prices, start: budget) { i, cash, held, _ in
            guard i < record.samples.count else { return .hold }
            let previous = i > 0 ? prices[i - 1] : first
            if prices[i].date.timeIntervalSince(i > 0 ? previous.date : since) > step * 2 {
                breaks.append(i)
                window = i
                if !held { high = prices[i].value }
            }
            switch query.rule {
            case .split:
                let due = min(3, Int(prices[i].date.timeIntervalSince(since) * 4 / query.period.duration))
                guard due > slot else { return .hold }
                slot = due
                return .buy(budget / 4)
            case .dip(let drop):
                guard i > window else { return .hold }
                if held {
                    guard previous.value >= high else { return .hold }
                    high = previous.value
                    return .exit
                }
                high = max(high, previous.value)
                return previous.value * 100 <= high * BigUInt(100 - drop) ? .buy(cash / 2) : .hold
            case .trend(let rule):
                guard i - window >= rule.slow else { return .hold }
                func sum(_ count: Int) -> BigUInt { prices[(i - count)..<i].reduce(0) { $0 + $1.value } }
                let above = sum(rule.fast) * BigUInt(rule.slow) > sum(rule.slow) * BigUInt(rule.fast)
                guard above != held else { return .hold }
                return above ? .buy(cash * BigUInt(rule.allocation) / 100) : .exit
            }
        }
        points = prices
        start = budget
        once = LabRun(points: prices, start: budget) { i, _, _, _ in i == 0 ? .buy(budget) : .hold }
        run = result
        gaps = breaks
        wins = zip(result.entries, result.exits).filter { buy, sell in
            result.curve[sell] > (buy == 0 ? budget : result.curve[buy - 1])
        }.count
        let held = result.entries.count > result.exits.count
        let count = record.samples.count - window
        let last = record.samples[record.samples.count - 1].value
        switch query.rule {
        case .split: decision = "Holding after \(result.entries.count) of 4 scheduled buys."
        case .dip(let drop):
            if held {
                decision = last >= high ? "Recovery signal. Paper exit at the next sample." : "Holding for a return to the pre-dip high."
            } else {
                decision = last * 100 <= high * BigUInt(100 - drop) ? "Dip signal. Paper buy at the next sample." :
                    "In cash. Watching for a \(drop)% drop."
            }
        case .trend(let rule):
            if count < rule.slow { decision = "Collecting prices: \(count) of \(rule.slow)." }
            else {
                func sum(_ n: Int) -> BigUInt { record.samples.suffix(n).reduce(0) { $0 + $1.value } }
                let above = sum(rule.fast) * BigUInt(rule.slow) > sum(rule.slow) * BigUInt(rule.fast)
                if above != held { decision = above ? "Trend signal. Paper buy at the next sample." : "Trend reversed. Paper exit at the next sample." }
                else { decision = held ? "Holding while the fast average leads." : "In cash until the fast average leads." }
            }
        }
    }
}

func strategyPnL(_ cents: BigInt) -> String {
    (cents < 0 ? "-" : cents > 0 ? "+" : "") + labMoney(cents.magnitude)
}

func strategyWins(_ wins: Int, _ closed: Int) -> String {
    closed == 0 ? "No exits" : "\(wins)/\(closed) (\((wins * 100 + closed / 2) / closed)%)"
}
