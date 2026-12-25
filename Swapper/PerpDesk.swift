import Combine
import Foundation

enum PerpMode: String, Identifiable, CaseIterable {
    case paper = "Paper", autopilot = "Autopilot", testnet = "Testnet", live = "Live"
    var id: String { rawValue }
    var network: PerpNet { self == .testnet ? .testnet : .mainnet }
    var wallet: Bool { self == .testnet || self == .live }

    static func destination(_ text: String) -> Self? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "perps", "open perps", "hyperliquid perps", "open hyperliquid perps": .paper
        case "autopilot", "swappy autopilot", "open autopilot": .autopilot
        default: nil
        }
    }
}

enum PilotCommand: String, Identifiable {
    case start = "Start paper Autopilot", resume = "Resume paper run", pause = "Pause Autopilot"
    case stop = "End paper run", clear = "Clear paper run"
    var id: String { rawValue }
}

// A desk only has a read-only feed. Neither a saved paper run nor a replay
// can construct a wallet session or submit an exchange action.
@MainActor
final class PerpDesk: ObservableObject {
    let mode: PerpMode
    let feed: PerpFeed
    let files: PerpStorage
    let fixture: Bool
    private var saved: Data?
    private var visit = UUID()
    private var request = UUID()
    @Published private(set) var prices: PerpSnapshot?
    @Published private(set) var error: String?
    @Published private(set) var storageError: String?
    @Published private(set) var book = VirtualBook()
    @Published private(set) var pilot: PilotRun?
    @Published private(set) var filling: PerpQuote?
    @Published var review: PerpQuote?
    @Published var pilotError: String?

