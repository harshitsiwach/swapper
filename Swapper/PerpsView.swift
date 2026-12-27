import BigInt
import SwiftUI
import UIKit

func perpStamp(_ time: Int, date: Bool = false) -> String {
    Date(timeIntervalSince1970: TimeInterval(time) / 1000)
        .formatted(date: date ? .abbreviated : .omitted, time: date ? .shortened : .standard)
}

struct PerpCoin: View {
    let coin: String
    var size: CGFloat = 28

    // Each crop references the same local image. Match exact symbols, not network-specific market IDs.
    static let icons: [String: CGImage] = {
        guard let data = NSDataAsset(name: "PerpCoins")?.data, let sheet = UIImage(data: data)?.cgImage,
              let symbols = NSDataAsset(name: "PerpSymbols")?.data else { return [:] }
        let rows = String(decoding: symbols, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { $0.split(separator: " ") }
        guard let columns = rows.first?.count, columns > 0 else { return [:] }
        let side = sheet.width / columns
        guard columns * side == sheet.width, rows.count * side == sheet.height else { return [:] }
        var icons = [String: CGImage]()
        for (y, row) in rows.enumerated() {
            for (x, symbol) in row.enumerated() {
                icons[String(symbol)] = sheet.cropping(to: CGRect(x: x * side, y: y * side, width: side, height: side))
            }
        }
        return icons
    }()

    var body: some View {
        Group {
            if let mark = Self.icons[coin] {
                Image(decorative: mark, scale: 1).resizable()
            } else {
                Text(String(coin.prefix(2))).font(.mono(size * 0.38)).foregroundStyle(Palette.card)
            }
        }
        .frame(width: size, height: size).background(Palette.ink).clipShape(Circle())
        .overlay(Circle().strokeBorder(Palette.edge, lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

extension View {
    func withPerpCoin(_ coin: String, alignment: VerticalAlignment = .center) -> some View {
        HStack(alignment: alignment, spacing: 8) {
            PerpCoin(coin: coin)
            self
        }
    }
}

struct PerpCard<Content: View>: View {
    var fill: Color = Palette.surface
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 13, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .brutalCard(fill: fill, radius: 22, shadow: 4)
    }
}

struct PerpFact: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) { self.label = label; self.value = value }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Palette.muted)
            Spacer(minLength: 0)
            Text(value).font(.mono(14)).multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }
}

struct PerpButton: View {
    let title: String
    let id: String
    let color: Color
    let action: () -> Void

    init(_ title: String, _ id: String, _ color: Color = Palette.cyan, action: @escaping () -> Void) {
        self.title = title
        self.id = id
        self.color = color
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(BrutalButtonStyle(fill: color, fontSize: 17)).accessibilityIdentifier(id)
    }
}

struct PerpSheet<Content: View>: View {
    let title: String
    let cancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(title).font(.display(24)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: cancel) {
                        Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                    }.accessibilityLabel("Cancel review").accessibilityIdentifier("perp-cancel")
                }
                content()
                PerpButton("Go back", "perp-back", Palette.surface, action: cancel)
            }
            .padding(22).frame(maxWidth: 540).frame(maxWidth: .infinity)
        }
        .presentationBackground(Palette.cream).presentationDragIndicator(.visible)
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
    }
}

struct PerpsView: View {
    @Environment(\.scenePhase) private var scene
    @State private var mode: PerpMode
    @State private var selected: String

    init(_ mode: PerpMode = .paper, coin: String = "BTC") {
        _mode = State(initialValue: mode)
        _selected = State(initialValue: coin)
    }

    var body: some View {
        ZStack {
            PaperBackground().ignoresSafeArea()
            if scene == .active {
                PerpScreen(mode: $mode, selected: $selected).id(mode)
            }
        }
        .foregroundStyle(Palette.ink).tint(Palette.ink).buttonStyle(.plain)
    }
}

