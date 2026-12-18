import SwiftUI

struct MarketPulseView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var query: PulseQuery
    @State private var rows: [PulseReading] = []
    @State private var loading = true
    @State private var updated: Date?
    @State private var retry = 0
    @State private var alert: Asset?
    let engine: String
    let remember: (PulseQuery) -> Void
    let followUp: (String) -> Void

    init(query: PulseQuery, engine: String, remember: @escaping (PulseQuery) -> Void, followUp: @escaping (String) -> Void) {
        _query = State(initialValue: query)
        self.engine = engine
        self.remember = remember
        self.followUp = followUp
    }

    private struct LoadKey: Equatable {
        let assets: [Asset]
        let period: HistoryPeriod
        let attempt: Int
        let active: Bool
    }
    private var key: LoadKey { LoadKey(assets: query.assets, period: query.period, attempt: retry, active: scene == .active) }
    private var overview: Bool { query.assets.count > 2 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    controls
                    if loading {
                        HStack(spacing: 10) {
                            Image("SwappyThink").resizable().scaledToFit().frame(width: 66).accessibilityHidden(true)
                            ProgressView()
                            Text("Checking Coinbase prices...").font(.headline)
                        }
                        ForEach(query.assets) { asset in
                            HStack {
                                TokenBadge(asset: asset, size: 32)
                                Text(asset.ticker).font(.display(17))
                                Spacer()
                                Text("$0000.00").redacted(reason: .placeholder)
                            }.padding().brutalCard(fill: .white, shadow: 2)
                        }
                    } else {
                        HStack(spacing: 10) {
                            Image(rows.isEmpty ? "SwappyHelp" : "SwappyHello").resizable().scaledToFit()
                                .frame(width: 70).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(engine).font(.caption.bold()).foregroundStyle(Palette.muted)
                                Text(PulseReading.summary(query, readings: rows)).font(.system(.headline, design: .rounded))
                                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("pulse-summary")
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .brutalCard(fill: Palette.mint, radius: 21, shadow: 4)
                        if overview {
                            VStack(spacing: 0) {
                                ForEach(query.assets) { asset in
                                    if asset != query.assets.first { Divider().padding(.horizontal, 14) }
                                    Button { query.assets = [asset] } label: {
                                        row(asset).padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                    }.accessibilityIdentifier("pulse-\(asset.ticker)")
                                }
                            }.brutalCard(fill: .white, radius: 22, shadow: 4)
                        } else {
                            lensPicker
                            ForEach(query.assets) { asset in
                                VStack(alignment: .leading, spacing: 9) {
                                    row(asset)
                                    if let reading = reading(asset) {
                                        if query.single != nil {
                                            HistoryChart(points: reading.points, label: "\(asset.ticker) USD", format: { $0.price })
                                                .frame(height: 180)
                                        }
                                        HStack {
                                            Text("Low \(reading.low.price)")
                                            Spacer()
                                            Text("High \(reading.high.price)")
                                        }.font(.caption.bold()).foregroundStyle(Palette.muted)
                                    }
                                }.padding(15).brutalCard(fill: .white, radius: 20, shadow: 3)
                            }
                            Text(query.lens.explanation).font(.subheadline.weight(.medium))
                        }
                        if rows.count != query.assets.count {
                            Button { retry += 1 } label: {
                                Label("Retry missing prices", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                            }.buttonStyle(.brutal(fill: Palette.pink))
                        }
                        if let updated {
                            Text("Coinbase · \(updated.formatted(date: .omitted, time: .shortened)) · Sampled USD prices, not a swap quote.")
                                .font(.footnote.weight(.medium)).foregroundStyle(Palette.muted)
                        }
                    }
                    if let asset = query.single, let example = query.example {
                        HStack(spacing: 12) {
                            Button { alert = asset } label: { Label("Price alert", systemImage: "bell.fill").frame(maxWidth: .infinity) }
                                .buttonStyle(.brutal(fill: Palette.pink)).accessibilityIdentifier("pulse-alert")
                            Button { followUp(example) } label: { Text("Swap example").frame(maxWidth: .infinity) }
                                .buttonStyle(.brutal(fill: .white)).accessibilityIdentifier("pulse-swap")
                        }
                    }
                    if !overview {
                        ActionButton(title: "Ask a follow-up", symbol: "arrow.turn.up.left") { followUp("") }
                            .accessibilityIdentifier("pulse-follow-up")
                    }
                }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 28).frame(maxWidth: 580)
            }
            .background(Palette.cream)
            .navigationTitle(query.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close market pulse").accessibilityIdentifier("pulse-close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { retry += 1 } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh prices").disabled(loading)
                }
            }
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .onChange(of: query, initial: true) { _, value in remember(value) }
        .task(id: key) { await load(key) }
        .sheet(item: $alert) { asset in
            PriceAlertsView(initial: MarketPair(fromId: asset.id, toId: nil))
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if overview {
                Button { alert = query.assets[0] } label: {
                    Label("Price alerts", systemImage: "bell.fill").font(.display(16)).frame(minHeight: 44)
                }
            } else {
                Button { query = PulseQuery(period: query.period) } label: {
                    Label("All markets", systemImage: "chevron.left").font(.display(16)).frame(minHeight: 44)
                }.accessibilityIdentifier("pulse-all")
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach([HistoryPeriod.day, .week], id: \.self) { period in
                    segment(period.rawValue, selected: query.period == period) { query.period = period }
                }
            }.padding(3).brutalCard(fill: .white, radius: 24, shadow: 2)
        }
    }

    private var lensPicker: some View {
        HStack(spacing: 0) {
            ForEach(PulseLens.allCases, id: \.self) { lens in
                segment(lens.label, selected: lens == query.lens) { query.lens = lens }
                    .frame(maxWidth: .infinity)
            }
        }.padding(3).brutalCard(fill: .white, radius: 23, shadow: 2)
    }

    private func segment(_ label: String, selected: Bool, select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Text(label).font(.display(15)).lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(selected ? Palette.yellow : Palette.ink)
                .padding(.horizontal, 10).frame(minWidth: 56, minHeight: 44)
                .background(selected ? Palette.ink : .clear, in: Capsule()).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("pulse-\(label)")
    }

    private func reading(_ asset: Asset) -> PulseReading? { rows.first { $0.asset == asset } }

    private func row(_ asset: Asset) -> some View {
        HStack(spacing: 10) {
            TokenBadge(asset: asset, size: 34).accessibilityHidden(true)
            Text(asset.ticker).font(.display(18))
            if let row = reading(asset) {
                if query.single == nil {
                    Sparkline(points: row.points).frame(maxWidth: 90).frame(height: 35)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(row.last.price).font(.mono(15)).lineLimit(1).minimumScaleFactor(0.72)
                    ChangeBadge(text: row.value(overview ? .move : query.lens))
                }.layoutPriority(1)
            } else {
                Spacer()
                Text("Unavailable").font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
            }
            if overview { Image(systemName: "chevron.right").font(.footnote.bold()) }
        }.frame(minHeight: 44)
    }

    private func load(_ request: LoadKey) async {
        loading = true
        guard request.active else { return }
        while !Task.isCancelled {
            async let prices = try? MarketSnapshot.fetch()
            let histories = await withTaskGroup(of: (Asset, [ValuePoint]).self) { group in
                for asset in request.assets {
                    group.addTask {
                        let points = try? await PriceHistory.shared.series(for: asset, period: request.period)
                        return (asset, points ?? [])
                    }
                }
                var data: [Asset: [ValuePoint]] = [:]
                for await (asset, points) in group { data[asset] = points }
                return data
            }
            let snapshot = await prices
            guard !Task.isCancelled, request == key else { return }
            let now = Date()
            rows = request.assets.compactMap { asset in
                guard let point = snapshot?.reference(for: asset, now: now) else { return nil }
                return PulseReading(asset: asset, history: histories[asset] ?? [], current: point, period: request.period, now: now)
            }
            updated = snapshot?.checkedAt
            loading = false
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }
}