    static func open(_ mode: PerpMode) -> PerpDesk {
        #if DEBUG && targetEnvironment(simulator)
        if let id = ProcessInfo.processInfo.environment["SWAPPER_PERP_FIXTURE"].flatMap(UUID.init(uuidString:)) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
            return PerpDesk(mode: mode, files: PerpFiles(directory: root), feed: PerpDemoFeed(), fixture: true)
        }
        #endif
        return PerpDesk(mode: mode, files: PerpFiles(), feed: Hyperliquid())
    }

    init(mode: PerpMode, files: PerpStorage, feed: PerpFeed, fixture: Bool = false) {
        self.mode = mode
        self.files = files
        self.feed = feed
        self.fixture = fixture
        guard !mode.wallet else { return }
        do {
            saved = try files.read(mode == .paper ? VirtualBook.key : PilotRun.key)
            guard let saved else { return }
            if mode == .paper {
                let value = try JSONDecoder().decode(VirtualBook.self, from: saved)
                guard value.valid else { throw perpStorageError }
                book = value
            } else if let value = try JSONDecoder().decode(PilotRun?.self, from: saved) {
                guard value.valid else { throw perpStorageError }
                pilot = value.checkpoint
            }
        } catch { storageError = perpStorageError.message }
    }

    private func save<T: Encodable>(_ next: T, key: String) -> Bool {
        guard storageError == nil, !mode.wallet else { return false }
        do {
            let data = try JSONEncoder().encode(next)
            try files.write(key, previous: saved, data: data)
            saved = data
            return true
        } catch {
            pilot = pilot?.checkpoint
            storageError = perpStorageError.message
            return false
        }
    }

    private func commit(_ value: VirtualBook) {
        guard mode == .paper, value != book else { return }
        guard value.valid else { storageError = perpStorageError.message; return }
        if save(value, key: VirtualBook.key) { book = value }
    }

    private func commit(_ value: PilotRun?) {
        guard mode == .autopilot, value != pilot else { return }
        guard value?.valid != false else {
            pilot = pilot?.checkpoint
            storageError = perpStorageError.message
            return
        }
        if save(value?.checkpoint, key: PilotRun.key) { pilot = value }
    }

    func leave() {
        visit = UUID()
        request = UUID()
        prices = nil
        review = nil
        filling = nil
        pilot = pilot?.checkpoint
    }

    func pauseForGap() {
        guard var run = pilot, run.status == .watching else { return }
        run.pause(perpNow(), "Prices interrupted. Resume on a fresh book; no signals replayed.")
        commit(run)
    }

    func watch(_ coin: String) async {
        let token = UUID()
        request = token
        if prices?.row.coin != coin { prices = nil; error = nil }
        while request == token && !Task.isCancelled {
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            do {
                let next = try await feed.snapshot(mode.network, coin: coin)
                guard request == token, !Task.isCancelled else { return }
                if filling == nil, next.row.checked >= (prices?.row.checked ?? 0) {
                    prices = next
                    error = nil
                    if mode == .paper, review == nil, !book.positions.isEmpty {
                        var updated = book
                        updated.settle(next.markets, now: perpNow())
                        commit(updated)
                    } else if var run = pilot, run.status == .watching {
                        run.advance(next, now: perpNow())
                        commit(run)
                    }
                }
            } catch {
                guard request == token, !Task.isCancelled else { return }
                prices = nil
                self.error = perpMessage(error)
                pauseForGap()
            }
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
        }
    }

    func reset() {
        guard filling == nil, review == nil else { return }
        commit(VirtualBook())
    }

    func confirm(_ quote: PerpQuote) {
        guard review?.id == quote.id, mode == .paper, storageError == nil, filling == nil else { return }
        review = nil
        let now = perpNow()
        guard let prices, prices.row.coin == quote.row.coin, prices.fresh(now), now < quote.expires else { return }
        filling = quote
    }

    func fill() async {
        guard let q = filling else { return }
        let token = visit
        var updated = book
        do {
            try await Task.sleep(for: .milliseconds(500))
            let fresh = try await feed.snapshot(.mainnet, coin: q.row.coin)
            guard !Task.isCancelled, token == visit, filling?.id == q.id else { return }
            let time = perpNow()
            prices = fresh
            error = nil
            updated.settle(fresh.markets, now: time)
            guard fresh.depth.time > q.time else { throw PerpError("No newer book. Review again.") }
            try updated.fill(q.reprice(fresh, now: time), now: time)
        } catch {
            guard !Task.isCancelled, token == visit, filling?.id == q.id else { return }
            updated.note(perpNow(), "Paper order skipped. \(perpMessage(error))")
        }
        commit(updated)
        filling = nil
    }

    func apply(_ command: PilotCommand, plan: PilotPlan) {
        guard mode == .autopilot, storageError == nil else { return }
        let time = perpNow()
        pilotError = nil
        do {
            if command == .clear {
                guard pilot?.status != .watching else { throw PerpError("Pause the run first.") }
                commit(nil)
                return
            }
            if command == .pause, var run = pilot {
                run.pause(time)
                commit(run)
                return
            }
            guard let prices, prices.row.coin == plan.coin, prices.fresh(time) else { throw PerpError("Wait for a fresh book.") }
            if command == .start, pilot == nil {
                commit(try PilotRun.start(plan, snapshot: prices, now: time))
            } else if var run = pilot, run.plan == plan {
                if command == .resume { try run.resume(prices, now: time) }
                else if command == .stop { try run.stop(prices, now: time) }
                commit(run)
            }
        } catch { pilotError = perpMessage(error) }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct PerpDemoFeed: PerpFeed {
    func info(_ net: PerpNet, _ query: PerpJSON) async throws -> Data {
        guard query["user"] == nil else { throw PerpError() }
        let now = perpNow(), coins = ["BTC", "ETH", "SOL"], prices = [50_000, 2500, 100]
        let reply: Any
        switch try query.string("type") {
        case "metaAndAssetCtxs":
            let assets: [PerpJSON] = coins.enumerated().map { index, coin in
                ["name": coin, "szDecimals": [5, 4, 2][index], "maxLeverage": 20, "marginTableId": 20]
            }
            let contexts: [PerpJSON] = prices.map { price in
                ["markPx": "\(price)", "midPx": "\(price)", "prevDayPx": "\(price * 98 / 100)",
                 "oraclePx": "\(price)", "funding": "0.00001", "openInterest": "200", "dayNtlVlm": "2600000"]
            }
            reply = [["collateralToken": 0, "universe": assets] as PerpJSON, contexts] as [Any]
        case "l2Book":
            let coin = try query.string("coin")
            guard let index = coins.firstIndex(of: coin) else { throw PerpError() }
            let price = prices[index]
            let levels = [-1, 1].map { side in
                (1...5).map { n in ["px": price == 100 ? (side < 0 ? "99.9\(10 - n)" : "100.0\(n)") : "\(price + side * n)", "sz": "\(n + 5)"] }
            }
            reply = ["coin": coin, "time": now, "levels": levels] as PerpJSON
        case "candleSnapshot":
            let req = try query.object("req"), coin = try req.string("coin")
            guard let index = coins.firstIndex(of: coin), let span = try PerpInterval(rawValue: req.string("interval")) else { throw PerpError() }
            let end = try req.integer("endTime"), start = try req.integer("startTime")
            func price(_ n: Int) -> Int {
                let cycle = [99, 98, 97, 99, 94, 92, 95, 94, 98, 100, 101, 100]
                return prices[index] * cycle[n % cycle.count] / 100
            }
            reply = (0...((end - start) / span.step)).map { n -> PerpJSON in
                let a = price(n), b = price(n + 1)
                return ["s": coin, "i": span.rawValue, "t": start + n * span.step, "o": "\(a)", "c": "\(b)",
                        "l": "\(min(a, b) - 1)", "h": "\(max(a, b) + 1)", "v": "2"]
            }
        default: throw PerpError()
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
}
#endif
