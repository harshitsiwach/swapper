import BigInt
import SwiftUI

struct Holding: Identifiable {
    let asset: Asset
    let balance: WalletBalance?
    var id: String { asset.id }

    func dollarMicros(_ snapshot: MarketSnapshot?) -> BigUInt? {
        guard let balance else { return nil }
        if balance.units == 0 { return 0 }
        guard asset.marketSymbol != nil else { return nil }
        return snapshot?.rate(MarketPair(fromId: id, toId: nil))?
            .value(units: balance.units, decimals: balance.decimals, places: 6)
    }

    func visible(showZero: Bool, hideSmall: Bool, prices: MarketSnapshot?) -> Bool {
        if balance?.units == 0 { return showZero }
        guard hideSmall, let balance, asset.marketSymbol != nil,
              let rate = prices?.rate(MarketPair(fromId: id, toId: nil)) else { return true }
        return balance.units * rate.numerator >= rate.denominator * BigUInt(10).power(balance.decimals)
    }

    static func totals(_ rows: [Holding], on network: String?, prices: MarketSnapshot?) ->
        (rows: [Holding], partial: Bool, micros: BigUInt?) {
        let filtered = rows.filter { network == nil || $0.asset.chain == network }
        let priced = filtered.compactMap { $0.dollarMicros(prices) }
        let partial = priced.count != filtered.count
        let total = priced.reduce(0, +)
        return (filtered, partial, priced.isEmpty || (partial && total == 0) ? nil : total)
    }
}

extension WalletStore {
    var portfolioScope: PortfolioScope {
        var all = evmAccounts
        if let bitcoin = bitcoinAccount { all.insert(bitcoin, at: 0) }
        if let address = solanaAddress, let sol = AssetRegistry.asset(id: "solana.sol") {
            all.insert(WalletAccount(native: sol, address: address), at: 0)
        }
        return PortfolioScope(accounts: all, bitcoin: portfolioAddresses)
    }
}

struct PortfolioView: View {
    @EnvironmentObject private var wallets: WalletStore
    @EnvironmentObject private var market: MarketStore
    let connect: () -> Void
    let swap: (SwapPair) -> Void
    @State private var selectedMarket: MarketPair?
    @State private var detail: Asset?
    @State private var editWatchlist = false
    @State private var showBitcoin = false
    @State private var checkedScope: PortfolioScope?
    @AppStorage(Preferences.hideBalances) private var hidden = false

