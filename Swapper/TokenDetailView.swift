import SwiftUI

struct TokenDetailView: View {
    @EnvironmentObject private var market: MarketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    let asset: Asset
    let swap: (SwapPair) -> Void
    @State private var period = HistoryPeriod.day
    @State private var loaded: HistoryPeriod?
    @State private var history: [ValuePoint] = []
    @State private var alert = false
    @State private var attempt = 0

    private var price: ValuePoint? {
        market.failed ? nil : market.snapshot?.reference(for: asset)
    }

    private var points: [ValuePoint] {
        guard loaded == period, let last = history.last else { return [] }
        guard let price, price.date > last.date else { return history }
        return history + [price]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        TokenBadge(asset: asset, size: 48).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(asset.ticker).font(.display(26))
                            Text(asset.name).font(.subheadline.bold()).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        if asset.marketSymbol != nil {
                            let watching = market.watches(asset)
                            Button { market.toggleWatch(asset) } label: {
                                Image(systemName: watching ? "star.fill" : "star")
                                    .frame(width: 44, height: 44)
                                    .brutalCard(fill: watching ? Palette.yellow : Palette.surface, radius: 22, shadow: 2)
                            }.buttonStyle(.plain)
                                .accessibilityLabel(watching ? "Remove from watchlist" : "Add to watchlist")
                                .accessibilityIdentifier("toggle-watch")
                                .sensoryFeedback(.selection, trigger: watching)
                        }
                    }
                    if asset.marketSymbol != nil {
                        graph
                    } else {
                        Text("No verified USD market for this token. You can still request a Rift quote.")
                            .font(.subheadline.bold()).padding(16).brutalCard(fill: Palette.mint, shadow: 3)
                    }
                    HStack(spacing: 12) {
                        if asset.marketSymbol != nil {
                            Button { alert = true } label: {
                                Label("Alert", systemImage: "bell.fill").frame(maxWidth: .infinity)
                            }.buttonStyle(.brutal(fill: Palette.pink)).accessibilityIdentifier("token-alert")
                        }
                        Button {
                            dismiss()
                            swap(SwapPair(fromId: asset.id, toId: asset.id == "base.usdc" ? "ethereum.eth" : "base.usdc"))
                        } label: {
                            Label("Swap", systemImage: "arrow.left.arrow.right").frame(maxWidth: .infinity)
                        }.buttonStyle(.brutal(fill: Palette.yellow)).accessibilityIdentifier("token-swap")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            NetworkBadge(chainId: asset.chain, size: 24)
                            Text(asset.chainMeta.name).font(.headline)
                            Spacer()
                            Text(asset.isNative ? "Native" : "Token").font(.footnote.bold())
                        }
                        if let address = asset.address {
                            Text(asset.chain == "solana" ? "Mint" : "Contract").font(.caption.bold())
                            Text(address).font(.mono(13)).textSelection(.enabled)
                        }
                        Text("Swap starts on \(asset.chainMeta.name) with a blank amount.").font(.footnote)
                    }.padding(16).brutalCard(fill: Palette.mint, shadow: 3)
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }.background(Palette.cream)
                .navigationTitle("Token details").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
        .tint(Palette.ink)
        .sheet(isPresented: $alert) {
            PriceAlertsView(initial: MarketPair(fromId: asset.id, toId: nil)) { pair in
                dismiss()
                swap(pair)
            }
        }
    }

    private var graph: some View {
        let series = points
        return VStack(alignment: .leading, spacing: 8) {
            Text("USD REFERENCE").font(.mono(12))
            if let price {
                Text(price.price).font(.display(36)).lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityIdentifier("token-price")
            } else if market.loading {
                Text("$0,000.00").font(.display(36)).redacted(reason: .placeholder)
                    .accessibilityLabel("Checking reference price")
            } else {
                Button("Price unavailable. Retry") { Task { await market.refresh(force: true) } }
                    .frame(minHeight: 44).foregroundStyle(Palette.danger)
            }
            Group {
                if loaded != period {
                    RoundedRectangle(cornerRadius: 14).fill(Palette.ink.opacity(0.05))
                        .overlay { ProgressView("Loading \(period.rawValue) prices") }
                } else if series.isEmpty {
                    VStack(spacing: 12) {
                        Text("No recent \(period.rawValue) history.").font(.headline)
                        Button("Retry") { loaded = nil; attempt += 1 }.buttonStyle(.brutal(fill: Palette.cyan))
                    }.frame(maxWidth: .infinity)
                } else {
                    HistoryChart(points: series, label: "\(asset.ticker) price, \(period.rawValue)", format: { $0.price })
                        .id(period).transition(.opacity)
                }
            }
            .frame(height: 216)
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: loaded)
            HistoryPicker(period: $period)
            if let low = series.min(by: { $0.value < $1.value }), let high = series.max(by: { $0.value < $1.value }) {
                HStack {
                    extreme("LOW", low.price)
                    Spacer()
                    extreme("HIGH", high.price)
                }.padding(.top, 8)
            }
            Text("Coinbase samples in USD, not a swap quote.")
                .font(.caption.weight(.medium)).foregroundStyle(Palette.muted)
        }
        .padding(16).brutalCard(fill: Palette.surface, radius: 22, shadow: 4)
        .task(id: "\(period.rawValue)-\(attempt)-\(market.snapshot?.checkedAt.timeIntervalSince1970 ?? 0)") {
            let requested = period
            let values = try? await PriceHistory.shared.series(for: asset, period: requested)
            guard !Task.isCancelled, requested == period else { return }
            history = values ?? []
            loaded = requested
        }
    }

    private func extreme(_ label: String, _ price: String) -> some View {
        VStack(alignment: label == "LOW" ? .leading : .trailing, spacing: 3) {
            Text(label).font(.mono(11)).foregroundStyle(Palette.muted)
            Text(price).font(.mono(15)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct WatchlistEditor: View {
    @EnvironmentObject private var market: MarketStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Pick USD markets to follow. One price covers every supported network for that token.")
                        .font(.subheadline.weight(.medium))
                    ForEach(MarketPair.usdMarkets) { asset in
                        let selected = market.watches(asset)
                        Button { market.toggleWatch(asset) } label: {
                            HStack(spacing: 12) {
                                TokenBadge(asset: asset, size: 36).accessibilityHidden(true)
                                Text(asset.ticker).font(.display(18))
                                Text(asset.name).font(.caption.bold()).foregroundStyle(Palette.muted)
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.title2)
                            }.padding(12).brutalCard(fill: selected ? Palette.mint : Palette.surface, radius: 14, shadow: 3)
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("follow-\(asset.ticker)")
                    }
                }.padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }.background(Palette.cream)
                .navigationTitle("Edit watchlist").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }.tint(Palette.ink)
    }
}

