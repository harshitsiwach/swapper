import BigInt
import Foundation
import SwiftUI
import UserNotifications

// Only explicit, registered markets. A ticker alone is not a reliable currency
// identifier (for example MNT also denotes the Mongolian tugrik).
extension Asset {
    var marketSymbol: String? {
        guard !custom, AssetRegistry.asset(id: id) == self else { return nil }
        switch ticker {
        case "BTC", "ETH", "SOL", "USDC", "USDT", "PYUSD", "BNB", "POL", "XPL", "HYPE", "JitoSOL":
            return ticker.uppercased()
        default: return nil
        }
    }
}

struct MarketPair: Hashable, Codable, Identifiable {
    let fromId: String
    let toId: String?
    var id: String { "\(fromId)/\(toId ?? "USD")" }
    var base: Asset? { AssetRegistry.asset(id: fromId) }
    var counter: Asset? { toId.flatMap { AssetRegistry.asset(id: $0) } }
    var label: String { "\(base?.ticker ?? fromId) / \(counter?.ticker ?? "USD")" }
    var supported: Bool {
        guard let symbol = base?.marketSymbol else { return false }
        return toId == nil || (counter?.marketSymbol.map { $0 != symbol } ?? false)
    }

    static let featured = ["bitcoin.btc", "ethereum.eth", "solana.sol"].map { MarketPair(fromId: $0, toId: nil) }

    // A watch represents one USD market. Swap favorites remain network-specific.
    static let usdMarkets: [Asset] = {
        var seen = Set<String>()
        return (featured.compactMap(\.base) + AssetRegistry.all).filter { asset in
            guard let symbol = asset.marketSymbol else { return false }
            return seen.insert(symbol).inserted
        }
    }()
}

// Coinbase returns units per dollar. Keep the cross rate as a fraction: rounding
// for display must not change whether an alert fires.
struct MarketRate {
    let numerator: BigUInt
    let denominator: BigUInt

    func value(units: BigUInt = 1, decimals: Int = 0, places: Int) -> BigUInt {
        let divisor = denominator * BigUInt(10).power(decimals)
        return (units * numerator * BigUInt(10).power(places) + divisor / 2) / divisor
    }

    var display: String {
        let places = numerator >= denominator * 10 ? 2 : 8
        let amount = value(places: places)
        return amount == 0 ? "<0.00000001" : Amounts.formatted(Amounts.fromUnits(String(amount), decimals: places), maxFrac: places)
    }

    static func dollars(micros: BigUInt) -> String {
        dollars(cents: (micros + 5_000) / 10_000, positive: micros > 0)
    }

    static func dollars(cents: BigUInt, positive: Bool) -> String {
        if positive && cents == 0 { return "<$0.01" }
        let fraction = String(cents % 100)
        return "$" + Amounts.formatted(String(cents / 100)) + "." + (fraction.count == 1 ? "0" : "") + fraction
    }
}

struct MarketSnapshot {
    let rates: [String: String]
    let checkedAt: Date

    static func scaled(_ raw: String) -> BigUInt? {
        guard let text = Amounts.canonical(raw),
              let units = try? Amounts.baseUnitsString(text, decimals: 18) else { return nil }
        return BigUInt(units)
    }

    func rate(_ pair: MarketPair) -> MarketRate? {
        guard pair.supported, let base = pair.base?.marketSymbol,
              let denominator = rates[base].flatMap(Self.scaled),
              let numerator = rates[pair.counter?.marketSymbol ?? "USD"].flatMap(Self.scaled) else { return nil }
        return MarketRate(numerator: numerator, denominator: denominator)
    }

    // Reference prices never feed back into the amount or the executable quote.
    func dollarEstimate(_ asset: Asset, amount: String, now: Date = Date()) -> String? {
        guard (0...90).contains(now.timeIntervalSince(checkedAt)), asset.marketSymbol != nil,
              let rate = rate(MarketPair(fromId: asset.id, toId: nil)),
              let text = Amounts.canonical(amount), let units = BigUInt(text.filter(\.isNumber)) else { return nil }
        let places = text.split(separator: ".").dropFirst().first?.count ?? 0
        let cents = rate.value(units: units, decimals: places, places: 2)
        return MarketRate.dollars(cents: cents, positive: true)
    }

    static func fetch() async throws -> MarketSnapshot {
        let rates = try await ReferencePrices.fetch()
        return MarketSnapshot(rates: rates, checkedAt: Date())
    }
}

struct SwapDollarEstimate: View {
    let asset: Asset
    let amount: String?
    @EnvironmentObject private var market: MarketStore
    @AppStorage(Preferences.showUSD) private var enabled = true