    var body: some View {
        let scope = wallets.portfolioScope
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Portfolio").font(.display(34))
                    Spacer()
                    Button {
                        selectedMarket = market.alerts.first?.pair ?? MarketPair.featured[0]
                    } label: {
                        Label("Alerts", systemImage: "bell.fill").font(.display(15))
                            .padding(.horizontal, 14).frame(height: 44)
                            .brutalCard(fill: Palette.pink, radius: 22, shadow: 3)
                    }.buttonStyle(.plain).accessibilityIdentifier("price-alerts")
                }
                if scope.accounts.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 0) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Your wallets,\none view.").font(.display(26))
                                Text("See Bitcoin, Solana and EVM balances.").font(.subheadline.weight(.medium))
                            }
                            Spacer(minLength: 0)
                            CoinArt().frame(width: 115, height: 84).accessibilityHidden(true)
                        }
                        ActionButton(title: "Connect wallet", symbol: "wallet.pass.fill", action: connect)
                    }.padding(18).brutalCard(fill: Palette.mint, radius: 24, shadow: 5)
                } else if hidden {
                    Label("Wallet balances are hidden in Settings.", systemImage: "lock.fill")
                        .font(.subheadline.bold())
                    if wallets.bitcoinAccount != nil {
                        Button("Manage Bitcoin addresses") { showBitcoin = true }.frame(minHeight: 44)
                    }
                } else if checkedScope != scope {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Check holdings").font(.display(22))
                        Text("Public network providers will see your connected addresses. Balances refresh while this view is open.")
                        ActionButton(title: "Check balances", symbol: "wallet.pass.fill") { checkedScope = scope }
                    }.padding(16).brutalCard(fill: Palette.mint, shadow: 4)
                } else {
                    HoldingsView(scope: scope, manageBitcoin: { showBitcoin = true }, swap: swap).id(scope)
                }
                markets
            }
            .padding(20).frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .onChange(of: scope) { _, _ in checkedScope = nil }
        .onChange(of: hidden) { _, _ in checkedScope = nil }
        .onChange(of: market.openedAlertID, initial: true) { _, id in
            if let id {
                selectedMarket = market.alerts.first(where: { $0.id == id })?.pair ?? MarketPair.featured[0]
                market.openedAlertID = nil
            }
        }
        .sheet(item: $selectedMarket) { pair in
            PriceAlertsView(initial: pair, swap: swap)
        }
        .sheet(item: $detail) { TokenDetailView(asset: $0, swap: swap) }
        .sheet(isPresented: $editWatchlist) { WatchlistEditor() }
        .sheet(isPresented: $showBitcoin) { WalletView(preferred: AssetRegistry.asset(id: "bitcoin.btc")) }
    }

    private var markets: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Watchlist").font(.display(23))
                Text("1D").font(.mono(12)).padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(Palette.card).background(Palette.ink, in: Capsule())
                Spacer()
                Button { editWatchlist = true } label: {
                    Label("Edit", systemImage: "plus").font(.subheadline.bold()).frame(minHeight: 44)
                }.accessibilityLabel("Edit watchlist").accessibilityIdentifier("edit-watchlist")
                Button { Task { await market.refresh(force: true) } } label: {
                    if market.loading { ProgressView().frame(width: 44, height: 44) }
                    else { Image(systemName: "arrow.clockwise").font(.headline.bold()).frame(width: 44, height: 44) }
                }.disabled(market.loading).accessibilityLabel("Refresh market prices")
            }
            VStack(spacing: 0) {
                if market.watchlist.isEmpty {
                    Button("Choose markets to follow") { editWatchlist = true }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 80)
                }
                ForEach(market.watchlist) { asset in
                    if asset != market.watchlist.first { Divider() }
                    MarketRow(asset: asset) { detail = asset }
                }
            }.padding(.horizontal, 16).brutalCard(fill: Palette.surface, shadow: 4)
            if market.failed {
                Text("Price update failed. Tap refresh to retry.").foregroundStyle(Palette.danger)
            }
            if let time = market.snapshot?.checkedAt {
                Text("Coinbase USD reference at \(time.formatted(date: .abbreviated, time: .shortened)). Not a swap quote.")
                    .foregroundStyle(Palette.muted)
            }
        }.font(.footnote.weight(.semibold))
    }
}

private struct HoldingsView: View {
    @EnvironmentObject private var market: MarketStore
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @AppStorage(Preferences.hideSmall) private var hideSmall = false
    @AppStorage(Preferences.saveHistory) private var saveHistory = true
    @Environment(\.scenePhase) private var scene
    let scope: PortfolioScope
    let manageBitcoin: () -> Void
    let swap: (SwapPair) -> Void
    private var accounts: [WalletAccount] { scope.accounts }
    @State private var rows: [Holding] = []
    @State private var refresh = 0
    @State private var loading = true
    @State private var showZero = false
    @State private var network: String?
    @State private var checkedAt: Date?
    @State private var detail: Asset?
    @State private var history = PortfolioHistory()
    @State private var historyError = false

    private var snapshot: MarketSnapshot? {
        guard !market.failed, let prices = market.snapshot,
              (0...90).contains(Date().timeIntervalSince(prices.checkedAt)) else { return nil }
        return prices
    }

    private var historyInput: [Date?] {
        guard saveHistory else { return [] }
        // Revisit a completed batch only if its prices arrived after the balances.
        return [checkedAt, snapshot == nil ? nil : checkedAt]
    }