private struct PerpScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Binding private var mode: PerpMode
    @Binding private var selected: String
    @StateObject private var desk: PerpDesk
    @State private var now = perpNow()
    @State private var refresh = 0
    @State private var walletBusy = false
    @State private var liveAllowed: Bool?
    @State private var choosing = false
    private var coin: String { desk.pilot?.plan.coin ?? selected }
    private var locked: Bool { walletBusy || desk.filling != nil }
    private var permitted: Bool { mode != .live || liveAllowed == true }
    private var prices: PerpSnapshot? {
        guard let s = desk.prices, s.row.coin == coin, s.row.net == mode.network, s.fresh(now) else { return nil }
        return s
    }

    init(mode: Binding<PerpMode>, selected: Binding<String>) {
        _mode = mode
        _selected = selected
        _desk = StateObject(wrappedValue: PerpDesk.open(mode.wrappedValue))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                }.accessibilityLabel("Close Perps").accessibilityIdentifier("perp-close").disabled(locked)
                VStack(alignment: .leading, spacing: 0) {
                    Text("HYPERLIQUID").font(.mono(11)).tracking(1)
                    Text(mode == .autopilot ? "Swappy Autopilot" : "Perps")
                        .font(.display(25)).minimumScaleFactor(0.76).lineLimit(1).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                Image("SwappyReady").resizable().scaledToFit().frame(width: 54).accessibilityHidden(true)
                Button { refresh += 1 } label: {
                    Image(systemName: "arrow.clockwise").font(.headline).frame(width: 44, height: 44)
                }.accessibilityLabel("Refresh Perps").accessibilityIdentifier("perp-refresh").disabled(locked)
            }
            SwappyTabs(labels: PerpMode.allCases.map(\.rawValue), selected: PerpMode.allCases.firstIndex(of: mode), prefix: "perp-mode") {
                change(PerpMode.allCases[$0])
            }.disabled(locked)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !permitted {
                        if liveAllowed == nil { ProgressView("Checking live availability...") }
                        else {
                            PerpCard {
                                Sticker(text: "MAINNET", fill: Palette.pink)
                                Text("Live trading locked").font(.display(23)).accessibilityIdentifier("perp-locked")
                                Text("Real-money orders are off on this build. Paper uses mainnet prices. Privy testnet uses separate test funds.")
                                PerpButton("Try testnet", "perp-try-testnet") { change(.testnet) }
                            }
                        }
                    } else {
                        market
                        if let problem = desk.storageError {
                            PerpCard { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.danger) }
                        } else {
                            switch mode {
                            case .paper:
                                PaperPerpView(desk: desk, selected: $selected, prices: prices, now: now)
                            case .autopilot:
                                PilotView(desk: desk, selected: $selected, prices: prices, now: now)
                            case .live, .testnet:
                                PerpWalletView(desk: desk, locked: $walletBusy, coin: coin, prices: prices, now: now)
                                    .id(coin)
                            }
                        }
                    }
                }
                .padding(.horizontal, 5).padding(.top, 6).padding(.bottom, 30).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal, 14).frame(maxWidth: 580).frame(maxWidth: .infinity)
        .interactiveDismissDisabled(locked)
        .sheet(isPresented: $choosing) {
            PerpMarkets(prices: prices, wallet: mode.wallet, selected: $selected)
        }
        .task(id: refresh) {
            guard mode == .live else { return }
            guard !desk.fixture, Hyperliquid.liveOrigin != nil else { liveAllowed = false; return }
            while !Task.isCancelled {
                let allowed = (try? await Hyperliquid().released(.mainnet)) == true
                guard !Task.isCancelled else { return }
                liveAllowed = allowed
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: permitted ? "\(coin)-\(refresh)" : nil) {
            if permitted { await desk.watch(coin) }
        }
        .task {
            while !Task.isCancelled {
                now = perpNow()
                if let data = desk.prices, !data.fresh(now) { desk.pauseForGap() }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        .onDisappear { desk.leave() }
    }

    private func change(_ next: PerpMode) {
        guard !locked, mode != next else { return }
        if next.wallet, !perpWalletCoins.contains(selected) { selected = "BTC" }
        mode = next
    }

    private var market: some View {
        PerpCard {
            HStack {
                Button { choosing = true } label: {
                    HStack(spacing: 6) {
                        PerpCoin(coin: coin)
                        Text("\(coin)-PERP").font(.display(19)).minimumScaleFactor(0.75)
                        if desk.pilot == nil { Image(systemName: "chevron.down").font(.subheadline.bold()) }
                    }.padding(.horizontal, 10).frame(minHeight: 44).brutalCard(fill: Palette.mint, radius: 14, shadow: 2)
                }.disabled(locked || desk.pilot != nil).accessibilityIdentifier("perp-coin")
                Spacer(minLength: 4)
                Sticker(text: mode == .live ? "REAL FUNDS" : mode == .testnet ? "TEST FUNDS" : "PAPER ONLY",
                        fill: mode == .live ? Palette.pink : Palette.lime).fixedSize()
            }
            if let s = prices {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.row.mark.perpPrice).font(.display(29)).minimumScaleFactor(0.72).lineLimit(1)
                        .accessibilityIdentifier("perp-mark")
                    Spacer(minLength: 4)
                    Text((s.row.mark - s.row.previous).perpPercent(of: s.row.previous) + " / 24h")
                        .font(.mono(13)).foregroundStyle(s.row.mark < s.row.previous ? Palette.danger : Palette.ink)
                }
                Text("\(desk.fixture ? "Sample" : "Mark") \(perpStamp(s.row.checked))  /  Funding \(s.row.fundingLabel) hourly")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Palette.muted)
                if mode == .autopilot {
                    DisclosureGroup {
                        VStack(spacing: 12) { charts(s) }
                    } label: {
                        Label("Chart and order book", systemImage: "chart.xyaxis.line")
                            .font(.headline).frame(minHeight: 44)
                    }
                } else { charts(s) }
            } else {
                if let message = desk.error { Text(message).foregroundStyle(Palette.danger) }
                else { ProgressView("Checking prices and depth...").frame(minHeight: 60) }
                PerpButton("Refresh prices", "perp-retry", Palette.yellow) { refresh += 1 }.disabled(locked)
            }
        }
    }

    @ViewBuilder private func charts(_ snapshot: PerpSnapshot) -> some View {
        PerpChart(feed: desk.feed, coin: coin, net: mode.network, refresh: refresh)
        PerpOrderBook(prices: snapshot)
    }
}

