import SwiftUI
import WidgetKit

struct MarketTile: View {
    let prices: [WidgetPrice]
    let checkedAt: Date?
    let small: Bool
    @Environment(\.widgetRenderingMode) private var rendering
    private let ink = Color(red: 0.1, green: 0.1, blue: 0.11)

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Swapper").font(.system(size: 17, weight: .black, design: .rounded)).italic()
                Spacer(minLength: 0)
                Text("USD").font(.system(size: 10, weight: .black, design: .monospaced))
                    .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
                    .background(ink, in: Capsule())
            }
            if small, let price = prices.first {
                tile(price, small: true)
            } else {
                HStack(spacing: 6) {
                    ForEach(prices, id: \.market) { price in
                        Link(destination: price.market.url) { tile(price, small: false) }
                    }
                }
            }
            HStack(spacing: 4) {
                if let checkedAt {
                    Text("Coinbase")
                    Spacer(minLength: 0)
                    Text(checkedAt, style: .time)
                } else {
                    Text("Open for prices")
                }
            }.font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(rendering == .fullColor ? ink : Color.primary)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .widgetURL(prices.first?.market.url)
    }

    private func tile(_ price: WidgetPrice, small: Bool) -> some View {
        VStack(spacing: 3) {
            Image("Token" + price.market.ticker).resizable().scaledToFit()
                .frame(width: small ? 29 : 25, height: small ? 29 : 25)
                .background(price.market == .solana ? ink : Color.white, in: Circle())
                .clipShape(Circle()).accessibilityHidden(true)
            Text(price.market.ticker).font(.system(size: 12, weight: .bold, design: .monospaced))
            Text(price.display ?? "Unavailable")
                .font(.system(size: small ? 21 : 16, weight: .black, design: .rounded))
                .minimumScaleFactor(0.55)
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(rendering == .fullColor ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(ink, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }
}
