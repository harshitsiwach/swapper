import BigInt
import Foundation

struct PilotPlan: Codable, Equatable {
    static let losses = [5, 10, 20]
    static let targets = [0, 10, 25, 50]
    static let example = "Watch SOL with a $500 practice budget. Buy after a 5% dip, sell when it recovers, and pause if I lose $50."
    var coin = "BTC"
    var rule: StrategyRule = .trend(TrendRule(allocation: 50))
    var budget = 500
    var period: HistoryPeriod = .day
    var leverage = 1
    var loss = 10
    var target = 0
    var dollars: BigInt { BigInt(budget) * perpScale }
    var duration: Int { Int(period.duration) * 1000 }
    var interval: PerpInterval {
        switch period {
        case .day: .quarter
        case .week: .hour
        case .month: .fourHours
        case .year: .day
        }
    }
    var valid: Bool {
        guard perpCoin(coin), LabQuery.sizes.contains(budget), (1...3).contains(leverage),
              Self.losses.contains(loss), Self.targets.contains(target) else { return false }
        switch rule {
        case .dip(let drop): return StrategyRule.drops.contains(drop)
        case .trend(let trend): return trend.valid
        case .split: return true
        }
    }
    var terms: String {
        "\(coin) long / \(leverage)x isolated / \(period.rawValue). \(rule.explanation) " +
        "$\(budget) virtual budget. Stop at $\(budget * loss / 100) loss." +
        (target == 0 ? "" : " Take profit at \(target)%.")
    }

    static func copy(_ strategy: PracticeStrategy) -> Self {
        let query = strategy.query
        return Self(coin: query.asset.ticker, rule: query.rule, budget: query.dollars, period: query.period)
    }

    // The entire proposal must match. Neither a code nor text can request a wallet or a trade.
    static func propose(_ raw: String) -> Self? {
        if let strategy = PracticeStrategy(code: raw) { return copy(strategy) }
        guard raw.utf8.count <= 180, raw.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        let prompt = raw.lowercased().split(separator: " ").joined(separator: " ")
        let pattern = #"^watch ([a-z0-9]{1,16}) with (?:a )?\$(100|500|1,?000)(?: practice budget)?(?: at ([123])x)?[.,] (?:buy (?:after )?a (3|5|10)% dip(?:, sell when it recovers)?|follow the trend|make four buys)[.,] (?:and )?(?:stop|pause) if i lose \$(\d{1,3})\.?\z"#
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: prompt, range: NSRange(prompt.startIndex..., in: prompt))
        else { return nil }
        func field(_ index: Int) -> String? { Range(match.range(at: index), in: prompt).map { String(prompt[$0]) } }
        guard let name = field(1), let budget = field(2).flatMap({ Int($0.replacingOccurrences(of: ",", with: "")) }),
              let amount = field(5).flatMap(Int.init), let loss = losses.first(where: { budget * $0 == amount * 100 })
        else { return nil }
        var plan = Self(coin: name.uppercased(), budget: budget, leverage: field(3).flatMap(Int.init) ?? 1, loss: loss)
        if let drop = field(4).flatMap(Int.init) { plan.rule = .dip(drop) }
        else if prompt.contains("four buys") { plan.rule = .split }
        return plan.valid ? plan : nil
    }
}

enum PilotStatus: String, Codable { case watching = "Watching", paused = "Paused", finished = "Finished" }
enum PilotSignal: String, Codable { case enter = "Enter", exit = "Exit" }

struct PilotScore: Codable, Equatable {
    var mark: BigInt
    var closed = 0
    var wins = 0

    mutating func close(_ holding: PerpPosition, before: BigInt, after: BigInt) {
        closed += 1
        if after > before + holding.margin + holding.fees { wins += 1 }
    }
}

struct PilotRun: Codable, Equatable {
    static let key = "pilot-v1"
    let plan: PilotPlan
    var book: VirtualBook
    let started: Int
    var last: Int
    var depthTime: Int
    var high: BigInt
    var samples: [BigInt]
    var count = 1
    var parts = 0
    var pending: PilotSignal?
    var status = PilotStatus.watching
    var reason = ""
    var score: PilotScore?
    var end: Int { started + plan.duration }
    var held: PerpPosition? { book.positions.first }
    var lastEquity: BigInt? {
        guard let held else { return book.cash }
        guard let score else { return nil }
        return book.cash + max(0, held.collateral + held.pnl(score.mark))
    }

    var valid: Bool {
        guard plan.valid, book.valid, started > 0, started < 8_640_000_000_000_000, last > 0, last < 8_640_000_000_000_000,
              depthTime > 0, depthTime < 8_640_000_000_000_000, (1...100_000_000).contains(count),
              (0...4).contains(parts), high > 0, high.bitWidth <= 144, samples.count <= 50, reason.count <= 240,
              book.positions.count <= 1 else { return false }
        if let score, !(score.mark > 0 && score.mark.bitWidth <= 144 &&
                       (0...count).contains(score.closed) && (0...score.closed).contains(score.wins)) { return false }
        guard let held else { return true }
        return status != .finished && held.coin == plan.coin && held.side == .long && held.leverage == plan.leverage
    }

