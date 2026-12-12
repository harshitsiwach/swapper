import Foundation

// MARK: - Levels & achievements (mirrors the web game layer; persisted locally)

enum GameLogic {
    static let quoteXP = 5
    static let orderCreatedXP = 20
    static let deliveredBaseXP = 100
    static let crossChainXP = 50
    static let perHopXP = 10

    static let levels: [(xp: Int, name: String)] = [
        (0, "Swap Cadet"),
        (100, "Button Masher"),
        (300, "Route Runner"),
        (700, "Chain Hopper"),
        (1500, "Liquidity Legend"),
        (3000, "Multichain Menace"),
        (6000, "Swap God"),
    ]

    struct LevelInfo {
        let index: Int
        let level: Int
        let name: String
        let xp: Int
        let nextMin: Int?
        let nextName: String?
        let progress: Double
        let intoLevel: Int
    }

    static func level(forXP xp: Int) -> LevelInfo {
        let safe = max(0, xp)
        var idx = 0
        for (i, l) in levels.enumerated() where safe >= l.xp {
            idx = i
        }
        let current = levels[idx]
        let next = idx + 1 < levels.count ? levels[idx + 1] : nil
        let span = next != nil ? next!.xp - current.xp : 0
        let into = safe - current.xp
        return LevelInfo(
            index: idx,
            level: idx + 1,
            name: current.name,
            xp: safe,
            nextMin: next?.xp,
            nextName: next?.name,
            progress: next != nil && span > 0 ? min(1.0, Double(into) / Double(span)) : 1.0,
            intoLevel: into
        )
    }

    struct AchievementDef: Identifiable {
        let id: String
        let name: String
        let desc: String
    }

    static let achievements: [AchievementDef] = [
        AchievementDef(id: "first-swap", name: "First Swap", desc: "Complete your first swap"),
        AchievementDef(id: "five-swaps", name: "Getting Warm", desc: "Complete 5 swaps"),
        AchievementDef(id: "fifty-swaps", name: "Swap Machine", desc: "Complete 50 swaps"),
        AchievementDef(id: "cross-chain", name: "Border Crosser", desc: "Complete a cross-chain swap"),
        AchievementDef(id: "bitcoin", name: "Block Pioneer", desc: "Swap with Bitcoin on either side"),
        AchievementDef(id: "solana", name: "Soluna", desc: "Swap with Solana on either side"),
        AchievementDef(id: "hyperliquid", name: "Hyper Hosier", desc: "Swap with Hyperliquid on either side"),
        AchievementDef(id: "vault", name: "Vault Diver", desc: "Swap into or out of a vault share"),
        AchievementDef(id: "stock", name: "Stonks Rider", desc: "Trade a tokenized stock"),
        AchievementDef(id: "multi-hop", name: "Route Architect", desc: "Take a 3+ hop route"),
        AchievementDef(id: "level-5", name: "High Roller", desc: "Reach level 5"),
    ]

    struct Stats {
        var deliveredCount = 0
        var crossChainCount = 0
        var maxHops = 0
        var chainsUsed: Set<String> = []
        var kindsUsed: Set<String> = []
        var xp = 0
    }

    static func stats(orders: [LocalOrder], xp: Int) -> Stats {
        var s = Stats(xp: xp)
        for o in orders where o.status == "delivered" {
            s.deliveredCount += 1
            let fc = o.fromId.split(separator: ".").first.map { String($0) }?.lowercased()
            let tc = o.toId.split(separator: ".").first.map { String($0) }?.lowercased()
            if let fc { s.chainsUsed.insert(fc) }
            if let tc { s.chainsUsed.insert(tc) }
            if let fc, let tc, fc != tc { s.crossChainCount += 1 }
            if let k = o.fromKind { s.kindsUsed.insert(k) }
            if let k = o.toKind { s.kindsUsed.insert(k) }
            s.maxHops = max(s.maxHops, o.hopCount)
        }
        return s
    }

    static func unlocked(_ a: AchievementDef, stats s: Stats) -> Bool {
        switch a.id {
        case "first-swap": return s.deliveredCount >= 1
        case "five-swaps": return s.deliveredCount >= 5
        case "fifty-swaps": return s.deliveredCount >= 50
        case "cross-chain": return s.crossChainCount >= 1
        case "bitcoin": return s.chainsUsed.contains("bitcoin")
        case "solana": return s.chainsUsed.contains("solana")
        case "hyperliquid": return s.chainsUsed.contains("hyperliquid")
        case "vault": return s.kindsUsed.contains("vault")
        case "stock": return s.kindsUsed.contains("stock")
        case "multi-hop": return s.maxHops >= 3
        case "level-5": return level(forXP: s.xp).level >= 5
        default: return false
        }
    }

    static func deliveredXP(fromId: String, toId: String, hopCount: Int) -> Int {
        let fc = fromId.split(separator: ".").first.map { String($0) }?.lowercased()
        let tc = toId.split(separator: ".").first.map { String($0) }?.lowercased()
        var xp = deliveredBaseXP + max(1, hopCount) * perHopXP
        if let fc, let tc, fc != tc { xp += crossChainXP }
        return xp
    }
}