    var body: some View {
        let totals = Holding.totals(rows, on: network, prices: snapshot)
        let visible = totals.rows.filter { $0.visible(showZero: showZero, hideSmall: hideSmall, prices: snapshot) }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    networkFilter
                    Spacer()
                    Button { refresh += 1 } label: {
                        Image(systemName: "arrow.clockwise").font(.headline.bold()).frame(width: 44, height: 44)
                    }.disabled(loading).accessibilityLabel("Refresh balances")
                }
                PortfolioSummary(micros: totals.micros, partial: totals.partial, checkedAt: checkedAt,
                                 hidden: hidden, history: saveHistory ? history.series[scope.key(network: network)] ?? [] : nil,
                                 historyError: historyError)
                    .id(network)
                if accounts.contains(where: { $0.id == "bitcoin" }), network == nil || network == "bitcoin" {
                    if let group = scope.bitcoin, group.addresses.count > 1 {
                        Text("Confirmed BTC across \(group.addresses.count) wallet addresses. Swap checks only the connected address.")
                    } else {
                        Text("BTC includes confirmed funds at the connected address only.")
                    }
                    Button("Manage Bitcoin addresses", action: manageBitcoin).frame(minHeight: 44)
                }
            }.font(.footnote.bold()).padding(16).brutalCard(fill: Palette.mint, radius: 22, shadow: 4)
            HStack {
                Text("Holdings").font(.display(21))
                Spacer()
                Menu {
                    Toggle("Hide under $1", isOn: $hideSmall)
                    Toggle("Show zero balances", isOn: $showZero)
                } label: {
                    Label(hideSmall ? "Under $1 hidden" : "Filter", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }.accessibilityIdentifier("holdings-filter")
            }
            if visible.isEmpty && !loading {
                Text(hideSmall ? "No holdings match. Change the filter to see small balances." : "No nonzero supported balances found.")
            }
            ForEach(visible) { row in
                HStack(spacing: 8) {
                    Button { detail = row.asset } label: {
                        HStack(spacing: 10) {
                            AssetBadge(asset: row.asset, size: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.asset.ticker).font(.display(17))
                                Text(row.asset.chainMeta.name).font(.caption.bold())
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 4) {
                                if hidden {
                                    Label("Hidden", systemImage: "eye.slash").font(.footnote.bold())
                                } else if let balance = row.balance {
                                    Text(Amounts.formatted(balance.amount)).font(.mono(14)).accessibilityLabel(balance.amount)
                                    Text(row.dollarMicros(snapshot).map { MarketRate.dollars(micros: $0) } ?? "Unpriced")
                                        .font(.footnote.weight(.medium))
                                } else { Text("Unavailable").font(.footnote.bold()).foregroundStyle(Palette.danger) }
                            }.lineLimit(1).minimumScaleFactor(0.65).privacySensitive()
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Open token details")
                    Button {
                        swap(SwapPair(fromId: row.id, toId: row.id == "base.usdc" ? "ethereum.eth" : "base.usdc"))
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").font(.headline.bold())
                            .frame(width: 44, height: 44).brutalCard(fill: Palette.yellow, radius: 14, shadow: 2)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Swap \(row.asset.ticker) on \(row.asset.chainMeta.name)")
                }.padding(12).brutalCard(fill: Palette.surface, radius: 16, shadow: 3)
            }
        }
        .sheet(item: $detail) { TokenDetailView(asset: $0, swap: swap) }
        .task(id: refresh) { await load() }
        .task(id: historyInput) {
            guard saveHistory else { history = PortfolioHistory(); return }
            do {
                let records = try await PortfolioArchive.shared.snapshot(scope: scope, rows: rows,
                                                                         prices: snapshot, checkedAt: checkedAt)
                guard !Task.isCancelled else { return }
                history = records
                historyError = false
            } catch { if !Task.isCancelled { historyError = true } }
        }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                if !loading { refresh += 1 }
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active && !loading && Date().timeIntervalSince(checkedAt ?? .distantPast) > 30 {
                refresh += 1
            }
        }
    }

    private var networkFilter: some View {
        Menu {
            Button("All networks") { network = nil }
            ForEach(accounts) { account in
                Button("\(account.native.chainMeta.name) · \(account.address.prefix(5))…\(account.address.suffix(4))") {
                    network = account.id
                }
            }
        } label: {
            HStack(spacing: 8) {
                if let network {
                    NetworkBadge(chainId: network, size: 22)
                    Text(AssetRegistry.chain(id: network).name)
                } else {
                    Image(systemName: "square.stack.3d.up.fill")
                    Text("All networks")
                }
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.display(15)).padding(.horizontal, 12).frame(minHeight: 44)
            .brutalCard(fill: Palette.surface, radius: 22, shadow: 2)
        }.accessibilityHint("Filter holdings and USD value by network")
    }

    private func load() async {
        loading = true
        checkedAt = nil
        rows = []
        await scope.readHoldings { rows.append($0) }
        guard !Task.isCancelled else { return }
        checkedAt = Date()
        loading = false
    }
}

