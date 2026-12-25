import BackgroundTasks
import UIKit
import UserNotifications

@MainActor
final class SwapUpdates: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let store = GameStore()
    lazy var model = SwapViewModel(store: store)
    lazy var wallets = WalletStore()
    let market = MarketStore()
    let gas = GasTracker()
    lazy var remote = RemoteUpdates(market: market, store: store)
    private let identifier = (Bundle.main.bundleIdentifier ?? "com.swapper.ios") + ".refresh"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self else { task.setTaskCompleted(success: false); return }
                let work = Task {
                    self.schedule()
                    async let prices: Void = self.refreshAlerts()
                    for id in LiveSwap.trackedIDs {
                        guard !Task.isCancelled else { break }
                        if let order = self.store.order(localId: id), !order.isTerminal {
                            await self.model.pollOrder(orderId: order.orderId)
                        } else {
                            await LiveSwap.stop(id)
                        }
                    }
                    await prices
                    task.setTaskCompleted(success: !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
        return true
    }

    private func refreshAlerts() async {
        await gas.refresh(gas.active, background: true)
        if market.hasActiveAlerts { await market.refresh(force: true, background: true) }
    }

    func schedule() {
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: identifier)
        guard market.hasActiveAlerts || !gas.active.isEmpty || !LiveSwap.trackedIDs.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        // iOS may decline or defer this; foreground refresh is independent.
        try? scheduler.submit(request)
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        remote.registered(token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        remote.registered(nil)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let content = notification.request.content
        if notification.request.identifier == DailyBriefReminder.key { return [.banner, .list] }
        if content.categoryIdentifier == "PRICE_ALERT", let value = content.userInfo["alertID"] as? String,
           let id = UUID(uuidString: value) {
            await MainActor.run { self.market.acknowledge(id, at: notification.date) }
        }
        return [] // ContentView displays the hit without a second iOS banner.
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let identifier = request.content.userInfo["alertID"] as? String ?? request.identifier
        guard request.content.categoryIdentifier == "PRICE_ALERT", let id = UUID(uuidString: identifier) else { return }
        await MainActor.run {
            guard self.market.alerts.contains(where: { $0.id == id }) else { return }
            self.market.acknowledge(id, at: response.notification.date)
            self.market.openedAlertID = id
        }
    }
}