    // On-disk state is a checkpoint, never permission to restart or fill an old signal.
    var checkpoint: Self {
        var saved = self
        if saved.status == .watching {
            saved.status = .paused
            saved.reason = "Paused. Review before resuming with fresh prices."
        }
        saved.pending = nil
        saved.samples = []
        return saved
    }

    static func start(_ plan: PilotPlan, snapshot s: PerpSnapshot, now: Int) throws -> Self {
        guard plan.valid else { throw PerpError("Choose supported paper settings.") }
        var run = Self(plan: plan, book: VirtualBook(cash: plan.dollars), started: now, last: s.row.checked,
                       depthTime: s.depth.time, high: s.row.mark, samples: [s.row.mark])
        try run.check(s, now)
        run.score = PilotScore(mark: s.row.mark)
        run.note(now, "Started \(plan.rule.name) on \(plan.coin) at \(s.row.mark.perpPrice). Paper only.")
        return run
    }

    private func check(_ s: PerpSnapshot, _ now: Int) throws {
        guard s.row.net == .mainnet, s.row.coin == plan.coin, plan.leverage <= s.row.maxLeverage else { throw PerpError() }
        try s.check(now)
    }

    private mutating func note(_ now: Int, _ message: String) {
        reason = message
        book.note(now, message)
    }

    mutating func pause(_ now: Int, _ message: String = "Paused. Open positions stay in the simulation.") {
        guard status == .watching else { return }
        status = .paused
        pending = nil
        note(now, message)
    }

    mutating func resume(_ s: PerpSnapshot, now: Int) throws {
        guard status == .paused, s.row.checked >= last, s.depth.time >= depthTime else { throw PerpError() }
        try check(s, now)
        if held == nil { high = s.row.mark }
        samples = [s.row.mark]
        pending = nil
        status = .watching
        note(now, "Resumed. Missed signals were skipped.")
        observe(s, now: now, funding: true)
    }

    mutating func stop(_ s: PerpSnapshot, now: Int, why: String = "Stopped by you.") throws {
        guard status != .finished, s.row.checked >= last else { throw PerpError() }
        try check(s, now)
        settle(s, now: now, funding: true)
        last = s.row.checked
        try close(s, now: now)
        status = .finished
        pending = nil
        note(now, why)
    }

    private mutating func close(_ s: PerpSnapshot, now: Int) throws {
        guard let held else { return }
        let cash = book.cash
        try book.fill(held.close(s, now: now), now: now)
        score?.close(held, before: cash, after: book.cash)
    }

    private mutating func settle(_ s: PerpSnapshot, now: Int, funding: Bool) {
        let position = held
        book.settle(s.markets, now: now, includeFunding: funding)
        score?.mark = s.row.mark
        if position != nil && held == nil { score?.closed += 1 }
    }

    private mutating func observe(_ s: PerpSnapshot, now: Int, funding: Bool) {
        let wasOpen = held != nil
        settle(s, now: now, funding: funding)
        last = s.row.checked
        depthTime = s.depth.time
        count += 1
        guard let value = book.equity(s.markets, now: now) else { return pause(now, "Missing mark. Resume with fresh prices.") }
        let why: String
        if wasOpen && held == nil { why = "Liquidation ended this run." }
        else if value * 100 <= plan.dollars * BigInt(100 - plan.loss) { why = "Loss limit reached." }
        else if plan.target > 0 && value * 100 >= plan.dollars * BigInt(100 + plan.target) { why = "Profit target reached." }
        else if now >= end { why = "Time limit reached." }
        else { return }
        do { try stop(s, now: now, why: why) }
        catch { pause(now, "No paper exit. \(perpMessage(error))") }
    }

    private mutating func enter(_ s: PerpSnapshot, now: Int) throws {
        let percent: Int
        switch plan.rule {
        case .split: percent = 25
        case .dip: percent = 50
        case .trend(let rule): percent = rule.allocation
        }
        let cash = plan.rule == .split ? plan.dollars : min(plan.dollars, book.cash)
        let cents = cash * BigInt(percent) * 998 / 1000 / perpScale
        let input = PerpInput(margin: Amounts.fromUnits(String(cents), decimals: 2), leverage: plan.leverage)
        try book.fill(s.ticket(input, now: now), now: now, installment: plan.rule == .split)
    }