    var body: some View {
        if enabled, asset.marketSymbol != nil {
            TimelineView(.periodic(from: .now, by: 15)) { clock in
                let usd = amount.flatMap { market.snapshot?.dollarEstimate(asset, amount: $0, now: clock.date) }
                Group {
                    if let usd, !market.failed {
                        Text("\(usd) USD est.").accessibilityLabel("Coinbase reference: \(usd) USD")
                    } else if amount == nil {
                        Text("USD estimate").hidden()
                    } else if market.loading || market.snapshot == nil && !market.failed {
                        Text("USD estimate").redacted(reason: .placeholder).accessibilityLabel("Loading USD estimate")
                    } else {
                        Text("USD unavailable")
                    }
                }
                .font(.system(.footnote, design: .rounded, weight: .bold))
                .foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
    }
}

@MainActor
final class MarketStore: ObservableObject {
    @Published private(set) var snapshot: MarketSnapshot?
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var alerts: [PriceAlert]
    @Published private(set) var lastHit: PriceAlert?
    @Published var openedAlertID: UUID?
    @Published var openedMarket: WidgetMarket?
    var serverManaged = Set<UUID>()
    private let defaults: UserDefaults
    private let key = "swapper.priceAlerts.v1"
    var hasActiveAlerts: Bool { alerts.contains { $0.triggeredAt == nil } }

    private static let watchKey = "swapper.watchlist.v1"
    @Published private(set) var watchlist: [Asset]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.watchKey)
        watchlist = saved.map { symbols in
            MarketPair.usdMarkets.filter { symbols.contains($0.marketSymbol ?? "") }
        } ?? MarketPair.featured.compactMap(\.base)
        alerts = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([PriceAlert].self, from: $0) } ?? []
    }

    func watches(_ asset: Asset) -> Bool {
        guard let symbol = asset.marketSymbol else { return false }
        return watchlist.contains { $0.marketSymbol == symbol }
    }

    func toggleWatch(_ asset: Asset) {
        guard let symbol = asset.marketSymbol else { return }
        var symbols = Set(watchlist.compactMap(\.marketSymbol))
        if !symbols.insert(symbol).inserted { symbols.remove(symbol) }
        watchlist = MarketPair.usdMarkets.filter { symbols.contains($0.marketSymbol ?? "") }
        defaults.set(watchlist.compactMap(\.marketSymbol), forKey: Self.watchKey)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(alerts) { defaults.set(data, forKey: key) }
    }

    func add(_ alert: PriceAlert) -> Bool {
        guard alert.pair.supported, MarketSnapshot.scaled(alert.target) != nil,
              !alerts.contains(where: { $0.pair == alert.pair && $0.target == alert.target &&
                  $0.direction == alert.direction && $0.triggeredAt == nil }) else { return false }
        alerts.insert(alert, at: 0)
        save()
        return true
    }

    func remove(_ alert: PriceAlert) {
        alerts.removeAll { $0.id == alert.id }
        save()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [alert.id.uuidString])
    }

    func removeAll() {
        watchlist = MarketPair.featured.compactMap(\.base)
        defaults.removeObject(forKey: Self.watchKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: alerts.map { $0.id.uuidString })
        alerts = []
        defaults.removeObject(forKey: key)
        lastHit = nil
        openedAlertID = nil
    }

    func acknowledge(_ id: UUID, at date: Date) {
        guard let index = alerts.firstIndex(where: { $0.id == id && $0.triggeredAt == nil }) else { return }
        alerts[index].triggeredAt = date
        save()
        lastHit = alerts[index]
    }

    func check(_ prices: MarketSnapshot, background: Bool = false) -> [PriceAlert] {
        var hits: [PriceAlert] = []
        for i in alerts.indices where (!background || !serverManaged.contains(alerts[i].id)) && alerts[i].matches(prices) {
            alerts[i].triggeredAt = prices.checkedAt
            hits.append(alerts[i])
        }
        if !hits.isEmpty {
            save()
            lastHit = hits.first
        }
        return hits
    }

    func refresh(force: Bool = false, background: Bool = false) async {
        guard !loading else { return }
        if !force, let snapshot, Date().timeIntervalSince(snapshot.checkedAt) < 45 { return }
        loading = true
        defer { loading = false }
        let started = Date()
        do {
            let prices = try await MarketSnapshot.fetch()
            try Task.checkCancellation()
            snapshot = prices
            failed = false
            // Don't evaluate an alert against a request already underway when it was created.
            // Still show in-app hits during an outage. Only one delivery path
            // should schedule the system banner for a registered target.
            let hits = check(MarketSnapshot(rates: prices.rates, checkedAt: started), background: background).filter {
                !serverManaged.contains($0.id)
            }
            if !hits.isEmpty {
                let center = UNUserNotificationCenter.current()
                let authorization = await center.notificationSettings().authorizationStatus
                guard authorization == .authorized || authorization == .provisional else { return }
                for hit in hits where alerts.contains(where: { $0.id == hit.id }) {
                    let content = UNMutableNotificationContent()
                    content.title = "Price target reached"
                    content.body = hit.summary + ". Open Swapper to check a fresh quote."
                    content.sound = .default
                    content.categoryIdentifier = "PRICE_ALERT"
                    try? await center.add(UNNotificationRequest(identifier: hit.id.uuidString, content: content, trigger: nil))
                }
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct PriceAlert: Codable, Identifiable {
    enum Direction: String, Codable, CaseIterable {
        case above = "At or above", below = "At or below"
    }
    let id: UUID
    let pair: MarketPair
    let direction: Direction
    let target: String
    var createdAt = Date()
    var triggeredAt: Date?
    var summary: String { "\(pair.label) \(direction.rawValue.lowercased()) \(target)" }

    func matches(_ prices: MarketSnapshot) -> Bool {
        guard triggeredAt == nil, prices.checkedAt >= createdAt, let rate = prices.rate(pair) else { return false }
        return meetsTarget(rate)
    }

    func meetsTarget(_ rate: MarketRate) -> Bool {
        guard let limit = MarketSnapshot.scaled(target) else { return false }
        let current = rate.numerator * BigUInt(10).power(18)
        let threshold = limit * rate.denominator
        return direction == .above ? current >= threshold : current <= threshold
    }
}
