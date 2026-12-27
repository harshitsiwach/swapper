import SwiftUI

enum Preferences {
    static let appearance = "swapper.appearance"
    static let hideBalances = "swapper.hideBalances"
    static let showUSD = "swapper.showUSD"
    static let hideSmall = "swapper.hideSmall"
    static let saveHistory = "swapper.saveHistory"
}

struct SettingsView: View {
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var model: SwapViewModel
    @EnvironmentObject private var gas: GasTracker
    @EnvironmentObject private var market: MarketStore
    @EnvironmentObject private var remote: RemoteUpdates
    @EnvironmentObject private var walletStore: WalletStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(Preferences.appearance) private var appearance = AppAppearance.system
    @AppStorage(Preferences.hideBalances) private var hideBalances = false
    @AppStorage(Preferences.showUSD) private var showUSD = true
    @AppStorage(Preferences.hideSmall) private var hideSmall = false
    @AppStorage(Preferences.saveHistory) private var saveHistory = true
    @State private var clearHistory = false
    @State private var clearFailed = false
    @State private var wallets = false
    @State private var alerts = false
    @State private var recover = false
    @State private var reset = false
    var swap: (SwapPair) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Appearance").font(.display(20))
                        HStack(spacing: 4) {
                            ForEach(AppAppearance.allCases, id: \.self) { option in
                                let selected = appearance == option
                                Button { appearance = option } label: {
                                    Text(option.rawValue.capitalized).font(.manrope(15, bold: true))
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .foregroundStyle(selected ? Palette.black : Palette.ink)
                                        .background(selected ? Palette.gold : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                                        .contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("appearance-\(option.rawValue)")
                            }
                        }.padding(4).background(Palette.well, in: RoundedRectangle(cornerRadius: 15))
                        Text("System follows your device's light and dark settings.")
                            .font(.manrope(13)).foregroundStyle(Palette.muted)
                    }.padding(16).brutalCard(shadow: 3)

                    Text("\(store.favorites.count) favorites · \(store.contacts.count) addresses")
                        .font(.manrope(14, bold: true)).foregroundStyle(Palette.muted)

                    VStack(spacing: 0) {
                        Button { wallets = true } label: { row("Manage wallets", "wallet.pass.fill", Palette.yellow) }
                        Divider()
                        NavigationLink { AddressBookView() } label: { row("Address book", "person.2.fill", Palette.pink) }
                            .accessibilityIdentifier("address-book")
                        Divider()
                        Button { alerts = true } label: { row("Price alerts", "bell.fill", Palette.cyan) }
                        Divider()
                        Button { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } label: {
                            row("iPhone notifications", "gearshape.fill", Palette.cream)
                        }
                    }.padding(.horizontal, 14).brutalCard(fill: Palette.surface, shadow: 4)

                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Show USD on swaps", isOn: $showUSD).frame(minHeight: 44).accessibilityIdentifier("show-usd")
                        Divider()
                        Toggle("Hide balances", isOn: $hideBalances).frame(minHeight: 44).accessibilityIdentifier("hide-balances")
                        Text("Masks balances and value charts. Swap amounts, addresses and order history remain visible.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                        Divider()
                        Toggle("Hide holdings under $1", isOn: $hideSmall).frame(minHeight: 44)
                        Divider()
                        Toggle("Save value history", isOn: $saveHistory).frame(minHeight: 44)
                        Text("Portfolio saves complete USD totals on this iPhone for up to a year. Turning this off pauses new entries.")
                            .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                        Button("Clear value history", role: .destructive) { clearHistory = true }
                            .foregroundStyle(Palette.danger).frame(minHeight: 44)
                            .confirmationDialog("Clear portfolio values and pause history?", isPresented: $clearHistory) {
                                Button("Clear and pause", role: .destructive) { eraseHistory() }
                            }
                    }.font(.headline).tint(Palette.positive).padding(16).brutalCard(fill: Palette.surface, shadow: 4)

                    VStack(spacing: 0) {
                        Button { recover = true } label: { row("Recover a swap", "clock.arrow.circlepath", Palette.yellow) }
                        Divider()
                        NavigationLink { SupportView() } label: { row("Help & support", "questionmark", Palette.lime) }
                        Divider()
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Contacts, favorites and practice results are saved on this device. Voice input and QR scans are processed here.")
                                Text("Privy receives your email if you request a sign-in code. Wallet services handle connections. Balance and fee checks share public addresses with network providers, including backups.")
                                Text("Rift receives the tokens and amount for quotes, plus the recipient and any refund address for orders. Coinbase supplies reference prices. Hyperliquid receives your address for account checks, not paper trades.")
                                Text("Meme Radar sends searches, saved mint IDs when you open Saved, and sample quote amounts to Jupiter. Shield and paper exit checks send public mints to Solana. No connected wallet address is sent.")
                                if remote.available {
                                    Text("Optional server alerts share push tokens and price targets. Remote Live Activities share an activity token, order ID and payment status.")
                                } else {
                                    Text("Alerts are local. This build does not send push tokens or price targets to a Swapper notification server.")
                                }
                            }.font(.subheadline).padding(.bottom, 12)
                        } label: { Text("Data & privacy").font(.headline).frame(minHeight: 52) }
                    }.padding(.horizontal, 14).brutalCard(fill: Palette.surface, shadow: 4)
                    Button("Reset local data", role: .destructive) { reset = true }
                        .frame(minHeight: 44).font(.headline).foregroundStyle(Palette.danger)
                        .disabled(store.activeOrder != nil)
                    if store.activeOrder != nil {
                        Text("Finish active orders or remove recovered trackers before resetting.").font(.footnote)
                    }
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                       let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        Text("Swapper \(version) (build \(build))")
                            .font(.caption.monospacedDigit().bold()).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity)
                    }
                }.buttonStyle(.plain).padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }.background(Palette.cream).navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
        .tint(Palette.ink)
        .sheet(isPresented: $wallets) { WalletView(preferred: model.fromAsset) }
        .sheet(isPresented: $recover) { RecoveryView() }
        .sheet(isPresented: $alerts) {
            PriceAlertsView(initial: market.alerts.first?.pair ?? MarketPair.featured[0]) { pair in
                dismiss()
                swap(pair)
            }
        }
        .confirmationDialog("Reset local data?", isPresented: $reset) {
            Button("Clear data", role: .destructive) {
                guard store.activeOrder == nil else { return }
                store.resetAll()
                UserDefaults.standard.removeObject(forKey: PaperBook.key)
                UserDefaults.standard.removeObject(forKey: BoardLibrary.key)
                UserDefaults.standard.removeObject(forKey: Radar.key)
                UserDefaults.standard.removeObject(forKey: RadarPaperBook.key)
                UserDefaults.standard.removeObject(forKey: StrategyLibrary.key)
                _ = SwappyMemory.save(nil)
                DailyBriefReminder.turnOff()
                gas.clear()
                market.removeAll()
                walletStore.forgetBitcoinAddresses()
                eraseHistory()
                model.fromId = "ethereum.eth"
                model.toId = "base.usdc"
                model.amount = ""
                model.invalidate()
            }
        } message: {
            Text("Clears and pauses value history, resets the watchlist and removes saved Radar mints, Swappy Memory, daily reminders, saved boards, copied strategies, paper trades, orders, awards, XP, pairs, contacts, favorites, alerts and custom assets. Wallets stay connected.")
        }
        .preferredColorScheme(appearance.scheme)
        .alert("Couldn't clear portfolio history", isPresented: $clearFailed) {
            Button("Try again") { eraseHistory() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func eraseHistory() {
        saveHistory = false
        Task {
            do { try await PortfolioArchive.shared.clear() }
            catch { clearFailed = true }
        }
    }

    private func row(_ title: String, _ icon: String, _ fill: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.headline).frame(width: 34, height: 34)
                .background(fill, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Palette.edge, lineWidth: 2)).accessibilityHidden(true)
            Text(title).font(.headline)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.bold())
        }.frame(minHeight: 56).contentShape(Rectangle())
    }
}
