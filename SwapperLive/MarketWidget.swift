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
    static var description = IntentDescription("Choose a USD reference price or three markets for the wider widget.")

    @Parameter(title: "Market", default: .bitcoin) var market: WidgetMarket
    @Parameter(title: "Second market", default: .ether) var second: WidgetMarket
    @Parameter(title: "Third market", default: .solana) var third: WidgetMarket

    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary { \.$market }
        } otherwise: {
            Summary {
                \.$market
                \.$second
                \.$third
            }
        }
    }
}

private struct PriceEntry: TimelineEntry {
    let date: Date
    let prices: [WidgetPrice]
    let checkedAt: Date?
}

private struct PriceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PriceEntry {
        PriceEntry(date: .now, prices: WidgetMarket.selection([]).map { WidgetPrice($0, rates: [:]) },
                   checkedAt: nil)
    }

    func snapshot(for configuration: MarketConfiguration, in context: Context) async -> PriceEntry {
        await load(configuration)
    }

    func timeline(for configuration: MarketConfiguration, in context: Context) async -> Timeline<PriceEntry> {
        let entry = await load(configuration)
        var entries = [entry]
        // WidgetKit can defer reloads. Expire the values even if a refresh
        // budget isn't available, leaving the links back to Portfolio intact.
        if entry.checkedAt != nil {
            entries.append(PriceEntry(date: entry.date.addingTimeInterval(1_800),
                                      prices: entry.prices.map { WidgetPrice($0.market, rates: [:]) },
                                      checkedAt: nil))
        }
        return Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(900)))
    }

    private func load(_ configuration: MarketConfiguration) async -> PriceEntry {
        let rates = (try? await ReferencePrices.fetch()) ?? [:]
        let selection = WidgetMarket.selection([configuration.market, configuration.second, configuration.third])
        let prices = selection.map { WidgetPrice($0, rates: rates) }
        let now = Date()
        return PriceEntry(date: now, prices: prices, checkedAt: prices.contains { $0.display != nil } ? now : nil)
    }
}

private struct MarketEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PriceEntry

    var body: some View {
        MarketTile(prices: entry.prices, checkedAt: entry.checkedAt, small: family == .systemSmall)
            .containerBackground(Color(red: 1, green: 0.825, blue: 0.18), for: .widget)
    }
}

struct MarketWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SwapperPrices", intent: MarketConfiguration.self, provider: PriceProvider()) { entry in
            MarketEntryView(entry: entry)
        }
        .configurationDisplayName("Favourite prices")
        .description("USD reference prices from Coinbase. Tap a token for its chart.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
