import SwiftUI

struct MarketIntelCard: View {
    let section: BoardSection
    let assets: [Asset]
    let attempt: Int
    @Environment(\.scenePhase) private var scene
    @State private var sample: IntelSample?
    @State private var loading = true
    @State private var retry = 0
    @State private var boardNews: Bool?

    private var symbol: String {
        switch section {
        case .sentiment: "gauge.with.dots.needle.33percent"
        case .trending: "flame.fill"
        case .volume: "chart.bar.fill"
        case .news: "newspaper.fill"
        case .ecosystem: "square.stack.3d.up.fill"
        }
    }

    private var accent: Color {
        switch section {
        case .sentiment: Palette.yellow
        case .trending: Palette.pink
        case .volume: Palette.cyan
        case .news: Palette.lime
        case .ecosystem: Palette.mint
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.headline).frame(width: 34, height: 34)
                    .brutalCard(fill: accent, radius: 11, shadow: 2).accessibilityHidden(true)
                Text(section.title).font(.display(20)).accessibilityAddTraits(.isHeader)
            }
            if loading {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Checking \(section.source)...").font(.subheadline)
                    ForEach([1.0, 0.72], id: \.self) { fraction in
                        GeometryReader { proxy in
                            Capsule().fill(Palette.ink.opacity(0.1)).frame(width: proxy.size.width * fraction)
                        }.frame(height: 12)
                    }
                }.frame(minHeight: 80)
            } else if let sample {
                switch sample.content {
                case .mood(let value): mood(value)
                case .trends(let items): trends(items)
                case .amounts(let values): amounts(values)
                case .news(let items, let missing):
                    headlines(items)
                    if let source = missing.first {
                        Text("\(source.rawValue) is unavailable. Showing the other feed.").font(.footnote).foregroundStyle(Palette.muted)
                    }
                }
                credit(sample.checked)
                if !sample.isComplete(section, assets: assets) {
                    Button("Retry missing data") { retry += 1 }.buttonStyle(.brutal(fill: Palette.cream))
                }
            } else {
                Text("Couldn't get recent data from \(section.source).").font(.subheadline)
                Button("Retry \(section.title.lowercased())") { retry += 1 }.buttonStyle(.brutal(fill: accent))
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .brutalCard(fill: section == .sentiment ? Palette.yellow : Palette.surface, radius: 22, shadow: 4)
            .onChange(of: assets) { _, _ in boardNews = nil }
            .task(id: [attempt, retry, scene == .active ? 1 : 0]) {
                guard scene == .active else { return }
                loading = true
                while !Task.isCancelled {
                    let value = await IntelClient.shared.load(section)
                    guard !Task.isCancelled else { return }
                    sample = value
                    loading = false
                    let interval = value?.secondsToRefresh(at: Date()) ?? IntelSample.lifetime
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                }
            }
    }

    private func mood(_ value: BitcoinMood) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(value.score)").font(.display(42)).accessibilityIdentifier("board-mood")
                Text("/100").font(.mono(16))
                Spacer()
                Text(value.label).font(.display(19))
            }
            GeometryReader { proxy in
                Capsule().fill(LinearGradient(colors: [Palette.pink, .white, Palette.lime], startPoint: .leading, endPoint: .trailing))
                    .frame(height: 14).overlay(Capsule().stroke(Palette.edge, lineWidth: 2))
                    .overlay(alignment: .leading) {
                        Circle().fill(.white).frame(width: 20, height: 20).overlay(Circle().stroke(Palette.edge, lineWidth: 3))
                            .offset(x: max(0, proxy.size.width - 20) * CGFloat(value.score) / 100)
                    }
            }.frame(height: 16).padding(.vertical, 3).accessibilityHidden(true)
            if let previous = value.previous {
                Text("Previous day: \(previous)/100").font(.subheadline.bold())
            }
            Text("Daily Fear & Greed Index for Bitcoin, not a signal to trade.").font(.footnote)
            Text("Published \(value.date.formatted(date: .abbreviated, time: .shortened))").font(.caption)
        }
    }

    private func trends(_ items: [SearchTrend]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Search interest over 24 hours, not price gains or swap availability.").font(.footnote).foregroundStyle(Palette.muted)
            ForEach(items) { coin in
                HStack(spacing: 10) {
                    Text("#\(coin.rank)").font(.mono(13)).frame(width: 34, height: 28)
                        .brutalCard(fill: coin.rank == 1 ? Palette.pink : Palette.cream, radius: 10, shadow: 1)
                    Text(verbatim: coin.name).font(.headline)
                    Spacer()
                    Text(verbatim: coin.symbol).font(.mono(14)).foregroundStyle(Palette.muted)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    private func amounts(_ values: [String: Decimal]) -> some View {
        let volume = section == .volume
        let keys = volume ? assets.map(\.ticker) : IntelFigures.networks
        let complete = keys.allSatisfy { values[$0] != nil }
        let maximum = keys.compactMap { values[$0] }.max()
        return VStack(alignment: .leading, spacing: 12) {
            Text(volume ? "24-hour trading volume in USD, regardless of the price window."
                 : "Total value locked in DeFi on six networks. TVL can change with asset prices.")
                .font(.footnote).foregroundStyle(Palette.muted)
            ForEach(keys, id: \.self) { key in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(key == "BSC" ? "BNB Chain" : key).font(.display(16))
                        Spacer()
                        Text(values[key].map(IntelFigures.dollars) ?? "Unavailable").font(.mono(15))
                    }
                    if complete, let maximum, let value = values[key] {
                        GeometryReader { proxy in
                            let ratio = NSDecimalNumber(decimal: value / maximum).doubleValue
                            Capsule().fill(Palette.cream).overlay(alignment: .leading) {
                                Capsule().fill(volume ? Palette.cyan : Palette.lime).frame(width: proxy.size.width * ratio)
                            }.overlay(Capsule().stroke(Palette.edge, lineWidth: 1.5))
                        }.frame(height: 10).accessibilityHidden(true)
                    }
                }.accessibilityElement(children: .combine)
            }
            if !complete { Text("Missing values. Comparison hidden.").font(.footnote).foregroundStyle(Palette.muted) }
        }
    }

    private func credit(_ date: Date) -> some View {
        let destination: String? = switch section {
        case .sentiment: "https://alternative.me/crypto/fear-and-greed-index/"
        case .trending, .volume: "https://www.coingecko.com/en/api"
        case .ecosystem: "https://defillama.com/chains"
        case .news: nil
        }
        return HStack {
            if let destination, let url = URL(string: destination) {
                Link(destination: url) {
                    Text(section.source == "CoinGecko" ? "Data powered by CoinGecko" : section.source)
                        .underline().frame(minHeight: 44)
                }
            }
            Spacer(minLength: 4)
            Text("Checked \(date.formatted(date: .omitted, time: .shortened))").foregroundStyle(Palette.muted)
        }.font(.caption.bold())
    }

    @ViewBuilder private func headlines(_ items: [MarketHeadline]) -> some View {
        let onBoard = boardNews ?? (assets.count < 3)
        let stories = onBoard ? items.filter { $0.mentions(assets) } : items
        BoardChoices(labels: ["All news", "On this board"], selected: onBoard ? 1 : 0) { boardNews = $0 == 1 }
        if stories.isEmpty {
            Text(onBoard ? "No recent titles mention these markets. Try All news." : "No recent headlines in the last 72 hours.")
                .font(.subheadline).foregroundStyle(Palette.muted)
        }
        ForEach(stories.prefix(5)) { story in
            Divider()
            Link(destination: story.url) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: story.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: [story.source.rawValue, story.author, story.published.formatted(date: .abbreviated, time: .shortened)]
                            .compactMap { $0 }.joined(separator: " / ")).font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.subheadline.bold())
                }.frame(minHeight: 48).multilineTextAlignment(.leading).contentShape(Rectangle())
            }
        }
    }
}
