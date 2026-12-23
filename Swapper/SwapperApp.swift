import SwiftUI

@main
struct SwapperApp: App {
    private static let guideKey = "swapper.guideSeen.v1"
    @UIApplicationDelegateAdaptor(SwapUpdates.self) private var updates
    @Environment(\.scenePhase) private var scene
    @State private var showWelcome = false
    @StateObject private var wallets = WalletStore()

    init() {
        // An upgrade must not stand between a returning user and a pending deposit.
        _showWelcome = State(initialValue: updates.store.orders.isEmpty && !UserDefaults.standard.bool(forKey: Self.guideKey))
    }

    var body: some Scene {
        WindowGroup {
            if showWelcome {
                SwapGuide {
                    UserDefaults.standard.set(true, forKey: Self.guideKey)
                    showWelcome = false
                }
                .onOpenURL { url in
                    if let target = WidgetMarket.destination(url) { updates.market.openedMarket = target }
                }
            } else {
                ContentView()
                    .environmentObject(updates.store)
                    .environmentObject(updates.model)
                    .environmentObject(updates.market)
                    .environmentObject(updates.gas)
                    .environmentObject(updates.remote)
                    .environmentObject(wallets)
            }
        }
        .onChange(of: scene) { _, phase in
            if phase != .active { wallets.interruptPrivyReview() }
            if phase == .background { updates.schedule() }
        }
    }
}