    private mutating func decide(_ mark: BigInt, now: Int) {
        if held == nil { high = max(high, mark) }
        samples = samples.suffix(49) + [mark]
        pending = nil
        let waiting: String
        switch plan.rule {
        case .dip(let drop):
            if held == nil, mark * 100 <= high * BigInt(100 - drop) { pending = .enter }
            else if held != nil, mark >= high { pending = .exit }
            waiting = held == nil ? "Waiting for a \(drop)% dip." : "Waiting for recovery."
        case .trend(let trend):
            if samples.count >= trend.slow {
                let fast = samples.suffix(trend.fast).reduce(BigInt(0), +) * BigInt(trend.slow)
                let slow = samples.suffix(trend.slow).reduce(BigInt(0), +) * BigInt(trend.fast)
                if (fast > slow) != (held != nil) { pending = fast > slow ? .enter : .exit }
                waiting = held != nil ? "Holding. Fast average above slow." : "No entry. Fast average is not above slow."
            } else { waiting = "Collecting \(trend.slow) observations." }
        case .split: return
        }
        if let pending { note(now, "\(pending.rawValue) signal at \(mark.perpPrice). Waiting for the next price.") }
        else if reason != waiting { note(now, waiting) }
    }

    mutating func advance(_ s: PerpSnapshot, now: Int, replayStep: Int? = nil) {
        guard status == .watching else { return }
        guard now >= last, now - last <= (replayStep ?? 30_000), pending == nil || replayStep != nil || perpFresh(depthTime, now)
        else { return pause(now, "Price gap. Resume with fresh prices; no signals replayed.") }
        do {
            try check(s, now)
            guard s.row.checked > last, s.depth.time > depthTime else { return }
            observe(s, now: now, funding: replayStep == nil)
            guard status == .watching else { return }
            if plan.rule == .split {
                let due = (now - started) * 4 / plan.duration + 1
                guard due > parts else { reason = "Holding after slot \(parts) of 4."; return }
                if due > parts + 1 { note(now, "Skipped scheduled buys while away.") }
                try enter(s, now: now)
                parts = due
                reason = "Scheduled buy \(due) of 4."
                return
            }
            if pending == .enter { try enter(s, now: now) }
            else if pending == .exit, held != nil {
                try close(s, now: now)
                high = s.row.mark
            }
            decide(s.row.mark, now: now)
        } catch { pause(now, "No paper fill. \(perpMessage(error))") }
    }
}

struct PilotReport {
    let end: BigInt
    let drawdown: String
    let entries: Int
    let reason: String
}

extension PilotPlan {
    func replay(_ row: PerpMarket, feed: PerpFeed) async throws -> PilotReport {
        let checked = perpNow()
        let bars = try await feed.candles(.mainnet, coin: coin, interval: interval, count: duration / interval.step + 2, end: checked)
        return try replay(row, candles: bars, checked: checked)
    }

    func replay(_ row: PerpMarket, candles: [PerpCandle], checked: Int) throws -> PilotReport {
        let step = interval.step, count = duration / interval.step + 1
        let closes = candles.filter { $0.time + step <= checked }.suffix(count)
        guard valid, closes.count == count, let last = closes.last, checked - last.time < 2 * step,
              zip(closes, closes.dropFirst()).allSatisfy({ $1.time - $0.time == step }) else {
            throw PerpError("Need consecutive closed candles. Try a shorter run.")
        }
        var run: PilotRun?, peak = dollars, draw = BigInt(0), entries = 0
        for candle in closes {
            try Task.checkCancellation()
            let mark = candle.close, time = candle.time + step
            guard mark > 0 else { throw PerpError() }
            var item = row
            item.mark = mark
            item.oracle = mark
            item.funding = 0
            item.checked = time
            // Past closes have no historical book. Charge 5 bps against each fill.
            let cost = perpCeil(mark, 2000), size = 5000 * perpScale * perpScale / mark
            let depth = PerpDepth(net: row.net, coin: coin, time: time, bids: [.init(price: mark - cost, size: size)],
                                  asks: [.init(price: mark + cost, size: size)])
            let s = PerpSnapshot(markets: [coin: item], row: item, depth: depth)
            let before = run?.held?.size ?? 0
            if run == nil { run = try PilotRun.start(self, snapshot: s, now: time) }
            else { run?.advance(s, now: time, replayStep: step) }
            guard let state = run, let value = state.book.equity(s.markets, now: time) else { throw PerpError() }
            guard state.status != .paused else { throw PerpError(state.reason) }
            if (state.held?.size ?? 0) > before { entries += 1 }
            peak = max(peak, value)
            draw = max(draw, (peak - value) * perpScale / peak)
            if state.status == .finished { break }
        }
        guard let run, run.status == .finished else { throw PerpError() }
        return PilotReport(end: run.book.cash, drawdown: draw.perpPercent(of: perpScale).replacingOccurrences(of: "+", with: ""),
                           entries: entries, reason: run.reason)
    }
}
