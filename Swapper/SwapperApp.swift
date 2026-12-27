import SwiftUI

@main
struct SwapperApp: App {
    private static let guideKey = "swapper.guideSeen.v1"
    @UIApplicationDelegateAdaptor(SwapUpdates.self) private var updates
    @Environment(\.scenePhase) private var scene
    @AppStorage(Preferences.appearance) private var appearance = AppAppearance.system
    @State private var showWelcome = false

    init() {
        // Inspect local markers only. First launch must not initialise a wallet SDK or start a quote.
        let defaults = UserDefaults.standard
        let firstVisit = !defaults.bool(forKey: Self.guideKey)
            && updates.store.ordersReadable && updates.store.orders.isEmpty
            && !updates.market.hasActiveAlerts && updates.gas.active.isEmpty
            && defaults.object(forKey: PaperBook.key) == nil && defaults.object(forKey: StrategyLibrary.key) == nil
            && !PerpFiles().hasHistory
            && !WalletStore.hasWalletHistory(in: defaults)
        _showWelcome = State(initialValue: firstVisit)
    }

    var body: some Scene {
        WindowGroup {
            root
                .font(.manrope(17))
                .preferredColorScheme(appearance.scheme)
        }
        .onChange(of: scene) { _, phase in
            if phase != .active && !showWelcome { updates.wallets.interruptPrivyReview() }
            if phase == .background { updates.schedule() }
        }
    }

    @ViewBuilder private var root: some View {
        if showWelcome {
            SwapGuide {
                UserDefaults.standard.set(true, forKey: Self.guideKey)
                showWelcome = false
            }
            .onOpenURL { url in
                guard url.scheme == "swapper-ios" else { return }
                if let target = WidgetMarket.destination(url) {
                    updates.market.openedMarket = target
                } else if let shortcut = PracticeShortcut.destination(url) {
                    updates.model.openPractice(shortcut)
                } else if url.host != "wallet" && url.host != "coinbase"
                            && !SolanaWallet.allCases.contains(where: { $0.callbackHost == url.host }) { return }
                // An interrupted wallet request cannot be resumed by a cold-start URL.
                showWelcome = false
            }
            .onReceive(updates.market.$openedAlertID) { if $0 != nil { showWelcome = false } }
        } else {
            ContentView()
                .environmentObject(updates.store)
                .environmentObject(updates.model)
                .environmentObject(updates.market)
                .environmentObject(updates.gas)
                .environmentObject(updates.remote)
                .environmentObject(updates.wallets)
        }
    }
}
