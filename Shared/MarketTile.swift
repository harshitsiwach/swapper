import SwiftUI
import WidgetKit

struct PriceEntry: TimelineEntry {
    let date: Date
    let prices: [WidgetPrice]
    var stale = false
    var checkedAt: Date? { prices.contains { $0.display != nil } ? date : nil }

    // This second entry still appears if WidgetKit defers our next request.
    var timeline: [PriceEntry] {
        guard checkedAt != nil else { return [self] }
        return [self, PriceEntry(date: date.addingTimeInterval(1_800),
                                 prices: prices.map { WidgetPrice($0.market, rates: [:]) }, stale: true)]
    }
}

struct WidgetHeading: View {
    let title: String
    @Environment(\.widgetRenderingMode) private var rendering

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 11, weight: .heavy))
                .foregroundStyle(rendering == .fullColor ? Palette.black : .primary)
                .frame(width: 21, height: 21)
                .background(rendering == .fullColor ? Palette.gold : .clear, in: RoundedRectangle(cornerRadius: 7))
                .rotationEffect(.degrees(-6)).accessibilityHidden(true)
            Text("Swapper").font(.display(16)).tracking(-0.6)
            Spacer(minLength: 0)
            Text(title).font(.manrope(11, bold: true))
        }
    }
}

struct MarketTile: View {
    let prices: [WidgetPrice]
    let checkedAt: Date?
    let small: Bool
    var stale = false
    @Environment(\.widgetRenderingMode) private var rendering
    private var large: Bool { prices.count > 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetHeading(title: "USD")
            if small, let price = prices.first {
                tile(price)
            } else {
                let columns = large ? 2 : 3
                ForEach(0..<(large ? 3 : 1), id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(prices.dropFirst(row * columns).prefix(columns), id: \.market) { price in
                            Link(destination: price.market.url) { tile(price) }
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                if let checkedAt {
                    Text("Coinbase")
                    Spacer(minLength: 0)
                    Text(checkedAt, style: .time).monospacedDigit()
                } else {
                    Text(stale ? "Out of date. Tap to check." : "Open for prices")
                }
            }.font(.manrope(11, bold: true)).foregroundStyle(rendering == .fullColor ? Palette.muted : .secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(rendering == .fullColor ? Palette.ink : .primary)
        .padding(13)
        .widgetURL(prices.first?.market.url)
    }

    private func tile(_ price: WidgetPrice) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image("Token" + price.market.ticker).resizable().scaledToFit()
                    .frame(width: large || small ? 26 : 20, height: large || small ? 26 : 20)
                    .background(price.market == .solana ? Palette.black : Color.white, in: Circle())
                    .clipShape(Circle()).accessibilityHidden(true)
                Text(price.market.ticker).font(.manrope(13, bold: true))
            }
            Text(price.display ?? "Unavailable")
                .font(.display(large || small ? 22 : 16)).monospacedDigit().minimumScaleFactor(0.62)
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(rendering == .fullColor ? Palette.well : .primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct LockMarketTile: View {
    let price: WidgetPrice
    let checkedAt: Date?
    let inline: Bool

    var body: some View {
        let ticker = price.market.ticker
        Group {
            if inline {
                if let value = price.display, let checkedAt {
                    Text("\(ticker) \(value) at \(checkedAt, style: .time)")
                } else { Text("\(ticker) - open for price") }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Label("\(ticker) / USD", systemImage: "chart.line.uptrend.xyaxis").font(.caption.bold())
                    if let value = price.display, let checkedAt {
                        Text(value).font(.display(19)).monospacedDigit()
                        Text("Coinbase \(checkedAt, style: .time)").font(.caption2)
                    } else {
                        Text("Open for price").font(.headline)
                    }
                }.accessibilityElement(children: .combine)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .widgetURL(price.market.url)
    }
}
