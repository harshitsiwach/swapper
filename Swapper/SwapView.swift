import SwiftUI

// Main swap screen: hero, swap card, live quote flow, safety note.

struct SwapView: View {
    @ObservedObject var viewModel: SwapViewModel
    var onOpenDeposit: (String) -> Void

    @State private var showFromPicker: Bool = false
    @State private var showToPicker: Bool = false
    @State private var showReview: Bool = false
    @State private var flipDegrees: Double = 0

    private var store: GameStore { viewModel.store }

    private var debounceKey: String {
        "\(viewModel.fromId)|\(viewModel.toId)|\(viewModel.amount)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Marquee()
                hero
                swapCard
                safetyNote
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 28)
        }
        .background(Palette.cream)
        .navigationTitle("Swap")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: debounceKey) {
            guard Amounts.isValid(viewModel.amount), !viewModel.sameAssetError() else { return }
            try? await Task.sleep(nanoseconds: 650_000_000)
            if Task.isCancelled { return }
            await viewModel.fetchQuote(mode: "fast")
        }
        .sheet(isPresented: $showFromPicker) {
            AssetPickerView(store: store, title: "You send — pick a fighter",
                            selectedId: viewModel.fromId) { asset in
                if asset.id.lowercased() == viewModel.toId.lowercased() {
                    viewModel.toId = viewModel.fromId
                }
                viewModel.fromId = asset.id
                viewModel.quote = nil
                viewModel.quoteError = nil
            }
        }
        .sheet(isPresented: $showToPicker) {
            AssetPickerView(store: store, title: "You receive — pick a prize",
                            selectedId: viewModel.toId) { asset in
                if asset.id.lowercased() == viewModel.fromId.lowercased() {
                    viewModel.fromId = viewModel.toId
                }
                viewModel.toId = asset.id
                viewModel.quote = nil
                viewModel.quoteError = nil
            }
        }
        .sheet(isPresented: $showReview) {
            if viewModel.quote != nil {
                ReviewView(viewModel: viewModel) { local in
                    onOpenDeposit(local.localId)
                }
                .presentationDetents([.large])
            }
        }
    }

    // MARK: hero

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Text("SWAP ANYTHING.\nANYWHERE.")
                    .font(.display(40))
                    .foregroundColor(Palette.ink)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .shadow(color: Palette.cyan, radius: 0, x: 4, y: 4)
                VStack {
                    HStack {
                        TokenBadge(asset: store.asset(id: "solana.sol"), size: 52)
                            .offset(x: -118, y: -6)
                            .rotationEffect(.degrees(-8))
                        Spacer()
                        TokenBadge(asset: store.asset(id: "bitcoin.btc"), size: 48)
                            .offset(x: 112, y: 10)
                            .rotationEffect(.degrees(7))
                    }
                    Spacer()
                    HStack {
                        TokenBadge(asset: store.asset(id: "ethereum.eth"), size: 46)
                            .offset(x: -104, y: 4)
                        Spacer()
                        TokenBadge(asset: store.asset(id: "base.usdc"), size: 46)
                            .offset(x: 104, y: -2)
                    }
                }
                .frame(height: 118)
            }
            .frame(height: 118)

            Text("One quest, every chain. Get a live quote across 30+ venues, send one deposit, and Rift's execution engine delivers — BTC to stocks, stables to vaults, Solana to Base.")
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundColor(Palette.ink.opacity(0.85))

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Palette.ink, Palette.yellow, Palette.ink, Palette.yellow],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .frame(width: 220, height: 12)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.ink, lineWidth: 3))
        }
        .padding(.top, 6)
    }

    // MARK: swap card

    private var swapCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            fieldLabel("YOU SEND", fill: Palette.orange, foreground: .white)
            assetField(asset: viewModel.fromAsset, isFrom: true) {
                showFromPicker = true
            }

            HStack(spacing: 8) {
                ForEach(["0.01", "0.1", "1", "10", "100"], id: \.self) { preset in
                    Button(preset) { viewModel.amount = preset }
                        .font(.mono(13))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.white)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Palette.ink, lineWidth: 2))
                        .shadow(color: Palette.ink, radius: 0, x: 2, y: 2)
                }
            }

            flipRow

            fieldLabel("YOU RECEIVE ≈", fill: Palette.lime, foreground: Palette.ink)
            assetField(asset: viewModel.toAsset, isFrom: false) {
                showToPicker = true
            }

            walletStrip

            QuoteFlowView(viewModel: viewModel) {
                showReview = true
            }
        }
        .padding(18)
        .brutalCard(radius: 22, shadow: 8)
    }

    private func fieldLabel(_ text: String, fill: Color, foreground: Color) -> some View {
        HStack {
            Sticker(text: text, fill: fill, foreground: foreground)
            Spacer()
        }
    }

    private func assetField(asset: Asset?, isFrom: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 10) {
                    TokenBadge(asset: asset, size: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(asset?.ticker ?? "—")
                                .font(.display(20))
                                .foregroundColor(Palette.ink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .black))
                                .foregroundColor(Palette.ink)
                        }
                        HStack(spacing: 4) {
                            NetworkBadge(chainId: asset?.chain ?? "", size: 16)
                            Text(asset?.chainMeta.name ?? "")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Palette.muted)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFrom ? "Choose token to send" : "Choose token to receive")

            Spacer()

            if isFrom {
                TextField("0.0", text: Binding(
                    get: { viewModel.amount },
                    set: { viewModel.amount = Amounts.sanitize($0) }
                ))
                .font(.mono(26))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 170)
                .accessibilityLabel("Amount to send")
            } else {
                Text(viewModel.quoteLoading ? "…" : Amounts.formatted(viewModel.quote?.estimatedAmountOut, maxFrac: 8))
                    .font(.mono(20))
                    .foregroundColor(viewModel.quote?.estimatedAmountOut == nil ? Palette.muted : Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel("Estimated amount to receive")
            }
        }
        .padding(12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ink, lineWidth: 3))
        .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
    }

    private var flipRow: some View {
        HStack {
            Spacer()
            Button {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) {
                    flipDegrees += 180
                }
                let from = viewModel.fromId
                viewModel.fromId = viewModel.toId
                viewModel.toId = from
                viewModel.quote = nil
                viewModel.quoteError = nil
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 20, weight: .black))
                    .foregroundColor(.white)
                    .frame(width: 54, height: 54)
                    .background(Palette.pink)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Palette.ink, lineWidth: 3.5))
                    .shadow(color: Palette.ink, radius: 0, x: 3, y: 3)
                    .rotationEffect(.degrees(flipDegrees))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Flip swap direction")
            Spacer()
        }
        .offset(y: -2)
    }

    private var walletStrip: some View {
        let chainName = viewModel.fromAsset?.chainMeta.name ?? ""
        return HStack(spacing: 10) {
            Image(systemName: "wallet.pass")
                .font(.system(size: 18, weight: .bold))
            Text("Deposits are guided on mobile: after creating the order, Swapper shows a deposit address + QR and you send from your \(chainName) wallet app (MetaMask, Phantom, exchange…). Tracking starts automatically.")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.ink.opacity(0.85))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xFFFBE9))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Palette.ink, style: StrokeStyle(lineWidth: 3, dash: [7, 5])))
    }

    private var safetyNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("★").font(.system(size: 18, weight: .black)).foregroundColor(Palette.pink)
            Text("House rules: Swapper never asks for your seed phrase or private key — your wallet signs, keys stay yours. Deposits are irreversible, and quotes re-price at execution (there is no slippage knob).")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.ink.opacity(0.85))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: 0xFFF1F8))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Palette.pink, style: StrokeStyle(lineWidth: 2.5, dash: [6, 5])))
    }
}

// MARK: - Marquee

private struct Marquee: View {
    @State private var phase: CGFloat = 0

    private let items = [
        "SWAP ANYTHING", "ANY CHAIN", "30+ VENUES", "ZERO ADDED FEES",
        "BITCOIN ⇄ SOLANA", "STOCKS ⇄ STABLES", "VAULTS IN ONE CLICK",
        "NO BRIDGES TO BABYSIT", "SWAPPER ★",
    ]

    var body: some View {
        GeometryReader { geo in
            let text = items.map { "\($0) ✦ " }.joined()
            ZStack {
                Rectangle().fill(Palette.ink)
                Text(text)
                    .font(.display(13))
                    .foregroundColor(Palette.yellow)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: geo.size.width * 2, alignment: .leading)
                    .offset(x: phase)
            }
        }
        .frame(height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 0, style: .continuous))
        .offset(x: -18)
        .padding(.trailing, -36)
        .onAppear {
            phase = 0
            withAnimation(.linear(duration: 22).repeatForever(autoreverses: false)) {
                phase = -520
            }
        }
        .accessibilityHidden(true)
    }
}