struct MarketRow: View {
    @EnvironmentObject private var market: MarketStore
    let asset: Asset
    let open: () -> Void
    @State private var history: [ValuePoint] = []
    @State private var loading = true

    var body: some View {
        let price = market.failed ? nil : market.snapshot?.reference(for: asset)
        let change = history.first.flatMap { price?.change(from: $0) }
        Button(action: open) {
            HStack(spacing: 10) {
                TokenBadge(asset: asset, size: 38).accessibilityHidden(true)
                Text(asset.ticker).font(.display(17)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if !history.isEmpty, let price {
                    Sparkline(points: (history.last?.date ?? .distantPast) < price.date ? history + [price] : history)
                        .frame(maxWidth: 80).frame(height: 34)
                } else if loading {
                    Capsule().fill(Palette.ink.opacity(0.08)).frame(maxWidth: 76).frame(height: 12)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    if let price { Text(price.price).font(.mono(15)) }
                    else if market.loading { ProgressView().accessibilityLabel("Checking price") }
                    else { Text("Unavailable").font(.footnote.bold()) }
                    if let change { ChangeBadge(text: change) }
                    else { Text(loading ? "Checking..." : "No change data").font(.caption.bold()) }
                }.lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
                Image(systemName: "chevron.right").font(.caption.bold())
            }.frame(minHeight: 54).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("watch-\(asset.ticker)")
        .accessibilityHint("Open token details and price alerts")
        .task(id: market.snapshot?.checkedAt) {
            let values = try? await PriceHistory.shared.series(for: asset, period: .day)
            guard !Task.isCancelled else { return }
            history = values ?? []
            loading = false
        }
    }
}