// MARK: - Persistent store (UserDefaults JSON; local-only by design)

private struct PersistedGame: Codable {
    var xp: Int = 0
    var awardedQuoteIds: [String] = []
    var awardedOrderIds: [String] = []
    var unlocked: [String: Date] = [:]
}

@MainActor
final class GameStore: ObservableObject {
    @Published private(set) var orders: [LocalOrder] = []
    @Published private(set) var xp: Int = 0
    @Published private(set) var customAssets: [Asset] = []

    // NOTE: no didSet persistence here — saveGame() must never assign back
    // into `game` (that recursed infinitely in an earlier draft manually).
    // Every mutation below sets game.xp = xp explicitly, then calls saveGame().
    private var game = PersistedGame()

    private static let ordersKey = "swapper.orders.v1"
    private static let gameKey = "swapper.game.v1"
    private static let customKey = "swapper.customAssets.v1"

    init() {
        load()
    }

    var allAssets: [Asset] { AssetRegistry.all + customAssets }

    func asset(id: String) -> Asset? {
        AssetRegistry.asset(id: id, in: allAssets) ?? AssetRegistry.pseudoAsset(id: id)
    }

    var stats: GameLogic.Stats { GameLogic.stats(orders: orders, xp: xp) }

    var activeOrder: LocalOrder? { orders.first { !$0.isTerminal } }

    // MARK: persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = UserDefaults.standard.data(forKey: Self.ordersKey),
           let decoded = try? decoder.decode([LocalOrder].self, from: data) {
            orders = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.gameKey),
           let decoded = try? decoder.decode(PersistedGame.self, from: data) {
            game = decoded
            xp = decoded.xp
        }
        if let data = UserDefaults.standard.data(forKey: Self.customKey),
           let decoded = try? decoder.decode([Asset].self, from: data) {
            customAssets = decoded
        }
    }

    private func saveOrders() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(orders) {
            UserDefaults.standard.set(data, forKey: Self.ordersKey)
        }
    }

    private func saveGame() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(game) {
            UserDefaults.standard.set(data, forKey: Self.gameKey)
        }
    }

    private func saveCustomAssets() {
        if let data = try? JSONEncoder().encode(customAssets) {
            UserDefaults.standard.set(data, forKey: Self.customKey)
        }
    }

    // MARK: mutations

    func addOrder(_ order: LocalOrder) {
        orders.insert(order, at: 0)
        orders = Array(orders.prefix(50))
        saveOrders()
    }

    func updateOrder(localId: String, mutate: (inout LocalOrder) -> Void) {
        guard let idx = orders.firstIndex(where: { $0.localId == localId }) else { return }
        var copy = orders[idx]
        mutate(&copy)
        orders[idx] = copy
        saveOrders()
    }

    func order(localId: String) -> LocalOrder? {
        orders.first { $0.localId == localId }
    }

    func addCustomAsset(_ asset: Asset) {
        customAssets.removeAll { $0.id.lowercased() == asset.id.lowercased() }
        customAssets.append(asset)
        saveCustomAssets()
    }

    func resetAll() {
        orders = []
        customAssets = []
        xp = 0
        game = PersistedGame()
        UserDefaults.standard.removeObject(forKey: Self.ordersKey)
        UserDefaults.standard.removeObject(forKey: Self.gameKey)
        UserDefaults.standard.removeObject(forKey: Self.customKey)
        saveOrders()
        saveGame()
        saveCustomAssets()
    }

    func awardQuote(id: String) {
        guard !game.awardedQuoteIds.contains(id) else { return }
        game.awardedQuoteIds.append(id)
        xp += GameLogic.quoteXP
        game.xp = xp
        saveGame()
    }

    func awardOrderCreated(orderId: String) {
        let key = "created:\(orderId)"
        guard !game.awardedOrderIds.contains(key) else { return }
        game.awardedOrderIds.append(key)
        xp += GameLogic.orderCreatedXP
        game.xp = xp
        saveGame()
    }

    /// Awards delivered XP once; returns XP granted (0 if already awarded).
    func awardDelivered(orderId: String, fromId: String, toId: String, hopCount: Int) -> Int {
        let key = "delivered:\(orderId)"
        guard !game.awardedOrderIds.contains(key) else { return 0 }
        game.awardedOrderIds.append(key)
        let granted = GameLogic.deliveredXP(fromId: fromId, toId: toId, hopCount: hopCount)
        xp += granted
        game.xp = xp
        saveGame()
        return granted
    }

    /// Marks newly-unlocked achievements; returns the newly unlocked defs.
    func refreshAchievements() -> [GameLogic.AchievementDef] {
        let s = stats
        var fresh: [GameLogic.AchievementDef] = []
        for a in GameLogic.achievements where GameLogic.unlocked(a, stats: s) && game.unlocked[a.id] == nil {
            game.unlocked[a.id] = Date()
            fresh.append(a)
        }
        if !fresh.isEmpty { saveGame() }
        return fresh
    }
}