private struct PerpMarkets: View {
    @Environment(\.dismiss) private var dismiss
    let prices: PerpSnapshot?
    let wallet: Bool
    @Binding var selected: String
    @State private var query = ""
    private var matches: [String] {
        let all = wallet ? perpWalletCoins : prices?.markets.values.sorted { $0.volume > $1.volume }.map(\.coin) ?? perpWalletCoins + ["HYPE"]
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { text.isEmpty || $0.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        NavigationStack {
            List(matches, id: \.self) { name in
                Button {
                    selected = name
                    dismiss()
                } label: {
                    HStack {
                        PerpCoin(coin: name, size: 32)
                        Text(name).font(.display(18)).minimumScaleFactor(0.8)
                        if name == selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                        Spacer()
                        if let row = prices?.markets[name] { Text(row.mark.perpPrice).font(.mono(15)) }
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("perp-choose-\(name)")
                    .accessibilityAddTraits(name == selected ? .isSelected : [])
            }
            .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
            .searchable(text: $query, prompt: "Search markets")
            .navigationTitle("Choose a contract").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }.tint(Palette.ink)
    }
}

private struct PerpOrderBook: View {
    let prices: PerpSnapshot
    var body: some View {
        DisclosureGroup {
            VStack(spacing: 9) {
                ForEach([true, false], id: \.self) { bids in
                    Divider()
                    PerpFact(bids ? "Bid price" : "Ask price", "Size / \(prices.row.coin)")
                    ForEach(Array((bids ? prices.depth.bids : prices.depth.asks).prefix(5)), id: \.price) { level in
                        PerpFact("$" + level.price.perpString, level.size.perpString)
                    }
                }
                Divider()
                PerpFact("Oracle", prices.row.oracle.perpPrice)
                PerpFact("24h volume", prices.row.volume.perpUSD)
                PerpFact("Open interest", (prices.row.interest * prices.row.mark / perpScale).perpUSD)
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bid \(prices.depth.bids[0].price.perpPrice)")
                    Text("Ask \(prices.depth.asks[0].price.perpPrice)")
                }.font(.mono(13))
                Spacer()
                Text("Order book").font(.display(15))
            }.frame(minHeight: 44)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .brutalCard(fill: Palette.cream, radius: 14, shadow: 2)
    }
}

private struct PerpChart: View {
    let feed: PerpFeed
    let coin: String
    let net: PerpNet
    let refresh: Int
    @State private var interval = PerpInterval.quarter
    @State private var candles: [PerpCandle]?

    var body: some View {
        Group {
            if let candles, let low = candles.map(\.low).min(), let high = candles.map(\.high).max() {
                Canvas { context, size in
                    let span = max(1, high - low)
                    let step = size.width / CGFloat(candles.count)
                    func y(_ amount: BigInt) -> CGFloat {
                        size.height * CGFloat(Int((high - amount) * 100_000 / span)) / 100_000
                    }
                    for index in 1...3 {
                        let y = size.height * CGFloat(index) / 4
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Palette.muted.opacity(0.18)))
                    }
                    for (i, bar) in candles.enumerated() {
                        let x = step * (CGFloat(i) + 0.5)
                        let top = y(max(bar.open, bar.close)), bottom = y(min(bar.open, bar.close))
                        let wick = CGRect(x: x - 0.5, y: y(bar.high), width: 1, height: y(bar.low) - y(bar.high))
                        let body = CGRect(x: x - step * 0.34, y: top, width: step * 0.68, height: max(1.5, bottom - top))
                        context.fill(Path(wick), with: .color(Palette.ink))
                        context.fill(Path(body), with: .color(bar.close >= bar.open ? Palette.ink : Palette.danger))
                    }
                }
                .padding(7).frame(height: 126).background(Palette.cream, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("\(candles.count) candles at \(interval.rawValue). High \(high.perpPrice), low \(low.perpPrice).")
                HStack {
                    Text("Low \(low.perpPrice)")
                    Spacer()
                    Text("High \(high.perpPrice)")
                }.font(.mono(12))
            } else if candles == nil {
                ProgressView("Loading candles...").frame(maxWidth: .infinity, minHeight: 126)
            } else {
                Text("Chart unavailable. Refresh or choose another interval.").font(.subheadline).frame(minHeight: 72)
            }
        }
        SwappyTabs(labels: PerpInterval.allCases.map(\.rawValue), selected: PerpInterval.allCases.firstIndex(of: interval), prefix: "perp-chart") {
            interval = PerpInterval.allCases[$0]
        }
        .task(id: "\(coin)-\(interval.rawValue)-\(refresh)") {
            candles = nil
            while !Task.isCancelled {
                let bars = try? await feed.candles(net, coin: coin, interval: interval, count: 52, end: perpNow())
                guard !Task.isCancelled else { return }
                candles = bars ?? []
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}
