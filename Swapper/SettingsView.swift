import SwiftUI

enum Preferences {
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
    @EnvironmentObject private var walletStore: WalletStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Sticker(text: "ON THIS IPHONE", fill: Palette.yellow)
                            Text("Your setup").font(.display(28))
                            Text("\(store.favorites.count) favorites · \(store.contacts.count) addresses")
                                .font(.subheadline.bold())
                        }
                        Spacer(minLength: 0)
                        CoinArt().frame(width: 102, height: 78).accessibilityHidden(true)
                    }.padding(16).brutalCard(fill: Palette.mint, radius: 22, shadow: 4)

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
                    }.padding(.horizontal, 14).brutalCard(fill: .white, shadow: 4)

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
                    }.font(.headline).tint(Palette.ink).padding(16).brutalCard(fill: .white, shadow: 4)

                    VStack(spacing: 0) {
                        Button { recover = true } label: { row("Recover a swap", "clock.arrow.circlepath", Palette.yellow) }
                        Divider()
                        NavigationLink { SupportView() } label: { row("Help & support", "questionmark", Palette.lime) }
                        Divider()
                        DisclosureGroup {
                            Text("Contacts, favorites and history stay on your device. Balance and fee checks send public addresses to network providers, including backups. Rift handles orders. Coinbase supplies USD reference prices. Server alerts are optional.")
                                .font(.subheadline).padding(.bottom, 12)
                        } label: { Text("Data & privacy").font(.headline).frame(minHeight: 52) }
                    }.padding(.horizontal, 14).brutalCard(fill: .white, shadow: 4)
                    Button("Reset local data", role: .destructive) { reset = true }
                        .frame(minHeight: 44).font(.headline).foregroundStyle(Palette.danger)
                        .disabled(store.activeOrder != nil)
                    if store.activeOrder != nil {
                        Text("Finish active orders or remove recovered trackers before resetting.").font(.footnote)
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
            Text("Clears and pauses value history, resets the watchlist and removes Swappy Memory, daily reminders, saved boards, copied strategies, paper trades, orders, awards, XP, pairs, contacts, favorites, alerts and custom assets. Wallets stay connected.")
        }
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
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Palette.ink, lineWidth: 2)).accessibilityHidden(true)
            Text(title).font(.headline)
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.bold())
        }.frame(minHeight: 56).contentShape(Rectangle())
    }
}
