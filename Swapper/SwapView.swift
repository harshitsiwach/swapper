import BigInt
import SwiftUI

struct SwapView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onOpenDeposit: (String) -> Void
    @EnvironmentObject private var store: GameStore
    @EnvironmentObject private var wallets: WalletStore
    @AppStorage(Preferences.hideBalances) private var hidden = false
    @AppStorage(Preferences.showUSD) private var showUSD = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @FocusState private var editing: Bool
    @State private var picker: Side?
    @State private var showingPairs = false
    @State private var showingGas = false
    @State private var created: String?
    @State private var rotation = 0.0
    @State private var balance: WalletBalance?
    @State private var balanceFailed = false
    @State private var reloadBalance = 0
    @State private var balanceRequest: String?

    private enum Side: String, Identifiable {
        case send, receive
        var id: String { rawValue }
    }

    private var owner: String? { viewModel.fromAsset.flatMap { wallets.address(for: $0) } }
    private var balanceKey: String { "\(owner ?? "")|\(viewModel.fromId)" }
    private var checkingBalance: Bool { !hidden && balanceRequest == balanceKey }

    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                if let from = viewModel.fromAsset, let to = viewModel.toAsset {
                    VStack(spacing: 0) {
                        pairControls.padding(.bottom, 8)
                        sendPanel(from).clipShape(RoundedRectangle(cornerRadius: 18))
                        Color.clear.frame(height: 8).overlay { flipButton }.zIndex(1)
                        receivePanel(to).clipShape(RoundedRectangle(cornerRadius: 18))
                        QuoteFlowView(viewModel: viewModel) { editing = false; viewModel.reviewing = true }
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 16)
                    .brutalCard(radius: 24, shadow: 3)
                    .padding(.bottom, 8)
                    HStack(spacing: 12) {
                        Button { editing = false; viewModel.showingSwappy = true } label: {
                            HStack(spacing: 6) {
                                Image("SwappyHello").resizable().scaledToFit().frame(width: 36).accessibilityHidden(true)
                                Text("Ask Swappy")
                            }.frame(maxWidth: .infinity, minHeight: 44)
                                .background(Palette.mint, in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityIdentifier("ask-swappy")
                        Button { editing = false; showingGas = true } label: {
                            Label("Gas tracker", systemImage: "fuelpump.fill").frame(maxWidth: .infinity, minHeight: 44)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line))
                        }.accessibilityIdentifier("gas-tracker")
                    }.font(.manrope(15, bold: true)).buttonStyle(.plain)
                    if let order = store.activeOrder {
                        Button { onOpenDeposit(order.localId) } label: {
                            HStack {
                                Image(systemName: "clock.arrow.circlepath")
                                Text("Track latest swap").font(.headline)
                                Spacer(); StatusPill(status: order.status)
                            }.padding(14).brutalCard(shadow: 3)
                        }.buttonStyle(.plain)
                    }
                    Label(showUSD ? "USD via Coinbase. Rift quotes can change." :
                            "Rift estimates can change at execution.", systemImage: "info.circle")
                        .font(.manrope(13)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: 580).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .toolbar {
            if editing {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
            }
        }
        .task(id: viewModel.foregroundReadsPaused ? nil : QuoteKey(input: viewModel.quoteInput, revision: viewModel.draftVersion)) {
            guard !viewModel.foregroundReadsPaused, viewModel.quoteInput != nil,
                  (viewModel.quote?.expiresDate ?? .distantPast) <= Date() else { return }
            if editing {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            await viewModel.fetchQuote(mode: "fast")
        }
        .onChange(of: balanceKey) { _, _ in balanceRequest = nil }
        .onChange(of: hidden) { _, value in if value { balanceRequest = nil } }
        .task(id: !checkingBalance || viewModel.exploring ? nil : reloadBalance) {
            if checkingBalance && !viewModel.exploring { await loadBalance() }
            else { balance = nil }
        }
        .sheet(isPresented: $showingGas) { GasView() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !viewModel.exploring {
                reloadBalance += 1
                if !viewModel.reviewing && !viewModel.quoteLoading &&
                    (viewModel.quoteError != nil || (viewModel.quote?.expiresDate ?? .distantFuture) <= Date()) {
                    viewModel.refreshEstimate()
                }
            }
        }
        .sheet(isPresented: $showingPairs) {
            PairPicker(current: viewModel.pair, select: viewModel.selectPair)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $picker) { side in
            AssetPickerView(store: store, title: side == .send ? "You send" : "You receive",
                            selectedId: side == .send ? viewModel.fromId : viewModel.toId) { asset in
                if side == .send {
                    let to = AssetRegistry.sameID(asset.id, viewModel.toId) ? viewModel.fromId : viewModel.toId
                    viewModel.selectPair(SwapPair(fromId: asset.id, toId: to))
                } else {
                    let from = AssetRegistry.sameID(asset.id, viewModel.fromId) ? viewModel.toId : viewModel.fromId
                    viewModel.selectPair(SwapPair(fromId: from, toId: asset.id))
                }
            }
        }
        .sheet(isPresented: $viewModel.reviewing, onDismiss: {
            if let created {
                onOpenDeposit(created)
                self.created = nil
                viewModel.invalidate()
            }
            if viewModel.quote == nil {
                viewModel.refreshEstimate()
            }
        }) {
            ReviewView(viewModel: viewModel) { created = $0.localId }
        }
    }

    private struct QuoteKey: Equatable {
        let input: QuoteRequest?
        let revision: Int
    }

    private func sendPanel(_ asset: Asset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("You send").font(.manrope(15, bold: true))
                Spacer()
                if owner != nil && asset.walletSupported && !hidden {
                    Button {
                        balanceRequest = balanceKey
                        reloadBalance += 1
                    } label: {
                        let status = balance.map { Amounts.formatted($0.amount) } ?? (balanceFailed ? "Retry balance" : "Loading...")
                        Label(checkingBalance ? status : "Check balance", systemImage: "wallet.pass")
                            .font(.mono(12)).lineLimit(1).frame(minHeight: 44)
                    }.accessibilityHint("Shares your address with a public network provider")
                } else {
                    network(asset)
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    TextField("0.00", text: Binding(get: { viewModel.amount }, set: { input in
                        viewModel.amount = locale.decimalSeparator == "," ? input.replacingOccurrences(of: ",", with: ".") : input
                    }))
                    .focused($editing).keyboardType(.decimalPad).font(.display(38)).monospacedDigit()
                    .tracking(-1.5).minimumScaleFactor(0.5).frame(minHeight: 46)
                    .accessibilityLabel("Amount to send in \(asset.ticker)").accessibilityIdentifier("send-amount")
                    SwapDollarEstimate(asset: asset, amount: viewModel.inputError == nil ? viewModel.amount : nil)
                }
                token(asset, side: .send)
            }
            HStack(spacing: 9) {
                let presets = asset.kind == .stable ? ["10", "50", "100", "500"] : ["0.01", "0.05", "0.1", "1"]
                if let balance, balance.units > 0, checkingBalance {
                    ForEach([25, 50, 75, asset.isNative ? 90 : 100], id: \.self) { percent in
                        let units = balance.units * BigUInt(percent) / 100
                        preset(percent == 100 ? "Max" : "\(percent)%", amount: Amounts.fromUnits(String(units), decimals: balance.decimals))
                            .disabled(units == 0)
                    }
                } else {
                    ForEach(presets, id: \.self) { preset($0, amount: $0) }
                }
            }
            if checkingBalance, let balance, viewModel.inputError == nil, (try? balance.check(viewModel.amount, native: asset.isNative)) == nil {
                Text("Not enough balance for this amount and fees.").font(.footnote.bold()).foregroundStyle(Palette.danger)
            }
            if owner != nil && !hidden { network(asset) }
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 21).background(Palette.well)
    }

    private func receivePanel(_ asset: Asset) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("You receive").font(.manrope(15, bold: true))
                Spacer(); network(asset)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    if let quote = viewModel.quote {
                        Text(Amounts.formatted(quote.estimatedAmountOut, maxFrac: 8))
                            .font(.display(36)).monospacedDigit().tracking(-1.2)
                            .lineLimit(1).minimumScaleFactor(0.42)
                            .accessibilityLabel("Estimated receipt: \(quote.estimatedAmountOut) \(asset.ticker)")
                            .accessibilityIdentifier("estimated-receipt")
                    } else if viewModel.inputError == nil && viewModel.quoteError == nil {
                        Text("0.00").font(.display(36)).hidden().frame(maxWidth: 150)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10).fill(Palette.ink.opacity(0.08)).frame(height: 34)
                                ProgressView().tint(Palette.ink).accessibilityLabel("Fetching quote")
                            }
                    } else { Text("0.00").font(.display(36)).foregroundStyle(Palette.muted) }
                    SwapDollarEstimate(asset: asset, amount: viewModel.quote?.estimatedAmountOut)
                }
                Spacer(minLength: 0); token(asset, side: .receive)
            }
            if let quote = viewModel.quote, let from = viewModel.fromAsset,
               let rate = Amounts.rate(input: quote.amountIn, output: quote.estimatedAmountOut) {
                Text("1 \(from.ticker) ≈ \(rate) \(asset.ticker)").font(.manrope(13, bold: true))
                    .foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.75)
            } else { Text("Estimated output").font(.manrope(13, bold: true)).foregroundStyle(Palette.muted) }
        }
        .padding(.horizontal, 14).padding(.top, 23).padding(.bottom, 14).background(Palette.receive)
    }

    private func network(_ asset: Asset) -> some View {
        HStack(spacing: 6) {
            NetworkBadge(chainId: asset.chain, size: 18).accessibilityHidden(true)
            Text(asset.chainMeta.name).font(.manrope(13, bold: true)).foregroundStyle(Palette.muted)
        }
    }

    private func preset(_ label: String, amount: String) -> some View {
        Button { viewModel.amount = amount; editing = false } label: {
            Text(label).font(.manrope(14, bold: true)).monospacedDigit()
                .foregroundStyle(viewModel.amount == amount ? Palette.black : Palette.ink)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(viewModel.amount == amount ? Palette.gold : Palette.card, in: RoundedRectangle(cornerRadius: 10))
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func token(_ asset: Asset, side: Side) -> some View {
        Button { editing = false; picker = side } label: {
            HStack(spacing: 7) {
                TokenBadge(asset: asset, size: 32).accessibilityHidden(true)
                Text(asset.ticker).font(.display(18)).lineLimit(1).minimumScaleFactor(0.68)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .padding(.leading, 8).padding(.trailing, 12).frame(height: 48)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(Palette.line))
        }.buttonStyle(.plain).layoutPriority(1)
        .accessibilityLabel("Change \(side.rawValue) asset, \(asset.ticker) on \(asset.chainMeta.name)")
        .accessibilityIdentifier("pick-\(side.rawValue)")
    }

    private var pairControls: some View {
        let saved = store.savedPairs.contains(viewModel.pair)
        return HStack(spacing: 4) {
            Text("Swap").font(.display(28)).tracking(-1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { editing = false; viewModel.showingRadar = true } label: {
                Text("Meme Radar").lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 8).frame(minHeight: 44)
                    .background(Palette.receive, in: RoundedRectangle(cornerRadius: 12))
            }.accessibilityIdentifier("open-radar")
            Button { editing = false; showingPairs = true } label: {
                HStack(spacing: 6) {
                    Text("Pairs")
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Choose a swap pair")
            .accessibilityIdentifier("open-pairs")
            Button { store.togglePair(viewModel.pair) } label: {
                Image(systemName: saved ? "star.fill" : "star")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(saved ? Palette.favorite : Palette.ink)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(saved ? "Remove saved pair" : "Save this pair")
            .accessibilityIdentifier("save-pair")
            .sensoryFeedback(.selection, trigger: saved)
        }
        .font(.manrope(15, bold: true)).buttonStyle(.plain).padding(.leading, 5)
    }

    private var flipButton: some View {
        Button {
            editing = false
            viewModel.selectPair(SwapPair(fromId: viewModel.toId, toId: viewModel.fromId))
            withAnimation(reduced ? nil : .snappy(duration: 0.32)) { rotation += 180 }
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 19, weight: .bold))
                .rotationEffect(.degrees(rotation)).frame(width: 44, height: 44)
                .brutalCard(radius: 14, shadow: 1)
        }.buttonStyle(.plain).accessibilityLabel("Reverse swap").sensoryFeedback(.selection, trigger: rotation)
    }

    private func loadBalance() async {
        balance = nil; balanceFailed = false
        guard let asset = viewModel.fromAsset, asset.walletSupported, let owner else { return }
        do {
            let fetched = try await ChainRPC.balance(asset, owner: owner)
            if !Task.isCancelled { balance = fetched }
        } catch { if !Task.isCancelled { balanceFailed = true } }
    }
}

private struct PairPicker: View {
    let current: SwapPair
    let select: (SwapPair) -> Void
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss

    private let shortcuts = [
        SwapPair(fromId: "ethereum.eth", toId: "base.usdc"),
        SwapPair(fromId: "ethereum.eth", toId: "solana.sol"),
        SwapPair(fromId: "base.usdc", toId: "solana.usdc"),
        SwapPair(fromId: "solana.sol", toId: "ethereum.eth"),
        SwapPair(fromId: "bitcoin.btc", toId: "base.usdc")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !store.savedPairs.isEmpty {
                        Sticker(text: "SAVED", fill: Palette.yellow)
                        ForEach(store.savedPairs, id: \.self) { row($0) }
                    }
                    let picks = shortcuts.filter { !store.savedPairs.contains($0) }
                    if !picks.isEmpty {
                        Sticker(text: "QUICK PICKS", fill: Palette.cyan)
                        ForEach(picks, id: \.self) { row($0) }
                    }
                    Text("Tap the star to save a pair on this phone. Amounts and addresses aren't saved.")
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                }.padding(20)
            }
            .background(Palette.cream)
            .navigationTitle("Swap pairs").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }.foregroundStyle(Palette.ink).tint(Palette.ink)
    }

    @ViewBuilder private func row(_ pair: SwapPair) -> some View {
        if let from = store.asset(id: pair.fromId), let to = store.asset(id: pair.toId) {
            let saved = store.savedPairs.contains(pair)
            HStack(spacing: 6) {
                Button {
                    select(pair)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            AssetBadge(asset: from, size: 32)
                            AssetBadge(asset: to, size: 32)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(from.ticker) → \(to.ticker)").font(.display(17))
                            Text("\(from.chainMeta.name) → \(to.chainMeta.name)").font(.footnote.weight(.medium))
                            if from.custom || to.custom {
                                Text("\(from.id) → \(to.id)").font(.mono(11))
                            }
                        }.multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }
                .accessibilityIdentifier("pair-\(pair.fromId)-\(pair.toId)")
                .accessibilityAddTraits(current == pair ? .isSelected : [])
                Button { store.togglePair(pair) } label: {
                    Image(systemName: saved ? "star.fill" : "star").font(.title3.bold())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("\(saved ? "Unsave" : "Save") \(from.ticker) on \(from.chainMeta.name) to \(to.ticker) on \(to.chainMeta.name)")
            }
            .buttonStyle(.plain)
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 8)
            .brutalCard(fill: current == pair ? Palette.mint : Palette.surface, radius: 16, shadow: 3)
        }
    }
}
