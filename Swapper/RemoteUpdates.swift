import ActivityKit
import Foundation
import Security
import SwiftUI
import UserNotifications

private extension Data {
    var tokenHex: String { map { String(format: "%02x", $0) }.joined() }
}

private final class NoPushRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct PushWatch: Encodable, Equatable {
    let id: UUID
    let base: String
    let counter: String
    let direction: String
    let target: String

    init?(_ alert: PriceAlert) {
        guard alert.triggeredAt == nil, alert.pair.supported, let symbol = alert.pair.base?.marketSymbol,
              MarketSnapshot.scaled(alert.target) != nil else { return nil }
        id = alert.id
        base = symbol
        counter = alert.pair.counter?.marketSymbol ?? "USD"
        direction = alert.direction == .above ? "above" : "below"
        target = alert.target
    }
}

struct PushActivity: Encodable, Equatable {
    let token: String
    let orderId: String
    let pending: Bool

    init?(_ order: LocalOrder, token: Data) {
        guard !order.isTerminal, UUID(uuidString: order.orderId) != nil else { return nil }
        self.token = token.tokenHex
        orderId = order.orderId
        pending = order.submittedTx != nil || order.depositTx != nil || order.walletPending == true
    }
}

private struct PushSnapshot<Item: Encodable>: Encodable {
    let token: String?
    let items: [Item]
}

private struct PushResponse: Decodable {
    struct Hit: Decodable { let id: UUID; let at: TimeInterval }
    let hits: [Hit]
}

@MainActor
final class RemoteUpdates: ObservableObject {
    @Published private(set) var pricesEnabled: Bool
    @Published private(set) var priceStatus: String?
    @Published private(set) var activityStatus: String?
    private let base: URL?
    private let market: MarketStore
    private let store: GameStore
    private let defaults = UserDefaults.standard
    private let enabledKey = "swapper.remote.prices"
    private let managedKey = "swapper.remote.managed"
    private let activitiesKey = "swapper.remote.activities"
    private var deviceToken: String?
    private var observing = [String: Task<Void, Never>]()
    private var pricesDirty = false
    private var activitiesDirty = false
    private var syncing = false
    var available: Bool { base != nil }

    init(market: MarketStore, store: GameStore) {
        self.market = market
        self.store = store
        let raw = Bundle.main.object(forInfoDictionaryKey: "PushServiceURL") as? String
        base = raw.flatMap(Self.endpoint)
        pricesEnabled = base != nil && defaults.bool(forKey: enabledKey)
        if pricesEnabled {
            market.serverManaged = Set((defaults.stringArray(forKey: managedKey) ?? []).compactMap(UUID.init(uuidString:)))
        }
    }

