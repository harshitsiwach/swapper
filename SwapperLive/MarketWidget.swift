import AppIntents
import SwiftUI
import WidgetKit

extension WidgetMarket: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "USD market"
    static var caseDisplayRepresentations: [WidgetMarket: DisplayRepresentation] = [
        .bitcoin: "BTC", .ether: "ETH", .solana: "SOL", .usdc: "USDC", .tether: "USDT",
        .paypal: "PYUSD", .bnb: "BNB", .polygon: "POL", .plasma: "XPL", .hype: "HYPE", .jito: "JitoSOL"
    ]
}

struct MarketConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Favourite prices"
    static var description = IntentDescription("Choose one, three or six USD reference prices.")

    @Parameter(title: "Market", default: .bitcoin) var market: WidgetMarket
    @Parameter(title: "Second market", default: .ether) var second: WidgetMarket
    @Parameter(title: "Third market", default: .solana) var third: WidgetMarket
    @Parameter(title: "Fourth market", default: .bnb) var fourth: WidgetMarket
    @Parameter(title: "Fifth market", default: .polygon) var fifth: WidgetMarket
    @Parameter(title: "Sixth market", default: .usdc) var sixth: WidgetMarket

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemLarge) {
            Summary {
                \.$market
                \.$second
                \.$third
                \.$fourth
                \.$fifth
                \.$sixth
            }
        } otherwise: {
            When(widgetFamily: .equalTo, .systemMedium) {
                Summary {
                    \.$market
                    \.$second
                    \.$third
                }
            } otherwise: { Summary { \.$market } }
        }
    }

    func selection(_ family: WidgetFamily) -> [WidgetMarket] {
        let count = family == .systemLarge ? 6 : family == .systemMedium ? 3 : 1
        return WidgetMarket.selection(Array([market, second, third, fourth, fifth, sixth].prefix(count)), count: count)
    }
}

private struct PriceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PriceEntry {
        PriceEntry(date: .now, prices: MarketConfiguration().selection(context.family).map { WidgetPrice($0, rates: [:]) })
    }

    func snapshot(for configuration: MarketConfiguration, in context: Context) async -> PriceEntry {
        await load(configuration, family: context.family)
    }

    func timeline(for configuration: MarketConfiguration, in context: Context) async -> Timeline<PriceEntry> {
        let entry = await load(configuration, family: context.family)
        return Timeline(entries: entry.timeline, policy: .after(entry.date.addingTimeInterval(900)))
    }

    private func load(_ configuration: MarketConfiguration, family: WidgetFamily) async -> PriceEntry {
        let checked = Date()
        let rates = (try? await ReferencePrices.fetch()) ?? [:]
        let prices = configuration.selection(family).map { WidgetPrice($0, rates: rates) }
        return PriceEntry(date: checked, prices: prices)
    }
}

private struct MarketEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PriceEntry

    var body: some View {
        Group {
            if (family == .accessoryInline || family == .accessoryRectangular), let price = entry.prices.first {
                LockMarketTile(price: price, checkedAt: entry.checkedAt, inline: family == .accessoryInline)
            } else {
                MarketTile(prices: entry.prices, checkedAt: entry.checkedAt, small: family == .systemSmall, stale: entry.stale)
            }
        }.containerBackground(Palette.card, for: .widget)
    }
}

struct MarketWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SwapperPrices", intent: MarketConfiguration.self, provider: PriceProvider()) { entry in
            MarketEntryView(entry: entry)
        }
        .configurationDisplayName("Favourite prices")
        .description("USD reference prices from Coinbase. Tap a token for its chart.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryInline, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}
