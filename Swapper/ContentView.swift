import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: GameStore
    @EnvironmentObject var viewModel: SwapViewModel
    @EnvironmentObject private var market: MarketStore
    @EnvironmentObject private var gas: GasTracker
    @EnvironmentObject private var remote: RemoteUpdates
    @EnvironmentObject private var wallets: WalletStore
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(Preferences.showUSD) private var showUSD = true

    @State private var tab: Int = 0
    @State private var depositLocalId: String?
    @State private var showWallets = false
    @State private var showSettings = false
    @State private var showGuide = false
    @State private var guideLink: URL?
    @State private var widgetDetail: Asset?

    private var needsPrices: Bool {
        scene == .active && (tab == 3 || market.hasActiveAlerts || (tab == 0 && showUSD))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                switch tab {
                case 1: QuestView(viewModel: viewModel, onOpenDeposit: { depositLocalId = $0 }, start: { tab = 0 })
                case 2: AwardsView()
                case 3: PortfolioView(connect: { showWallets = true }) { pair in
                    viewModel.amount = ""
                    viewModel.selectPair(pair)
                    tab = 0
                }
                default: SwapView(viewModel: viewModel) { depositLocalId = $0 }
                }
                navigation
            }
            .background(PaperBackground().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(Palette.ink)
        .foregroundStyle(Palette.ink)
        .overlay(alignment: .top) { toastStack }
        .overlay { celebrationOverlay }
        .sheet(isPresented: $showWallets) { WalletView(preferred: viewModel.fromAsset) }
        .sheet(isPresented: $showSettings) {
            SettingsView { pair in
                viewModel.amount = ""
                viewModel.selectPair(pair)
                tab = 0
            }
        }
        .fullScreenCover(isPresented: $showGuide, onDismiss: {
            if let url = guideLink {
                guideLink = nil
                openLink(url)
            }
        }) {
            SwapGuide(isReplay: true) { showGuide = false }
        }
        .fullScreenCover(isPresented: $viewModel.showingSwappy) {
            SwappyView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showingRadar) {
            MemeRadarView(trackingPaused: store.activeOrder != nil)
        }
        .fullScreenCover(isPresented: $viewModel.showingPerps) {
            PerpsView()
        }
        .fullScreenCover(isPresented: $viewModel.showingAgents) {
            StrategyLabView(initial: nil, dashboard: true)
        }
        .task(id: needsPrices) {
            guard needsPrices else { return }
            while !Task.isCancelled {
                await market.refresh()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                await gas.refresh(gas.active)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .onChange(of: gas.lastHit) { _, message in
            if let message { viewModel.addToast(.success, message) }
        }
        .task(id: scene == .active && !viewModel.foregroundReadsPaused) {
            guard scene == .active, !viewModel.foregroundReadsPaused else { return }
            wallets.refresh()
            // Central polling loop: sequential, rate-limit friendly (the
            // RiftClient throttle spaces requests at ~1/s keyless).
            while !Task.isCancelled {
                await viewModel.pollActiveOrders()
                viewModel.checkAchievements()
                do {
                    try await Task.sleep(nanoseconds: 9_000_000_000)
                } catch {
                    return
                }
            }
        }
        .onAppear { viewModel.checkAchievements() }
        .task(id: scene) {
            guard scene == .active, remote.available else { return }
            remote.resume()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                remote.refresh()
            }
        }
        .onChange(of: remote.available ? market.alerts.compactMap(PushWatch.init) : []) { _, _ in
            remote.refresh(activities: false)
        }
        .onChange(of: remote.available ? store.orders.filter { !$0.isTerminal }.map {
            "\($0.orderId):\($0.status):\($0.walletPending == true || $0.submittedTx != nil || $0.depositTx != nil)"
        } : []) { _, _ in
            remote.refresh(prices: false)
        }
        .onOpenURL(perform: openLink)
        .onChange(of: market.lastHit?.id) { _, _ in
            if let hit = market.lastHit, scene == .active {
                viewModel.addToast(.success, "Price target reached: \(hit.summary)")
            }
        }
        .onChange(of: market.openedAlertID, initial: true) { _, id in
            if id != nil && !wallets.busy && depositLocalId == nil {
                showGuide = false
                tab = 3
            }
        }
        .onChange(of: market.openedMarket, initial: true) { _, target in
            guard let target else { return }
            market.openedMarket = nil
            guard !viewModel.foregroundReadsPaused, !wallets.busy, !showWallets, !showGuide, !showSettings,
                  depositLocalId == nil, widgetDetail == nil,
                  let asset = MarketPair.usdMarkets.first(where: { $0.marketSymbol == target.rawValue }) else { return }
            tab = 3
            widgetDetail = asset
        }
        .sheet(item: $widgetDetail) { asset in
            TokenDetailView(asset: asset) { pair in
                viewModel.amount = ""
                viewModel.selectPair(pair)
                tab = 0
            }
        }
        .sheet(item: depositBinding) { wrapper in
            DepositView(viewModel: viewModel, localId: wrapper.id, repeatSwap: { tab = 0 })
                .presentationDetents([.large])
        }
    }

    private func openLink(_ url: URL) {
        let shortcut = PracticeShortcut.destination(url)
        // A details sheet cannot be presented until the replay has dismissed.
        if showGuide, shortcut != nil || WidgetMarket.destination(url) != nil || LiveSwap.destination(url) != nil {
            guideLink = url
            showGuide = false
            return
        }
        if let shortcut {
            guard !viewModel.foregroundReadsPaused, store.activeOrder == nil, !wallets.busy,
                  !showWallets, !showSettings, widgetDetail == nil, depositLocalId == nil else { return }
            viewModel.openPractice(shortcut)
            return
        }
        if url.host == "agents" || url.host == "perps" { return }
        if url.host == "market" {
            market.openedMarket = WidgetMarket.destination(url)
            return
        }
        if url.host != "activity" { wallets.handle(url); return }
        guard let id = LiveSwap.destination(url), store.order(localId: id) != nil,
              !viewModel.foregroundReadsPaused, !wallets.busy, !showWallets, !showSettings,
              widgetDetail == nil, depositLocalId == nil else { return }
        tab = 1
        depositLocalId = id
    }

    private var depositBinding: Binding<IdentifiableID?> {
        Binding(
            get: { depositLocalId.map(IdentifiableID.init) },
            set: { depositLocalId = $0?.id }
        )
    }

    private var header: some View {
        HStack(spacing: 2) {
            Wordmark()
            Spacer(minLength: 0)
            ThemeMenu()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Settings").accessibilityIdentifier("settings")
            Button { showGuide = true } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Replay swap tutorial")
            .accessibilityIdentifier("replay-guide")
            let account = viewModel.fromAsset.flatMap { wallets.address(for: $0) }
            let title = account.map { "\($0.prefix(5))…\($0.suffix(4))" } ?? (wallets.connected ? "Wallets" : "Connect")
            Button { showWallets = true } label: {
                ViewThatFits(in: .horizontal) {
                    Text(title).font(account == nil ? .display(15) : .mono(13))
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 10)
                    Image(systemName: "wallet.pass.fill").font(.headline)
                }
                .frame(minWidth: 44, minHeight: 44)
                .background(wallets.connected ? Palette.mint : Palette.card, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line))
            }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier("wallet-menu")
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            navButton(0, "Swap", "arrow.left.arrow.right")
            navButton(nil, "Perps", "chart.line.uptrend.xyaxis")
            navButton(3, "Portfolio", "chart.pie.fill")
            navButton(1, "Activity", "clock.arrow.circlepath")
            navButton(2, "Awards", "trophy.fill")
        }
        .padding(5).background(Palette.card, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).stroke(Palette.line))
        .frame(maxWidth: 540).padding(.horizontal, 12).padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: tab)
    }

    private func navButton(_ index: Int?, _ title: String, _ icon: String) -> some View {
        Button {
            if let index { tab = index }
            else { viewModel.showingPerps = true }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold))
                Text(title).font(.display(12)).lineLimit(1).minimumScaleFactor(0.72)
            }
            .foregroundStyle(tab == index ? Palette.black : Palette.muted)
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(tab == index ? Palette.gold : .clear, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(tab == index ? .isSelected : [])
    }

    private var toastStack: some View {
        VStack(spacing: 10) {
            ForEach(viewModel.toasts) { toast in
                HStack(alignment: .top, spacing: 10) {
                    Text(toast.message)
                        .font(.body.weight(.bold))
                        .foregroundColor(Palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        viewModel.dismissToast(toast)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(Palette.ink)
                    }
                    .accessibilityLabel("Dismiss")
                }
                .padding(12)
                .background(backgroundColor(for: toast.type))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.edge, lineWidth: 3))
                .compositingGroup()
                .shadow(color: Palette.shadow, radius: 0, x: 4, y: 4)
                .rotationEffect(.degrees(-1))
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { viewModel.dismissToast(toast) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .animation(reduced ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: viewModel.toasts.count)
    }

    private func backgroundColor(for type: Toast.ToastType) -> Color {
        switch type {
        case .success: return Palette.lime
        case .error: return Palette.red
        case .info: return Palette.cyan
        }
    }

    @ViewBuilder
    private var celebrationOverlay: some View {
        if viewModel.celebration {
            ZStack {
                Palette.ink.opacity(0.25).ignoresSafeArea()
                VStack(spacing: 8) {
                    CoinArt(mood: .celebrating).frame(width: 150, height: 100)
                    Text("DELIVERED!")
                        .font(.display(34))
                        .foregroundColor(Palette.ink)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Palette.lime)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.edge, lineWidth: 3))
                        .compositingGroup()
                        .shadow(color: Palette.shadow, radius: 0, x: 6, y: 6)
                    Text("Quest complete. XP banked.")
                        .font(.body.weight(.bold)).foregroundColor(Palette.ink)
                }
                .scaleEffect(viewModel.celebration ? 1 : 0.7)
                .transition(.scale.combined(with: .opacity))
            }
            .animation(reduced ? nil : .spring(response: 0.45, dampingFraction: 0.65), value: viewModel.celebration)
            .allowsHitTesting(false)
        }
    }
}

private struct IdentifiableID: Identifiable {
    let id: String
}