extension PortfolioScope {
    @MainActor
    func readHoldings(matching include: (Asset) -> Bool = { _ in true }, receive: (Holding) -> Void) async {
        // Read at most one asset per network at a time. Rotate across RPCs so
        // one slow network doesn't block the other balances.
        var pending = accounts.map { account in
            AssetRegistry.all.filter { $0.chain == account.id && $0.walletSupported && include($0) }
                .map { ($0, account.address) }
        }
        await withTaskGroup(of: Holding.self) { group in
            var busy = Set<String>()
            func enqueue() {
                guard let i = pending.firstIndex(where: { batch in
                    if let next = batch.first { return !busy.contains(next.0.chain) }
                    return false
                }) else { return }
                var batch = pending.remove(at: i)
                let (asset, owner) = batch.removeFirst()
                if !batch.isEmpty { pending.append(batch) }
                busy.insert(asset.chain)
                group.addTask { [bitcoin] in
                    if asset.id == "bitcoin.btc", let bitcoin, bitcoin.account == owner {
                        let balance = try? await BitcoinRPC(fetch: RPCTransport.data).portfolio(bitcoin)
                        return Holding(asset: asset, balance: balance)
                    }
                    let balance = try? await ChainRPC.balance(asset, owner: owner)
                    return Holding(asset: asset, balance: balance)
                }
            }
            for _ in 0..<4 { enqueue() }
            for await row in group {
                guard !Task.isCancelled else { group.cancelAll(); return }
                receive(row)
                busy.remove(row.asset.chain)
                enqueue()
            }
        }
    }
}

struct PortfolioSummary: View {
    let micros: BigUInt?
    let partial: Bool
    let checkedAt: Date?
    let hidden: Bool
    let history: [ValuePoint]?
    let historyError: Bool
    @State private var period = HistoryPeriod.week

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(partial || checkedAt == nil ? "Partial value · USD" : "Estimated value · USD")
                .font(.subheadline.bold()).foregroundStyle(Palette.muted)
            Text(hidden ? "Hidden" : micros.map { checkedAt == nil && $0 == 0 ? "--" : MarketRate.dollars(micros: $0) } ?? "--")
                .font(.display(38)).lineLimit(1).minimumScaleFactor(0.5).privacySensitive()
            if let checkedAt {
                Text("Balances checked \(checkedAt.formatted(date: .omitted, time: .shortened))")
            } else {
                HStack { ProgressView(); Text("Checking balances...") }
            }
            if !hidden, let history { chart(history) }
            Text(partial ? "Missing balances and unpriced holdings are excluded." : "Registered assets only.")
                .foregroundStyle(Palette.muted).font(.caption)
        }.font(.footnote.bold())
    }

    @ViewBuilder private func chart(_ all: [ValuePoint]) -> some View {
        let points = all.filter { $0.date >= Date().addingTimeInterval(-period.duration) }
        if historyError {
            Text("History unavailable. Unlock your iPhone and refresh balances.").foregroundStyle(Palette.danger)
        } else if all.count >= 2 {
            if let first = points.first, let last = points.last, points.count >= 2 {
                HistoryChart(points: points, label: "Portfolio value in USD", format: { MarketRate.dollars(micros: $0.value) })
                    .frame(height: 180).id(period).privacySensitive()
                let amount = last.value >= first.value ? last.value - first.value : first.value - last.value
                let sign = last.value == first.value ? "" : last.value > first.value ? "+" : "-"
                Text("\(sign)\(MarketRate.dollars(micros: amount)) over these checks, including transfers. Not profit or loss.")
                    .privacySensitive()
            } else {
                Text("Not enough checks in this period. Try a longer range.")
            }
            HistoryPicker(period: $period)
        } else if checkedAt != nil && !partial {
            Text("History starts here. Check again later to see your value over time.")
        }
        if partial && checkedAt != nil { Text("Partial values aren't added to history.") }
    }
}