    static func endpoint(_ raw: String) -> URL? {
        guard let url = URL(string: raw), url.scheme == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    func resume() {
        guard available else { return }
        refresh(prices: false)
        Task {
            let permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if pricesEnabled && permission != .authorized && permission != .provisional {
                setPrices(false)
                return
            }
            if pricesEnabled && deviceToken == nil { UIApplication.shared.registerForRemoteNotifications() }
            refresh(activities: false)
        }
    }

    func setPrices(_ enabled: Bool) {
        guard available else { return }
        pricesEnabled = enabled
        defaults.set(enabled, forKey: enabledKey)
        if enabled {
            priceStatus = "Registering for updates..."
            resume()
        } else {
            market.serverManaged = []
            priceStatus = "Removing server alerts..."
            refresh(activities: false)
        }
    }

    func registered(_ data: Data?) {
        deviceToken = data?.tokenHex
        guard pricesEnabled else { return }
        if data == nil {
            market.serverManaged = []
            priceStatus = "Apple registration failed. Check notification settings and retry."
        }
        else { refresh(activities: false) }
    }

    // Coalesce changes and serialize full snapshots so a removal cannot be
    // overtaken by an older registration still in flight.
    func refresh(prices: Bool = true, activities: Bool = true) {
        guard available else { return }
        pricesDirty = pricesDirty || prices
        activitiesDirty = activitiesDirty || activities
        guard !syncing else { return }
        syncing = true
        Task {
            defer { syncing = false }
            while pricesDirty || activitiesDirty {
                if pricesDirty {
                    pricesDirty = false
                    await syncPrices()
                }
                if activitiesDirty {
                    activitiesDirty = false
                    await syncActivities()
                }
            }
        }
    }

    private func syncPrices() async {
        guard pricesEnabled || defaults.object(forKey: managedKey) != nil else {
            priceStatus = nil
            return
        }
        if pricesEnabled && deviceToken == nil { return }
        let items = pricesEnabled ? Array(market.alerts.compactMap(PushWatch.init).prefix(64)) : []
        let ids = Set(items.map(\.id))
        if !items.isEmpty && defaults.object(forKey: managedKey) == nil { defaults.set([String](), forKey: managedKey) }
        do {
            let result = try await put("prices", PushSnapshot(token: items.isEmpty ? nil : deviceToken, items: items))
            for hit in result.hits where ids.contains(hit.id) {
                market.acknowledge(hit.id, at: Date(timeIntervalSince1970: hit.at))
            }
            if items.isEmpty { defaults.removeObject(forKey: managedKey) }
            else { defaults.set(items.map { $0.id.uuidString }, forKey: managedKey) }
            market.serverManaged = pricesEnabled ? ids : []
            if !pricesDirty {
                priceStatus = pricesEnabled ? "Server monitoring: \(items.count) of \(market.alerts.filter { $0.triggeredAt == nil }.count) active alerts." : nil
            }
        } catch {
            priceStatus = pricesEnabled ? "Sync failed. Previously synced targets may still be active. Retry." :
                "Removal pending. Reconnect to stop server alerts."
        }
    }

    private func syncActivities() async {
        let active = LiveSwap.activities.filter { $0.attributes.remote == true }
        for id in Array(observing.keys) where !active.contains(where: { $0.id == id }) {
            observing.removeValue(forKey: id)?.cancel()
        }
        var items = [PushActivity]()
        for activity in active {
            guard let order = store.order(localId: activity.attributes.localId), !order.isTerminal else { continue }
            if observing[activity.id] == nil {
                observing[activity.id] = Task { [weak self] in
                    for await _ in activity.pushTokenUpdates {
                        guard !Task.isCancelled else { return }
                        self?.refresh(prices: false)
                    }
                    if !Task.isCancelled { self?.refresh(prices: false) }
                }
            }
            if let token = activity.pushToken, let item = PushActivity(order, token: token) { items.append(item) }
        }
        activityStatus = items.count < active.count ? "Waiting for Apple. Local tracking is still on." : nil
        guard !items.isEmpty || defaults.bool(forKey: activitiesKey) else { return }
        defaults.set(true, forKey: activitiesKey)
        do {
            _ = try await put("activities", PushSnapshot(token: nil, items: items))
            defaults.set(!items.isEmpty, forKey: activitiesKey)
            if items.count == active.count && !items.isEmpty { activityStatus = "Server updates connected." }
        } catch {
            activityStatus = items.isEmpty ? "Removal pending. Reconnect to stop server checks." :
                "Server unavailable. Check the order here for the latest status."
        }
    }

    private func put<T: Encodable>(_ path: String, _ body: T) async throws -> PushResponse {
        guard let base else { throw URLError(.badURL) }
        var request = URLRequest(url: base.appending(path: "v1").appending(path: path), timeoutInterval: 12)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + (try installationKey(for: base)), forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoPushRedirects())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(PushResponse.self, from: data)
    }

    private func installationKey(for base: URL) throws -> String {
        var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "swapper.notifications",
                                     kSecAttrAccount: base.absoluteString, kSecReturnData: true]
        var value: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &value)
        if status == errSecSuccess, let data = value as? Data, data.count == 32 { return data.tokenHex }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard status == errSecItemNotFound, SecRandomCopyBytes(kSecRandomDefault, 32, &bytes) == errSecSuccess else {
            throw URLError(.userAuthenticationRequired)
        }
        item.removeValue(forKey: kSecReturnData)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecValueData] = Data(bytes)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw URLError(.userAuthenticationRequired) }
        return Data(bytes).tokenHex
    }
}
