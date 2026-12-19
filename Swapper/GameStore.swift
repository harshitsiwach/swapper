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

struct SwapPair: Codable, Hashable {
    let fromId: String
    let toId: String
}

struct SavedAddress: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let chain: String
    let address: String

    var comparisonKey: String {
        switch AssetRegistry.chain(id: chain).type {
        case .evm, .hyperliquid: return address.lowercased()
        case .bitcoin where address.lowercased().hasPrefix("bc1"): return address.lowercased()
        default: return address
        }
    }

    var isValid: Bool {
        !name.isEmpty && name.count <= 40 && !name.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
        }) && AddressValidator.isValid(chainId: chain, address: address)
    }
}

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
    @Published private(set) var savedPairs: [SwapPair] = []
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var contacts: [SavedAddress] = []

    // NOTE: no didSet persistence here — saveGame() must never assign back
    // into `game` (that recursed infinitely in an earlier draft manually).
    // Every mutation below sets game.xp = xp explicitly, then calls saveGame().
    private var game = PersistedGame()

    private static let ordersKey = "swapper.orders.v1"
    private static let gameKey = "swapper.game.v1"
    private static let customKey = "swapper.customAssets.v1"
    private static let pairsKey = "swapper.pairs.v1"
    private static let favoritesKey = "swapper.favoriteAssets.v1"
    private static let contactsKey = "swapper.contacts.v1"

    private let defaults: UserDefaults
    private let ordersURL: URL?
    private(set) var ordersReadable = true

    convenience init() {
        self.init(defaults: .standard, ordersURL: URL.applicationSupportDirectory.appending(path: "orders.json"))
    }

    init(defaults: UserDefaults, ordersURL: URL? = nil) {
        self.defaults = defaults
        self.ordersURL = ordersURL
        load()
    }

    var allAssets: [Asset] { AssetRegistry.all + customAssets }

    func asset(id: String) -> Asset? {
        AssetRegistry.asset(id: id) ?? AssetRegistry.asset(id: id, in: customAssets) ?? AssetRegistry.pseudoAsset(id: id)
    }

    func togglePair(_ pair: SwapPair) {
        if let index = savedPairs.firstIndex(of: pair) {
            savedPairs.remove(at: index)
        } else {
            guard !AssetRegistry.sameID(pair.fromId, pair.toId) else { return }
            savedPairs.insert(pair, at: 0)
        }
        if let data = try? JSONEncoder().encode(savedPairs) {
            defaults.set(data, forKey: Self.pairsKey)
        }
    }

    func toggleFavorite(_ asset: Asset) {
        guard allAssets.contains(asset) else { return }
        if !favorites.insert(asset.id).inserted { favorites.remove(asset.id) }
        defaults.set(favorites.sorted(), forKey: Self.favoritesKey)
    }

    func contacts(on chain: String?) -> [SavedAddress] {
        contacts.filter { chain == nil || $0.chain == chain }
    }

    func contactError(_ entry: SavedAddress) -> String? {
        guard entry.isValid else { return "Check the name, network and address." }
        for other in contacts where other.chain == entry.chain && other.id != entry.id {
            if other.comparisonKey == entry.comparisonKey { return "Already saved as \(other.name) on this network." }
            if other.name.localizedCaseInsensitiveCompare(entry.name) == .orderedSame { return "Choose a different name for this network." }
        }
        return nil
    }

    @discardableResult
    func saveContact(_ entry: SavedAddress) -> Bool {
        guard contactError(entry) == nil else { return false }
        let updated = (contacts.filter { $0.id != entry.id } + [entry])
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(data, forKey: Self.contactsKey)
        contacts = updated
        return true
    }

    func removeContact(_ id: UUID) {
        contacts.removeAll { $0.id == id }
        defaults.set(try? JSONEncoder().encode(contacts), forKey: Self.contactsKey)
    }

    var stats: GameLogic.Stats { GameLogic.stats(orders: orders.filter { $0.trackingOnly != true }, xp: xp) }

    var activeOrder: LocalOrder? { orders.first { !$0.isTerminal } }

    // MARK: persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let data: Data?
            if let ordersURL, FileManager.default.fileExists(atPath: ordersURL.path) {
                data = try Data(contentsOf: ordersURL)
            } else if let legacy = defaults.object(forKey: Self.ordersKey) {
                guard let bytes = legacy as? Data else { throw WalletError.storage }
                data = bytes
            } else {
                data = nil
            }
            if let data {
                let saved = try decoder.decode([LocalOrder].self, from: data)
                let quotes = saved.compactMap { $0.quoteId?.lowercased() }
                guard Set(saved.map(\.localId)).count == saved.count,
                      Set(saved.map { $0.orderId.lowercased() }).count == saved.count,
                      Set(quotes).count == quotes.count else { throw WalletError.storage }
                orders = saved
            }
        } catch {
            // Never overwrite an unreadable ledger with an empty history.
            ordersReadable = false
        }
        if let data = defaults.data(forKey: Self.gameKey),
           let decoded = try? decoder.decode(PersistedGame.self, from: data) {
            game = decoded
            xp = decoded.xp
        }
        if let data = defaults.data(forKey: Self.customKey),
           let decoded = try? decoder.decode([Asset].self, from: data) {
            customAssets = decoded
        }
        if let data = defaults.data(forKey: Self.pairsKey),
           let pairs = try? decoder.decode([SwapPair].self, from: data) {
            savedPairs = pairs
        }
        favorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? []).intersection(allAssets.map(\.id))
        if let data = defaults.data(forKey: Self.contactsKey),
           let saved = try? decoder.decode([SavedAddress].self, from: data) {
            contacts = saved.filter(\.isValid)
        }
    }

    // UserDefaults returns before its write reaches disk. Commit the entire
    // ledger atomically before publishing a change or opening another app.
    @discardableResult
    private func saveOrders(_ next: [LocalOrder]) -> Bool {
        guard ordersReadable else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(next)
            if let ordersURL {
                try FileManager.default.createDirectory(at: ordersURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: ordersURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                guard (try? Data(contentsOf: ordersURL)) == data else {
                    ordersReadable = false
                    return false
                }
                defaults.removeObject(forKey: Self.ordersKey)
            } else {
                defaults.set(data, forKey: Self.ordersKey)
                guard defaults.data(forKey: Self.ordersKey) == data else { return false }
            }
        } catch { return false }
        orders = next
        return true
    }

    private func saveGame() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(game) {
            defaults.set(data, forKey: Self.gameKey)
        }
    }

    private func saveCustomAssets() {
        if let data = try? JSONEncoder().encode(customAssets) {
            defaults.set(data, forKey: Self.customKey)
        }
    }

    // MARK: mutations

    @discardableResult
    func addOrder(_ order: LocalOrder) -> Bool {
        guard !orders.contains(where: {
            $0.localId == order.localId || $0.orderId.lowercased() == order.orderId.lowercased() ||
                (order.quoteId != nil && $0.quoteId?.lowercased() == order.quoteId?.lowercased())
        }) else { return false }
        var next = [order] + orders
        if next.count > 50, let index = next.lastIndex(where: \.isTerminal), index > 0 { next.remove(at: index) }
        return saveOrders(next)
    }

    func removeTracker(_ localId: String) {
        saveOrders(orders.filter { $0.localId != localId || $0.trackingOnly != true })
    }

    @discardableResult
    func updateOrder(localId: String, mutate: (inout LocalOrder) -> Void) -> Bool {
        guard let idx = orders.firstIndex(where: { $0.localId == localId }) else { return false }
        var next = orders
        mutate(&next[idx])
        return next[idx] == orders[idx] || saveOrders(next)
    }

    func reservePayment(_ reviewed: LocalOrder) throws -> LocalOrder {
        guard order(localId: reviewed.id) == reviewed, reviewed.acceptsDeposit() else { throw WalletError.invalid }
        guard updateOrder(localId: reviewed.id, mutate: { $0.walletPending = true }),
              let locked = order(localId: reviewed.id), locked.walletPending == true else { throw WalletError.storage }
        return locked
    }

    func order(localId: String) -> LocalOrder? {
        orders.first { $0.localId == localId }
    }

    func addCustomAsset(_ asset: Asset) {
        customAssets.removeAll { AssetRegistry.sameID($0.id, asset.id) }
        customAssets.append(asset)
        saveCustomAssets()
    }

    func resetAll() {
        guard activeOrder == nil, saveOrders([]) else { return }
        customAssets = []
        savedPairs = []
        favorites = []
        contacts = []
        defaults.removeObject(forKey: Self.contactsKey)
        defaults.removeObject(forKey: Self.favoritesKey)
        defaults.removeObject(forKey: Self.pairsKey)
        xp = 0
        game = PersistedGame()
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
