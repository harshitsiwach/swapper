import Combine
import Foundation

// A shared code describes a replay, never a wallet, program, URL or trade instruction.
struct PracticeStrategy: Equatable, Identifiable {
    static let examples = [
        "SWAPPY1:BTC:1M:500:SPLIT",
        "SWAPPY1:ETH:1M:500:TREND:5:20:50",
        "SWAPPY1:SOL:1W:100:DIP:5"
    ].compactMap { PracticeStrategy(code: $0) }

    let query: LabQuery
    let code: String
    var id: String { code }
    var summary: String {
        "\(query.asset.ticker) / $\(query.dollars) / 1 \(query.period.query)"
    }

    init?(_ query: LabQuery) {
        guard !query.paper, PulseQuery.supported.contains(query.asset),
              LabQuery.sizes.contains(query.dollars), LabQuery.periods.contains(query.period) else { return nil }
        let rule: String
        switch query.rule {
        case .split: rule = "SPLIT"
        case .trend(let trend):
            guard trend.valid else { return nil }
            rule = "TREND:\(trend.fast):\(trend.slow):\(trend.allocation)"
        case .dip(let drop):
            guard StrategyRule.drops.contains(drop) else { return nil }
            rule = "DIP:\(drop)"
        }
        self.query = query
        code = "SWAPPY1:\(query.asset.ticker):\(query.period.rawValue):\(query.dollars):\(rule)"
    }

    init?(code raw: String) {
        guard raw.utf8.count <= 80, raw.allSatisfy(\.isASCII) else { return nil }
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let fields = code.components(separatedBy: ":")
        guard fields.count >= 5, fields[0] == "SWAPPY1", let asset = PulseQuery.asset(fields[1]),
              let period = HistoryPeriod(rawValue: fields[2]), let dollars = Int(fields[3]) else { return nil }
        let rule: StrategyRule
        switch (fields[4], fields.count) {
        case ("SPLIT", 5): rule = .split
        case ("TREND", 8):
            guard let fast = Int(fields[5]), let slow = Int(fields[6]), let share = Int(fields[7]) else { return nil }
            rule = .trend(TrendRule(fast: fast, slow: slow, allocation: share))
        case ("DIP", 6):
            guard let drop = Int(fields[5]) else { return nil }
            rule = .dip(drop)
        default: return nil
        }
        self.init(LabQuery(asset: asset, dollars: dollars, period: period, rule: rule))
        guard self.code == code else { return nil }
    }
}

@MainActor
final class StrategyLibrary: ObservableObject {
    static let key: String = {
        #if DEBUG && targetEnvironment(simulator)
        if let id = ProcessInfo.processInfo.environment["SWAPPER_COPY_FIXTURE"].flatMap(UUID.init(uuidString:)) {
            return "swappy.strategies.test.\(id.uuidString)"
        }
        #endif
        return "swappy.strategies.v1"
    }()
    static let limit = 12
    @Published private(set) var tracks: [StrategyTrack]?
    var copies: [PracticeStrategy]? { tracks?.compactMap(\.plan) }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tracks = Self.read(defaults)
    }

    private static func read(_ defaults: UserDefaults) -> [StrategyTrack]? {
        guard let stored = defaults.object(forKey: key) else { return [] }
        let items: [StrategyTrack]
        if let codes = stored as? [String], codes.count <= limit {
            items = codes.map { StrategyTrack(code: $0, since: nil) }
        } else if let data = stored as? Data, data.count <= 1_000_000,
                  let saved = try? JSONDecoder().decode([StrategyTrack].self, from: data) {
            items = saved
        } else { return nil }
        guard items.count <= limit, items.allSatisfy(\.valid), Set(items.map(\.code)).count == items.count else { return nil }
        return items
    }

    func save(_ item: PracticeStrategy, replacing original: PracticeStrategy? = nil, now: Date = Date()) -> Bool {
        guard let tracks, let copies, !copies.contains(item), original.map(copies.contains) ?? true else { return false }
        return write([StrategyTrack(code: item.code, since: now)] + tracks.filter { $0.code != original?.code })
    }

    func begin(_ code: String) -> Bool {
        guard var items = tracks, let index = items.firstIndex(where: { $0.code == code && $0.since == nil }) else { return false }
        items[index] = StrategyTrack(code: code, since: Date())
        return write(items)
    }

    func remove(_ item: PracticeStrategy) -> Bool {
        guard let tracks, copies?.contains(item) == true else { return false }
        return write(tracks.filter { $0.code != item.code })
    }

    private func write(_ items: [StrategyTrack]) -> Bool {
        guard items.count <= Self.limit, items.allSatisfy(\.valid), let tracks, tracks == Self.read(defaults),
              let data = try? JSONEncoder().encode(items), data.count <= 1_000_000 else { return false }
        defaults.set(data, forKey: Self.key)
        self.tracks = Self.read(defaults)
        return self.tracks == items
    }

    // Fetch once per market/window and reuse the public rate sheet. Edits
    // during an outstanding request must not revive a removed or replaced copy.
    func refresh(only code: String? = nil) async -> String? {
        guard let original = tracks else { return "Couldn't read copies. Reopen the library." }
        let requested = original.filter { $0.since != nil && (code == nil || $0.code == code) }
        guard !requested.isEmpty else { return nil }
        let started = Date()
        async let rates = try? MarketSnapshot.fetch()
        var history: [String: [ValuePoint]] = [:]
        await withTaskGroup(of: (String, [ValuePoint]?).self) { group in
            for item in requested {
                guard let query = item.plan?.query, let since = item.since,
                      started.timeIntervalSince(item.samples.last?.date ?? since) >= StrategyTrack.spacing(query.period) else { continue }
                group.addTask {
                    let points = try? await PriceHistory.shared.series(for: query.asset, period: query.period)
                    return (item.code, points)
                }
            }
            for await (key, points) in group { history[key] = points ?? [] }
        }
        let snapshot = await rates
        guard !Task.isCancelled, original == tracks else { return nil }
        let now = Date()
        var partial = false
        let updated = original.map { item -> StrategyTrack in
            guard let q = item.plan?.query, let since = item.since, code == nil || code == item.code else { return item }
            let spot = snapshot?.reference(for: q.asset, now: now)
            if history[item.code]?.isEmpty == true || (now < since.addingTimeInterval(q.period.duration) && spot == nil) {
                partial = true
            }
            return item.updated(history: history[item.code] ?? [], spot: spot, now: now)
        }
        if updated != original && !write(updated) { return "Local copies changed or storage is full. Reopen the library." }
        return partial ? "Some prices are unavailable. Showing the last saved checks. Refresh to retry." : nil
    }
}
